import AppKit
import Metal
import QuartzCore

struct SandUniforms {
    var a = SIMD4<Float>(0, 0, 2, 0)
    var sandCol = SIMD4<Float>(0.8, 0.7, 0.5, 1)
    var light = SIMD4<Float>(-0.5, -0.6, 0.62, 0)
    var stone: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero)
    var stoneB: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero)
    var tine: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero)
    var head = SIMD4<Float>(0, 5, -1, 0)
}

struct SandStone {
    var cx: Float, cy: Float, rx: Float, ry: Float, rot: Float, seed: Float, tone: Float
    /// Normalised distance (<1 inside the plain ellipse).
    func dist(_ x: Float, _ y: Float) -> Float {
        let dx = x - cx, dy = y - cy, c = cosf(rot), s = sinf(rot)
        let ex = (dx * c + dy * s) / rx, ey = (-dx * s + dy * c) / ry
        return sqrtf(ex * ex + ey * ey)
    }
}

/// The sand height field. Interleaved (height, base) floats at `scale` texels per point.
final class SandField {
    let w: Int, h: Int, scale: Float
    let hb: UnsafeMutablePointer<Float>
    let owner: UnsafeMutablePointer<UInt8>
    let mask: UnsafeMutablePointer<UInt8>
    var ready = false
    init(w: Int, h: Int, scale: Float) {
        self.w = w; self.h = h; self.scale = scale
        hb = .allocate(capacity: w * h * 2); hb.initialize(repeating: 0, count: w * h * 2)
        owner = .allocate(capacity: w * h); owner.initialize(repeating: 0, count: w * h)
        mask = .allocate(capacity: w * h); mask.initialize(repeating: 0, count: w * h)
    }
    deinit { hb.deallocate(); owner.deallocate(); mask.deallocate() }

    @inline(__always) static func hash(_ x: Int32, _ y: Int32) -> Float {
        var h = UInt32(bitPattern: x) &* 374761393 &+ UInt32(bitPattern: y) &* 668265263
        h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xFFFFFF) / Float(0x1000000)
    }
    @inline(__always) static func vnoise(_ x: Float, _ y: Float) -> Float {
        let ix = floorf(x), iy = floorf(y)
        var fx = x - ix, fy = y - iy
        fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy)
        let xi = Int32(ix), yi = Int32(iy)
        let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
        return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
    }

    /// Dunes, fine grain, and a ring of pushed sand around each stone.
    func generate(stones: [SandStone]) {
        let s = scale
        for y in 0..<h {
            let py = Float(y) / s
            for x in 0..<w {
                let px = Float(x) / s
                let k = y * w + x
                var hh = SandField.vnoise(px / 95, py / 95) * 2.2 + SandField.vnoise(px / 13, py / 13) * 0.35
                hh += SandField.hash(Int32(x), Int32(y &+ 7919)) * 0.28
                var m: UInt8 = 0
                for st in stones {
                    let d = st.dist(px, py)
                    if d < 1.16 { m = 1 }
                    if d > 1.0 && d < 1.9 { let t = (d - 1.35) / 0.22; hh += 1.1 * expf(-t * t) }
                }
                hb[2 * k] = hh; hb[2 * k + 1] = hh; mask[k] = m
            }
        }
        for i in 0..<(w * h) { owner[i] = 0 }
        ready = true
    }
}

@MainActor
final class SandView: MetalSurfaceView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private var field: SandField?
    private var tex: MTLTexture?
    private var uniforms = SandUniforms()
    private var stones: [SandStone] = []
    private var time: Float = 0

    // options
    private var sandType = "dune", tineCount = 5, idleMode = "never"
    private var volume: Float = 1
    private var builtStones = "", builtSize = CGSize.zero
    private let options: WorldSettings
    private var generation = 0

    // dirty region (texels)
    override var isReady: Bool { field?.ready == true && tex != nil }
    private var dirty: (x0: Int, y0: Int, x1: Int, y1: Int)?

    // rake
    private var head: CGPoint?
    private var dirX: Float = 0, dirY: Float = 0
    private var haveDir = false
    private var strokeID: UInt8 = 0
    private var tinePrevIn = [Bool](repeating: false, count: 7)
    private var tinePos = [CGPoint](repeating: .zero, count: 7)
    private var colliding = false
    private var pointerDown = false
    private var speed: Float = 0
    private var energy: Float = 0
    private var lastCarve: Double = 0
    private var carvedSince = false
    private var lastEvent: TimeInterval = 0

    // smoothing sweep
    private var sweepT: Float = -1
    private var sweepRow = 0

    init(settings: WorldSettings) {
        options = settings
        lib = core.library("sand", source: SandShaders.source)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "sandFrag")
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Options

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        sandType = o.string("sand", "dune")
        let tc = Int(o.double("tines", 5)); tineCount = [3, 5, 7].contains(tc) ? tc : 5
        let sm = o.string("stones", "three")
        idleMode = o.string("idle", "never")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        switch sandType {
        case "white": uniforms.sandCol = SIMD4(srgb(0.92, 0.89, 0.82), 1)
        case "grey": uniforms.sandCol = SIMD4(srgb(0.70, 0.69, 0.66), 1)
        default: uniforms.sandCol = SIMD4(srgb(0.86, 0.72, 0.52), 1)
        }
        var rebuilt = false
        if sm != stoneMode { stoneMode = sm; rebuildField(); rebuilt = true }
        return rebuilt
    }
    private var stoneMode: String {
        get { builtStones }
        set { builtStones = newValue }
    }
    private func srgb(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }

    private func layoutStones(_ size: CGSize) -> [SandStone] {
        let w = Float(size.width), h = Float(size.height)
        switch builtStones {
        case "none": return []
        case "single": return [SandStone(cx: w * 0.55, cy: h * 0.46, rx: 46, ry: 34, rot: 0.3, seed: 2.1, tone: 0.3)]
        default:
            return [SandStone(cx: w * 0.30, cy: h * 0.27, rx: 38, ry: 30, rot: 0.4, seed: 1.3, tone: 0.1),
                    SandStone(cx: w * 0.70, cy: h * 0.62, rx: 50, ry: 36, rot: -0.3, seed: 4.7, tone: 0.55),
                    SandStone(cx: w * 0.34, cy: h * 0.80, rx: 24, ry: 19, rot: 0.9, seed: 8.2, tone: 0.8)]
        }
    }

    override func sizeChanged(_ size: CGSize) {
        builtSize = size
        uniforms.a.x = Float(size.width); uniforms.a.y = Float(size.height)
        rebuildField()
    }

    private func rebuildField() {
        guard builtSize.width > 10 else { return }
        generation += 1
        let gen = generation
        let scale: Float = Float(min(pixelScale, 2))
        let w = Int(builtSize.width * CGFloat(scale)), h = Int(builtSize.height * CGFloat(scale))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        let newTex = core.device.makeTexture(descriptor: d)!
        stones = layoutStones(builtSize)
        let st = stones
        let f = SandField(w: w, h: h, scale: scale)
        // Generation is ~150 ms of math: do it off the main thread and swap in when ready.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            f.generate(stones: st)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, gen == self.generation else { return }
                    newTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: f.hb, bytesPerRow: w * 8)
                    self.field = f; self.tex = newTex
                    self.dirty = nil; self.head = nil; self.carvedSince = false
                    self.updateStoneUniforms()
                }
            }
        }
    }

    private func updateStoneUniforms() {
        var a: [SIMD4<Float>] = [.zero, .zero, .zero], b: [SIMD4<Float>] = [.zero, .zero, .zero]
        for (i, s) in stones.prefix(3).enumerated() {
            a[i] = SIMD4(s.cx, s.cy, s.rx, s.ry)
            b[i] = SIMD4(s.rot, s.seed, 1, s.tone)
        }
        uniforms.stone = (a[0], a[1], a[2]); uniforms.stoneB = (b[0], b[1], b[2])
    }

    // MARK: Lifecycle

    func appear() { reloadOptions(); startRendering() }
    func disappear() {
        stopRendering()
        Synth.shared.silenceBeds()
        pointerDown = false; head = nil
    }

    // MARK: Rake geometry

    private var spacing: Float { tineCount == 3 ? 14 : (tineCount == 5 ? 10 : 8) }

    private func tinePositions(center: CGPoint, dir: (Float, Float)) -> [CGPoint] {
        let px = -dir.1, py = dir.0
        return (0..<tineCount).map { t in
            let off = (Float(t) - Float(tineCount - 1) / 2) * spacing
            return CGPoint(x: center.x + CGFloat(px * off), y: center.y + CGFloat(py * off))
        }
    }

    /// Pushes the rake head out of any stone so the tines go around them. Returns the corrected centre and whether it was blocked.
    private func constrain(_ c: CGPoint, dir: (Float, Float)) -> (CGPoint, Bool) {
        var p = c
        var blocked = false
        for _ in 0..<4 {
            var push = CGVector.zero
            for tp in tinePositions(center: p, dir: dir) {
                for st in stones {
                    let d = st.dist(Float(tp.x), Float(tp.y))
                    if d < 1.16 {
                        blocked = true
                        var vx = Float(tp.x) - st.cx, vy = Float(tp.y) - st.cy
                        let l = max(hypotf(vx, vy), 0.001); vx /= l; vy /= l
                        let amt = (1.16 - d) * (st.rx + st.ry) * 0.5 + 0.5
                        let px = CGFloat(vx * amt), py = CGFloat(vy * amt)
                        if abs(px) > abs(push.dx) { push.dx = px }
                        if abs(py) > abs(push.dy) { push.dy = py }
                    }
                }
            }
            if push == .zero { break }
            p.x += push.dx; p.y += push.dy
        }
        return (p, blocked)
    }

    // MARK: Carving

    private func markDirty(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        if var d = dirty { d.x0 = min(d.x0, x0); d.y0 = min(d.y0, y0); d.x1 = max(d.x1, x1); d.y1 = max(d.y1, y1); dirty = d }
        else { dirty = (x0, y0, x1, y1) }
    }

    /// Carve one tine stamp. Returns true when it crossed a furrow that already existed.
    private func carve(_ f: SandField, tx: Float, ty: Float) -> Bool {
        let s = f.scale, w = f.w, h = f.h
        let cxp = Int(tx * s), cyp = Int(ty * s)
        let R = Int(6.8 * s)
        var crossed = false
        if cxp >= 0, cyp >= 0, cxp < w, cyp < h {
            let k = cyp * w + cxp
            let depth = f.hb[2 * k + 1] - f.hb[2 * k]
            crossed = depth > 0.8 && f.owner[k] != strokeID
        }
        let rc = 2.7 * s, ro = 6.6 * s
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for dy in -R...R {
            let iy = cyp + dy
            if iy < 1 || iy >= h - 1 { continue }
            for dx in -R...R {
                let ix = cxp + dx
                if ix < 1 || ix >= w - 1 { continue }
                let k = iy * w + ix
                if f.mask[k] != 0 { continue }
                let d = hypotf(Float(ix) + 0.5 - tx * s, Float(iy) + 0.5 - ty * s)
                if d > ro { continue }
                let base = f.hb[2 * k + 1]
                if d < rc {
                    let wgt = 1 - d / rc
                    let target = base - 1.7
                    f.hb[2 * k] += (target - f.hb[2 * k]) * 0.55 * (wgt * (2 - wgt))
                    if wgt > 0.35 { f.owner[k] = strokeID }
                } else {
                    let wgt = sinf((d - rc) / (ro - rc) * .pi)
                    f.hb[2 * k] += max(0, base + 0.62 - f.hb[2 * k]) * 0.24 * wgt
                }
                x0 = min(x0, ix); y0 = min(y0, iy); x1 = max(x1, ix); y1 = max(y1, iy)
            }
        }
        if x1 >= 0 { markDirty(x0 - 1, y0 - 1, x1 + 1, y1 + 1); carvedSince = true }
        return crossed
    }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        guard let f = field, f.ready else { return }
        lastEvent = e.timestamp
        switch e.phase {
        case .down:
            pointerDown = true
            strokeID = strokeID &+ 1; if strokeID == 0 { strokeID = 1 }
            haveDir = false; head = nil
            tinePrevIn = [Bool](repeating: false, count: 7)
            colliding = false
            Synth.shared.grain(freq: 900, q: 0.8, gain: 0.07, dur: 0.12, send: 0.2, pan: 0, click: 0.4)
            head = e.location
            if !haveDir { dirX = 0; dirY = 1 }
        case .up, .exited:
            pointerDown = false; head = nil
        case .dragged:
            guard pointerDown, let last = head else { return }
            let dx = Float(e.location.x - last.x), dy = Float(e.location.y - last.y)
            let d = hypotf(dx, dy)
            if d < 1.5 { return }
            let nx = dx / d, ny = dy / d
            let haveOld = haveDir
            let oldDir = (dirX, dirY)
            if !haveDir { dirX = nx; dirY = ny; haveDir = true }
            else {
                // smooth the heading so curves look hand-drawn
                let k = min(1, d / 16) * 0.55 + 0.08
                var ax = dirX * (1 - k) + nx * k, ay = dirY * (1 - k) + ny * k
                let l = max(hypotf(ax, ay), 0.001); ax /= l; ay /= l
                dirX = ax; dirY = ay
            }
            let (target, blocked) = constrain(e.location, dir: (dirX, dirY))
            if blocked && !colliding { Haptics.shared.play(.levelChange) }
            colliding = blocked
            // march along the path; step by the outermost tine's travel so tight curves stay continuous
            let tines0 = tinePositions(center: last, dir: haveOld ? oldDir : (dirX, dirY))
            let tines1 = tinePositions(center: target, dir: (dirX, dirY))
            var maxMove: CGFloat = 0
            for i in 0..<tineCount { maxMove = max(maxMove, hypot(tines1[i].x - tines0[i].x, tines1[i].y - tines0[i].y)) }
            let steps = max(1, Int(maxMove / 1.1))
            for sIdx in 1...steps {
                let t = CGFloat(sIdx) / CGFloat(steps)
                var crossings = 0
                var cur = [CGPoint]()
                for i in 0..<tineCount {
                    let tp = CGPoint(x: tines0[i].x + (tines1[i].x - tines0[i].x) * t, y: tines0[i].y + (tines1[i].y - tines0[i].y) * t)
                    cur.append(tp)
                    if carve(f, tx: Float(tp.x), ty: Float(tp.y)) { if !tinePrevIn[i] { crossings += 1 }; tinePrevIn[i] = true }
                    else { tinePrevIn[i] = false }
                }
                if crossings > 0 { Haptics.shared.play(.alignment) }
                tinePos = cur + [CGPoint](repeating: .zero, count: 7 - cur.count)
            }
            head = target
            speed = Float(min(e.speed, 3000))
            // sound grains scale with speed
            if Float.random(in: 0...1) < min(0.8, speed / 900) {
                Synth.shared.grain(freq: Float.random(in: 3800...8200), q: Float.random(in: 0.9...2.2), gain: Float.random(in: 0.03...0.07) * min(1, speed / 500), dur: Float.random(in: 0.008...0.022), send: 0.12, pan: Float.random(in: -0.3...0.3), click: 0.6)
            }
        default: break
        }
    }

    func smooth() {
        guard sweepT < 0, carvedSince else { return }
        sweepT = 0; sweepRow = 0
    }

    // MARK: Frame

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let f = field, f.ready, let tex, let cb = core.queue.makeCommandBuffer() else { return }
        time += Float(dt)
        let now = CACurrentMediaTime()

        // smoothing sweep (top to bottom), restores base rows behind a soft front
        if sweepT >= 0 {
            sweepT += Float(dt) / 1.15
            let t = min(sweepT, 1)
            let ease = t * t * (3 - 2 * t)
            let H = Float(f.h) / f.scale
            let yPt = -40 + ease * (H + 80)
            let target = min(f.h, Int(max(0, yPt) * f.scale))
            if target > sweepRow {
                for y in sweepRow..<target { for x in 0..<f.w { let k = y * f.w + x; f.hb[2 * k] = f.hb[2 * k + 1]; f.owner[k] = 0 } }
                markDirty(0, sweepRow, f.w - 1, target - 1)
                sweepRow = target
            }
            // feather ahead of the front
            let fe = min(f.h, target + Int(36 * f.scale))
            if fe > target {
                for y in target..<fe { for x in 0..<f.w { let k = y * f.w + x; f.hb[2 * k] += (f.hb[2 * k + 1] - f.hb[2 * k]) * 0.28 } }
                markDirty(0, target, f.w - 1, fe - 1)
            }
            uniforms.head.z = yPt
            if sweepT >= 1 { sweepT = -1; uniforms.head.z = -1; carvedSince = false }
        }

        if let d = dirty {
            let x0 = max(0, d.x0), y0 = max(0, d.y0), x1 = min(f.w - 1, d.x1), y1 = min(f.h - 1, d.y1)
            if x1 >= x0 && y1 >= y0 {
                let w = x1 - x0 + 1, h = y1 - y0 + 1
                tex.replace(region: MTLRegionMake2D(x0, y0, w, h), mipmapLevel: 0,
                            withBytes: f.hb + (y0 * f.w + x0) * 2, bytesPerRow: f.w * 8)
            }
            dirty = nil
        }

        // idle smoothing
        if idleMode != "never", carvedSince, sweepT < 0, !pointerDown {
            let limit: Double = idleMode == "1min" ? 60 : 300
            if now - lastCarveTime > limit { smooth() }
        }
        if pointerDown { lastCarveTime = now }

        // sound: continuous hiss + grit follow speed energy
        let moving = pointerDown && now - lastMoveTime(lastEvent) < 0.12
        let target: Float = moving ? min(1, speed / 700) : 0
        energy += (target - energy) * (target > energy ? 0.25 : 0.12)
        speed *= 0.92
        let sy = Synth.shared
        let sweeping: Float = sweepT >= 0 ? 1 : 0
        sy.bed(0, gain: energy * 0.22 + sweeping * 0.11, cutoff: 1500 + 3800 * energy + sweeping * 600, q: 0.55, type: 0, send: 0.12)
        sy.bed(1, gain: energy * 0.13 + sweeping * 0.06, cutoff: 420 + 500 * energy, q: 0.5, type: 1, send: 0.05)

        // uniforms
        uniforms.a.z = f.scale; uniforms.a.w = time
        uniforms.head.x = pointerDown && head != nil ? 1 : 0
        uniforms.head.y = Float(tineCount)
        var tp = [SIMD4<Float>](repeating: .zero, count: 7)
        for i in 0..<tineCount { tp[i] = SIMD4(Float(tinePos[i].x), Float(tinePos[i].y), 1, 0) }
        uniforms.tine = (tp[0], tp[1], tp[2], tp[3], tp[4], tp[5], tp[6])

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<SandUniforms>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }
    private var lastCarveTime: Double = CACurrentMediaTime()
    private func lastMoveTime(_ eventTs: TimeInterval) -> Double {
        // event timestamps use the system uptime clock, as does CACurrentMediaTime()
        eventTs
    }
}

@MainActor
final class SandWorld: World {
    static var id: WorldID { .sand }
    private var view: SandView?
    func makeView(settings: WorldSettings) -> NSView {
        let v = SandView(settings: settings); view = v; return v
    }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    /// Smooth button.
    func smooth() { view?.smooth() }
}
