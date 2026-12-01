import AppKit
import simd
import Metal
import QuartzCore

struct LeafInst {
    var pos = SIMD2<Float>(0, 0)
    var rot: Float = 0
    var size: Float = 46
    var tilt = SIMD2<Float>(0, 0)
    var lift: Float = 0
    var sprite: Float = 0
    var base = SIMD4<Float>(0, 0, 0, 0)
    var tip = SIMD4<Float>(0, 0, 0, 0)
    var misc = SIMD4<Float>(0, 1, 0, 0)
}
struct LeafU { var view = SIMD4<Float>(0, 0, 0, 0); var extra = SIMD4<Float>(0, 0, 0, 0) }
struct FloorU { var a = SIMD4<Float>(0, 0, 0, 0) }

private struct Leaf {
    var x: Float, y: Float, vx: Float = 0, vy: Float = 0
    var rot: Float, w: Float = 0
    var size: Float
    var lift: Float = 0
    var sprite: Int
    var curl: Float
    var phase: Float, speedK: Float
    var base: SIMD4<Float>, tip: SIMD4<Float>
    var spots: Float, seed: Float
    var underside: Float = 0
    var restTilt = SIMD2<Float>(0, 0)
}

@MainActor
final class LeafView: MetalSurfaceView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let leafPSO: MTLRenderPipelineState
    private let shadowPSO: MTLRenderPipelineState
    private let floorPSO: MTLRenderPipelineState
    private let blitPSO: MTLRenderPipelineState
    private var atlas: MTLTexture!
    private var floorTex: MTLTexture?
    private var buffers: [MTLBuffer] = []
    private var bufIndex = 0
    private let maxLeaves = 360

    private var leaves: [Leaf] = []
    private var time: Float = 0
    private let options: WorldSettings

    // options
    private var season = "peak", density = "full", ground = "forest", breeze = "gentle"
    private var volume: Float = 1
    private var builtKey = ""
    private var builtGround = ""
    private var builtSize = CGSize.zero

    // pointer
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEventTime: TimeInterval = 0

    // breeze
    private var gustIn: Float = 6, gustT: Float = -1, gustDur: Float = 3.5
    private var gustDir = SIMD2<Float>(1, 0.3)

    // audio
    private var act: Float = 0
    private var grainAccum: Float = 0
    private var rng = SystemRandomNumberGenerator()

    init(settings: WorldSettings) {
        options = settings
        lib = core.library("leaves", source: LeafShaders.source)
        leafPSO = core.pipeline(lib, vertex: "leafVert", fragment: "leafFrag", premultiplied: true)
        shadowPSO = core.pipeline(lib, vertex: "shadowVert", fragment: "shadowFrag", premultiplied: true)
        floorPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "floorFrag", format: .rgba8Unorm_srgb)
        blitPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "blitFrag")
        super.init(frame: .zero)
        buildAtlas()
        for _ in 0..<3 { buffers.append(core.device.makeBuffer(length: maxLeaves * MemoryLayout<LeafInst>.stride, options: .storageModeShared)!) }
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Atlas

    private func buildAtlas() {
        let n = LeafAtlas.size
        let d = MTLTextureDescriptor()
        d.textureType = .type2DArray
        d.pixelFormat = .rgba8Unorm
        d.width = n; d.height = n
        d.arrayLength = LeafAtlas.count
        d.mipmapLevelCount = Int(log2(Double(n))) + 1
        d.usage = .shaderRead
        let t = core.device.makeTexture(descriptor: d)!
        let data = LeafAtlas.loadOrGenerate()
        data.withUnsafeBytes { raw in
            for s in 0..<LeafAtlas.count {
                t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, slice: s,
                          withBytes: raw.baseAddress! + s * n * n * 4, bytesPerRow: n * 4, bytesPerImage: n * n * 4)
            }
        }
        if let cb = core.queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: t); blit.endEncoding(); cb.commit()
        }
        atlas = t
    }

    // MARK: Options

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        season = o.string("season", "peak"); density = o.string("density", "full")
        ground = o.string("ground", "forest"); breeze = o.string("breeze", "gentle")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        var rebuilt = false
        if "\(season)-\(density)" != builtKey { builtKey = "\(season)-\(density)"; rebuildLeaves(); rebuilt = true }
        if ground != builtGround { builtGround = ground; rebuildFloor(); rebuilt = true }
        return rebuilt
    }

    override func sizeChanged(_ size: CGSize) {
        builtSize = size
        rebuildFloor()
        rebuildLeaves()
    }

    private func rebuildFloor() {
        guard builtSize.width > 10 else { return }
        let scale = min(pixelScale, 2)
        let w = Int(builtSize.width * scale), h = Int(builtSize.height * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        guard let tex = core.device.makeTexture(descriptor: d), let cb = core.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(floorPSO)
        let type: Float = ["forest": 0, "stone": 1, "moss": 2][ground] ?? 0
        var u = FloorU(a: SIMD4(Float(builtSize.width), Float(builtSize.height), type, 3.0))
        enc.setFragmentBytes(&u, length: MemoryLayout<FloorU>.size, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.commit()
        floorTex = tex
    }

    // MARK: Palettes

    private typealias Entry = (base: SIMD3<Float>, tip: SIMD3<Float>, weight: Float)
    private func palette(_ s: String) -> (entries: [Entry], browning: Float, spots: Float) {
        func e(_ b: (Float, Float, Float), _ t: (Float, Float, Float), _ w: Float) -> Entry { (SIMD3(b.0, b.1, b.2), SIMD3(t.0, t.1, t.2), w) }
        let early: [Entry] = [e((0.28, 0.40, 0.10), (0.50, 0.58, 0.15), 0.28), e((0.45, 0.52, 0.12), (0.78, 0.72, 0.16), 0.24), e((0.70, 0.52, 0.10), (0.92, 0.72, 0.14), 0.24),
                              e((0.62, 0.30, 0.08), (0.90, 0.48, 0.10), 0.14), e((0.55, 0.16, 0.06), (0.78, 0.24, 0.08), 0.06), e((0.42, 0.24, 0.09), (0.60, 0.36, 0.12), 0.04)]
        let peak: [Entry] = [e((0.72, 0.50, 0.10), (0.95, 0.75, 0.15), 0.20), e((0.65, 0.28, 0.06), (0.95, 0.45, 0.08), 0.28), e((0.50, 0.10, 0.05), (0.80, 0.18, 0.07), 0.22),
                             e((0.35, 0.06, 0.05), (0.60, 0.12, 0.08), 0.08), e((0.80, 0.62, 0.12), (0.97, 0.80, 0.20), 0.10), e((0.42, 0.22, 0.08), (0.62, 0.34, 0.12), 0.12)]
        let late: [Entry] = [e((0.38, 0.22, 0.10), (0.55, 0.32, 0.14), 0.24), e((0.50, 0.36, 0.18), (0.68, 0.50, 0.25), 0.2), e((0.30, 0.18, 0.09), (0.45, 0.27, 0.12), 0.2),
                             e((0.40, 0.13, 0.07), (0.55, 0.20, 0.10), 0.14), e((0.35, 0.30, 0.10), (0.50, 0.40, 0.14), 0.12), e((0.20, 0.12, 0.07), (0.30, 0.18, 0.10), 0.10)]
        let spring: [Entry] = [e((0.12, 0.32, 0.06), (0.38, 0.62, 0.14), 0.40), e((0.30, 0.50, 0.08), (0.62, 0.78, 0.20), 0.30), e((0.10, 0.26, 0.08), (0.25, 0.50, 0.15), 0.30)]
        switch s {
        case "early": return (early, 0.22, 0.35)
        case "late": return (late, 0.85, 1.0)
        case "spring": return (spring, 0.04, 0.12)
        case "mixed": return (early + peak + late + spring, 0.5, 0.5)
        default: return (peak, 0.55, 0.6)
        }
    }

    private func rebuildLeaves() {
        guard builtSize.width > 10 else { return }
        let W = Float(builtSize.width), H = Float(builtSize.height)
        let areaScale = min(1, Float(builtSize.width * builtSize.height) / (344 * 900))
        let count = max(40, Int(Float(["light": 150, "full": 230, "deep": 310][density] ?? 230) * areaScale))
        let pal = palette(season)
        let totalW = pal.entries.reduce(0) { $0 + $1.weight }
        func lin(_ c: SIMD3<Float>) -> SIMD3<Float> { SIMD3(powf(max(c.x, 0), 2.2), powf(max(c.y, 0), 2.2), powf(max(c.z, 0), 2.2)) }
        // best-candidate sampling for an even, natural spread
        var pts: [SIMD2<Float>] = []
        for _ in 0..<count {
            var best = SIMD2<Float>(0, 0), bestD: Float = -1
            for _ in 0..<12 {
                let c = SIMD2<Float>(Float.random(in: -6...(W + 6)), Float.random(in: -6...(H + 6)))
                var md: Float = .greatestFiniteMagnitude
                for p in pts { md = min(md, simd_length_squared(p - c)) }
                if md > bestD { bestD = md; best = c }
            }
            pts.append(best)
        }
        leaves = pts.map { p in
            var r = Float.random(in: 0..<totalW), idx = 0
            for (i, e) in pal.entries.enumerated() { r -= e.weight; if r <= 0 { idx = i; break } }
            let e = pal.entries[idx]
            func jit(_ c: SIMD3<Float>) -> SIMD3<Float> {
                let k = Float.random(in: 0.9...1.1)
                return SIMD3(c.x * k * Float.random(in: 0.96...1.04), c.y * k * Float.random(in: 0.96...1.04), c.z * k * Float.random(in: 0.94...1.06))
            }
            let b = lin(jit(e.base)), t = lin(jit(e.tip))
            return Leaf(x: p.x, y: p.y, rot: Float.random(in: 0..<(2 * .pi)), size: 46 * Float.random(in: 0.78...1.3),
                        sprite: Int.random(in: 0..<LeafAtlas.count), curl: Float.random(in: -0.5...1.3),
                        phase: Float.random(in: 0..<(2 * .pi)), speedK: Float.random(in: 0.7...1.4),
                        base: SIMD4(b, pal.browning * Float.random(in: 0.5...1.2)), tip: SIMD4(t, 0),
                        spots: pal.spots * Float.random(in: 0.3...1.2), seed: Float.random(in: 0...40),
                        underside: Float.random(in: 0...1), restTilt: SIMD2(Float.random(in: -0.16...0.16), Float.random(in: -0.16...0.16)))
        }
        for i in leaves.indices { leaves[i].tip.w = leaves[i].curl }
    }

    // MARK: Lifecycle

    func appear() { reloadOptions(); startRendering() }
    func disappear() {
        stopRendering()
        Synth.shared.silenceBeds()
        inside = false
    }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false; pvx = 0; pvy = 0
        case .down:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            puff(at: SIMD2(px, py))
        default:
            inside = true
            px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
            lastEventTime = e.timestamp
        }
    }

    private func puff(at p: SIMD2<Float>) {
        var touched = 0
        for i in leaves.indices {
            let dx = leaves[i].x - p.x, dy = leaves[i].y - p.y
            let d = hypotf(dx, dy)
            if d < 96 {
                let f = 1 - d / 96
                leaves[i].vx += dx / (d + 1) * 170 * f; leaves[i].vy += dy / (d + 1) * 170 * f
                leaves[i].lift = max(leaves[i].lift, f * 0.9)
                leaves[i].w += Float.random(in: -4...4) * f
                touched += 1
            }
        }
        if touched > 0 {
            let s = Synth.shared
            for _ in 0..<6 { s.grain(freq: Float.random(in: 2200...6500), q: Float.random(in: 0.7...1.8), gain: Float.random(in: 0.05...0.11), dur: Float.random(in: 0.015...0.04), send: 0.2, pan: Float.random(in: -0.5...0.5), click: 0.8) }
            Haptics.shared.play(.generic)
        }
    }

    // MARK: Simulation

    private func step(_ dt: Float) {
        let k60 = dt * 60
        let W = Float(builtSize.width), H = Float(builtSize.height)
        let damp = powf(0.9, k60), wdamp = powf(0.92, k60)
        let R: Float = 84
        let pSpeed = hypotf(pvx, pvy)
        var activity: Float = 0
        var promote: [Int] = []

        // breeze
        var wind = SIMD2<Float>(0, 0); var gust: Float = 0
        if breeze == "gentle" && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if gustT < 0 {
                gustIn -= dt
                if gustIn <= 0 {
                    gustT = 0; gustDur = Float.random(in: 3...5)
                    let a = Float.random(in: -0.5...0.9); gustDir = SIMD2(cosf(a), sinf(a) * 0.6)
                }
            } else {
                gustT += dt
                let t = min(gustT / gustDur, 1)
                gust = sinf(t * .pi); gust *= gust
                wind = gustDir * gust
                if gustT >= gustDur { gustT = -1; gustIn = Float.random(in: 9...18) }
            }
        }

        for i in leaves.indices {
            var l = leaves[i]
            var inf: Float = 0
            if inside {
                let dx = l.x - px, dy = l.y - py
                let d = hypotf(dx, dy)
                if d < R {
                    inf = powf(1 - d / R, 1.6)
                    l.vx += (pvx * inf * 0.28 + dx / (d + 1) * pSpeed * inf * 0.03) * k60
                    l.vy += (pvy * inf * 0.28 + dy / (d + 1) * pSpeed * inf * 0.03) * k60
                    l.w += ((pvx * dy - pvy * dx) / (d + 20) * inf * 0.006 + Float.random(in: -0.01...0.01) * pSpeed * inf) * k60
                    if inf > 0.5, Float.random(in: 0...1) < 0.04 * k60 { promote.append(i) }
                }
            }
            if gust > 0 {
                let k = (0.35 + 0.65 * (l.seed - floorf(l.seed))) * gust
                l.vx += wind.x * 260 * k * dt; l.vy += wind.y * 260 * k * dt
                l.w += sinf(l.phase + time * 3) * 0.6 * k * dt * 10
                inf = max(inf, gust * 0.22 * (0.4 + 0.6 * l.underside))
            }
            // lift rises quickly, settles with a slower fall
            let rate: Float = inf > l.lift ? 0.15 : 0.055
            l.lift += (inf - l.lift) * (1 - powf(1 - rate, k60))
            l.x += l.vx * dt; l.y += l.vy * dt; l.rot += l.w * dt
            l.vx *= damp; l.vy *= damp; l.w *= wdamp
            // soft edges: let leaves overhang a little, then bounce
            let m: Float = 10
            if l.x < -m { l.x = -m; l.vx *= -0.4 }; if l.x > W + m { l.x = W + m; l.vx *= -0.4 }
            if l.y < -m { l.y = -m; l.vy *= -0.4 }; if l.y > H + m { l.y = H + m; l.vy *= -0.4 }
            activity += hypotf(l.vx, l.vy) + abs(l.w) * 6
            leaves[i] = l
        }

        // gentle overlap relaxation so leaves spread out naturally instead of piling into rings
        relax(dt)

        for i in promote.reversed() where i < leaves.count {
            let l = leaves.remove(at: i); leaves.append(l)
        }

        // audio activity (in the prototype's units: px per frame at 60 Hz)
        let target = min(activity / 60, 60)
        act += (target - act) * (1 - powf(0.75, k60))
    }

    private func relax(_ dt: Float) {
        let cell: Float = 40
        let cols = Int(builtSize.width / CGFloat(cell)) + 3
        var grid: [Int: [Int]] = [:]
        for (i, l) in leaves.enumerated() {
            let cx = Int((l.x + 20) / cell), cy = Int((l.y + 20) / cell)
            grid[cy * cols + cx, default: []].append(i)
        }
        let minD: Float = 15
        for (key, list) in grid {
            let cy = key / cols, cx = key % cols
            for dy in 0...1 { for dx in -1...1 {
                if dy == 0 && dx < 0 { continue }
                let nk = (cy + dy) * cols + cx + dx
                guard let other = grid[nk] else { continue }
                for a in list { for b in other where (dy != 0 || dx != 0 || a < b) && a != b {
                    let ddx = leaves[a].x - leaves[b].x, ddy = leaves[a].y - leaves[b].y
                    let d2 = ddx * ddx + ddy * ddy
                    if d2 < minD * minD && d2 > 0.0001 {
                        let d = sqrtf(d2), push = (minD - d) * 2.2 * dt
                        leaves[a].x += ddx / d * push; leaves[a].y += ddy / d * push
                        leaves[b].x -= ddx / d * push; leaves[b].y -= ddy / d * push
                    }
                } }
            } }
        }
    }

    // MARK: Sound

    private func updateSound(_ dt: Float) {
        let s = Synth.shared
        let a = act
        // soft shuffle bed + broad rustle hiss
        s.bed(0, gain: min(0.16, a * 0.0030), cutoff: 2800 + min(a, 40) * 70, q: 0.5, type: 0, send: 0.14)
        s.bed(1, gain: min(0.10, a * 0.0022), cutoff: 650 + min(a, 40) * 18, q: 0.6, type: 1, send: 0.06)
        // granular crackle: density and brightness follow sweep energy, crunchier when fast
        let rate = min(80, max(0, a - 1.2) * 1.8)
        grainAccum += rate * dt
        var fired = 0
        while grainAccum >= 1 && fired < 6 {
            grainAccum -= 1; fired += 1
            let hard = min(1, a / 30)
            let crunchy = Float.random(in: 0...1) < hard * 0.45
            let f = crunchy ? Float.random(in: 900...2000) : Float.random(in: 2400...7600)
            s.grain(freq: f, q: Float.random(in: 0.6...2.4), gain: Float.random(in: 0.05...0.15) * min(1, a / 16 + 0.15),
                    dur: crunchy ? Float.random(in: 0.03...0.07) : Float.random(in: 0.01...0.04), send: 0.16, pan: Float.random(in: -0.55...0.55), click: crunchy ? 1.2 : 0.8)
        }
        if grainAccum > 3 { grainAccum = 0 }
        if fired > 0 && a > 5 { Haptics.shared.play(.generic) }
    }

    // MARK: Frame

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let floorTex, !leaves.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = Float(dt)
        time += fdt
        if inside, CACurrentMediaTime() - lastEventTime > 0.05 { let k = expf(-fdt * 22); pvx *= k; pvy *= k }
        step(fdt)
        updateSound(fdt)

        // upload instances
        bufIndex = (bufIndex + 1) % buffers.count
        let buf = buffers[bufIndex]
        let ptr = buf.contents().bindMemory(to: LeafInst.self, capacity: maxLeaves)
        for (i, l) in leaves.enumerated() where i < maxLeaves {
            var inst = LeafInst()
            inst.pos = SIMD2(l.x, l.y); inst.rot = l.rot; inst.size = l.size
            // flutter while lifted: tilt about both axes, settling as the leaf drops
            let t = time * (5.0 + 3.0 * l.speedK) + l.phase
            let amp = l.lift * 0.95
            let sp = min(1, hypotf(l.vx, l.vy) / 260)
            let rt = l.restTilt
            inst.tilt = rt + SIMD2(amp * (0.55 * sinf(t) + 0.25 * sinf(t * 1.9 + 1.3)) + sp * 0.18 * sinf(t * 0.7),
                              amp * (0.55 * cosf(t * 0.83 + l.phase) + 0.20 * sinf(t * 2.3)))
            inst.lift = l.lift
            inst.sprite = Float(l.sprite)
            inst.base = l.base; inst.tip = l.tip
            inst.misc = SIMD4(l.seed, 1, l.spots, l.underside)
            ptr[i] = inst
        }

        var u = LeafU(view: SIMD4(Float(builtSize.width), Float(builtSize.height), time, 0))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(blitPSO)
        enc.setFragmentTexture(floorTex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        enc.setVertexBytes(&u, length: MemoryLayout<LeafU>.size, index: 1)
        enc.setFragmentTexture(atlas, index: 0)
        let stride = MemoryLayout<LeafInst>.stride
        for i in 0..<min(leaves.count, maxLeaves) {
            enc.setRenderPipelineState(shadowPSO)
            enc.setVertexBuffer(buf, offset: i * stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            enc.setRenderPipelineState(leafPSO)
            enc.setVertexBuffer(buf, offset: i * stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        enc.endEncoding()
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.0, down: false, path: { t in CGPoint(x: w * (0.12 + 0.76 * t), y: h * (0.32 + 0.22 * t + 0.07 * sin(t * 9))) }, handler: { [weak self] e in self?.pointer(e) })
        if options.string("breeze", "gentle") == "gentle" { gustIn = 0 }
    }
}

@MainActor
final class LeafWorld: World {
    static var id: WorldID { .leaves }
    private var view: LeafView?
    func makeView(settings: WorldSettings) -> NSView { let v = LeafView(settings: settings); view = v; return v }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    func demo() { view?.demo() }
}
