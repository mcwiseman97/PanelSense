import AppKit
import Metal
import QuartzCore

enum SandTool: String, CaseIterable, Identifiable {
    case rake, comb, finger, smoother, stamp, pebble
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rake: "Rake"; case .comb: "Fine comb"; case .finger: "Finger"
        case .smoother: "Smoother"; case .stamp: "Stamp"; case .pebble: "Pebble"
        }
    }
    var hint: String {
        switch self {
        case .rake: "Hold and drag to rake."
        case .comb: "Drag for fine, delicate lines."
        case .finger: "Draw with your finger."
        case .smoother: "Drag to press the sand flat."
        case .stamp: "Click to leave an impression."
        case .pebble: "Click to set a pebble. Click one again to lift it."
        }
    }
    var symbol: String {
        switch self {
        case .rake: "rake"; case .comb: "comb"; case .finger: "hand.point.up.left.fill"
        case .smoother: "smoother"; case .stamp: "stamp"; case .pebble: "pebble"
        }
    }
}

struct SandUniforms {
    var a = SIMD4<Float>(0, 0, 2, 0)
    var sandCol = SIMD4<Float>(0.8, 0.7, 0.5, 1)
    var light = SIMD4<Float>(-0.5, -0.6, 0.62, 0)
    var head = SIMD4<Float>(0, 5, -1, 2.6)
    var grain = SIMD4<Float>(1, 0.3, 0.9935, 0)
    var tool = SIMD4<Float>(0, 0, 0, 0)
}

struct SandStone: Codable {
    var cx: Float, cy: Float, rx: Float, ry: Float, rot: Float, seed: Float, tone: Float
    var user = false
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

    /// Dunes, fine grain, and a ring of pushed sand around each stone, for a pixel rectangle.
    func generate(stones: [SandStone], x0: Int = 0, y0: Int = 0, x1: Int? = nil, y1: Int? = nil) {
        let s = scale
        let xe = min(w - 1, x1 ?? (w - 1)), ye = min(h - 1, y1 ?? (h - 1))
        for y in max(0, y0)...max(max(0, y0), ye) {
            let py = Float(y) / s
            for x in max(0, x0)...max(max(0, x0), xe) {
                let px = Float(x) / s
                let k = y * w + x
                var hh = SandField.vnoise(px / 95, py / 95) * 2.2 + SandField.vnoise(px / 13, py / 13) * 0.35
                hh += SandField.hash(Int32(x), Int32(y &+ 7919)) * 0.28
                var m: UInt8 = 0
                var userRing: Float = 0
                for st in stones {
                    let d = st.dist(px, py)
                    if d < 1.16 { m = 1 }
                    if st.user {
                        // a placed pebble's berm is an impression in the editable height, never in the pristine base
                        if d > 1.0 && d < 2.2 { let t = (d - 1.30) / 0.40; userRing += 0.85 * expf(-t * t) }
                    } else if d > 1.0 && d < 1.9 {
                        let t = (d - 1.35) / 0.22; hh += 1.1 * expf(-t * t)
                    }
                }
                hb[2 * k] = hh + min(userRing, 1.0); hb[2 * k + 1] = hh; mask[k] = m
                owner[k] = 0
            }
        }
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
    private var presetStones: [SandStone] = []
    private var userStones: [SandStone] = []
    private var stones: [SandStone] { presetStones + userStones }
    private var time: Float = 0

    // options
    private var tool: SandTool = .rake
    private var sandType = "dune", tineCount = 5, idleMode = "never", stampShape = "shell"
    private var grain: Float = 0.4
    private var volume: Float = 1
    private var builtStones = "", builtSize = CGSize.zero
    private var clearToken = 0.0
    private let options: WorldSettings
    private var generation = 0
    override var isReady: Bool { field?.ready == true && tex != nil }
    override var debugState: String { super.debugState + " tool=\(tool) userStones=\(userStones.count) down=\(pointerDown)" }

    // dirty region (texels)
    private var dirty: (x0: Int, y0: Int, x1: Int, y1: Int)?

    // stroke
    private var head: CGPoint?
    private var dirX: Float = 0, dirY: Float = 0
    private var haveDir = false
    private var strokeID: UInt8 = 0
    private var tipPrevIn = [Bool](repeating: false, count: 16)
    private var tipPos = [CGPoint](repeating: .zero, count: 16)
    private var colliding = false
    private var pointerDown = false
    private var speed: Float = 0
    private var energy: Float = 0
    private var carvedSince = false
    private var lastEvent: TimeInterval = 0
    private var lastCarveTime: Double = CACurrentMediaTime()
    private var flatAccum: Float = 0
    private var stampSeed: Float = 1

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
        var rebuilt = false
        tool = SandTool(rawValue: o.string("tool", "rake")) ?? .rake
        sandType = o.string("sand", "dune")
        let tc = Int(o.double("tines", 5)); tineCount = [3, 5, 7].contains(tc) ? tc : 5
        idleMode = o.string("idle", "never")
        stampShape = o.string("stamp", "shell")
        grain = Float(o.double("grain", 0.4))
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        switch sandType {
        case "white": uniforms.sandCol = SIMD4(srgb(0.93, 0.90, 0.84), 1); uniforms.grain.z = 0.994
        case "grey": uniforms.sandCol = SIMD4(srgb(0.50, 0.49, 0.48), 1); uniforms.grain.z = 0.99
        case "black": uniforms.sandCol = SIMD4(srgb(0.11, 0.11, 0.125), 1); uniforms.grain.z = 0.972
        default: uniforms.sandCol = SIMD4(srgb(0.86, 0.72, 0.52), 1); uniforms.grain.z = 0.9935
        }
        uniforms.grain.x = 1 + (grain * 2.6).rounded(.down)     // grain cell size in texels
        uniforms.grain.y = 0.06 + 0.5 * grain                   // micro-relief strength
        let sm = o.string("stones", "three")
        if sm != builtStones { builtStones = sm; rebuildField(); rebuilt = true }
        let token = o.double("clearToken", 0)
        if token != clearToken { clearToken = token; if !userStones.isEmpty { userStones.removeAll(); savePebbles(); rebuildField(); rebuilt = true } }
        return rebuilt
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

    // User-placed pebbles persist as fractions of the panel so they survive restarts and size changes.
    private func loadPebbles(_ size: CGSize) {
        guard let raw = UserDefaults.standard.array(forKey: "sand.pebbles") as? [[Double]] else { userStones = []; return }
        userStones = raw.prefix(9).compactMap { a in
            guard a.count == 6 else { return nil }
            return SandStone(cx: Float(a[0] * Double(size.width)), cy: Float(a[1] * Double(size.height)), rx: Float(a[2]), ry: Float(a[3]), rot: Float(a[4]), seed: Float(a[5]), tone: Float(a[5].truncatingRemainder(dividingBy: 1)), user: true)
        }
    }
    private func savePebbles() {
        let w = Double(builtSize.width), h = Double(builtSize.height)
        UserDefaults.standard.set(userStones.map { [Double($0.cx) / w, Double($0.cy) / h, Double($0.rx), Double($0.ry), Double($0.rot), Double($0.seed)] }, forKey: "sand.pebbles")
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
        presetStones = layoutStones(builtSize)
        loadPebbles(builtSize)
        let st = stones
        let f = SandField(w: w, h: h, scale: scale)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            f.generate(stones: st)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, gen == self.generation else { return }
                    newTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: f.hb, bytesPerRow: w * 8)
                    self.field = f; self.tex = newTex
                    self.dirty = nil; self.head = nil; self.carvedSince = false
                }
            }
        }
    }

    // MARK: Lifecycle

    func appear() { reloadOptions(); startRendering() }
    func disappear() {
        stopRendering()
        Synth.shared.silenceBeds()
        pointerDown = false; head = nil
    }

    // MARK: Tool geometry

    private struct Shape { var count: Int; var spacing: Float; var core: Float; var outer: Float; var depth: Float; var berm: Float; var tipR: Float }
    private var shape: Shape {
        switch tool {
        case .comb: return Shape(count: 13, spacing: 3.7, core: 1.0, outer: 2.6, depth: 1.05, berm: 0.26, tipR: 0.9)
        case .finger: return Shape(count: 1, spacing: 0, core: 4.4, outer: 10.0, depth: 1.45, berm: 0.5, tipR: 4.4)
        case .smoother: return Shape(count: 9, spacing: 5.4, core: 0, outer: 0, depth: 0, berm: 0, tipR: 2.0)
        default: return Shape(count: tineCount, spacing: tineCount == 3 ? 14 : (tineCount == 5 ? 10 : 8), core: 2.7, outer: 6.6, depth: 1.7, berm: 0.62, tipR: 2.6)
        }
    }

    private func tipPositions(center: CGPoint, dir: (Float, Float), shape: Shape) -> [CGPoint] {
        let px = -dir.1, py = dir.0
        return (0..<shape.count).map { t in
            let off = (Float(t) - Float(shape.count - 1) / 2) * shape.spacing
            return CGPoint(x: center.x + CGFloat(px * off), y: center.y + CGFloat(py * off))
        }
    }

    /// Pushes the tool out of any stone so tines go around them. Returns the corrected centre and whether it was blocked.
    private func constrain(_ c: CGPoint, dir: (Float, Float), shape: Shape) -> (CGPoint, Bool) {
        var p = c
        var blocked = false
        let all = stones
        for _ in 0..<4 {
            var push = CGVector.zero
            for tp in tipPositions(center: p, dir: dir, shape: shape) {
                for st in all {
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

    // MARK: Carving and shaping

    private func markDirty(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        if var d = dirty { d.x0 = min(d.x0, x0); d.y0 = min(d.y0, y0); d.x1 = max(d.x1, x1); d.y1 = max(d.y1, y1); dirty = d }
        else { dirty = (x0, y0, x1, y1) }
    }

    /// Carve one tip stamp. Returns true when it crossed a furrow that already existed.
    private func carve(_ f: SandField, tx: Float, ty: Float, _ sp: Shape) -> Bool {
        let s = f.scale, w = f.w, h = f.h
        let cxp = Int(tx * s), cyp = Int(ty * s)
        let R = Int(sp.outer * s) + 1
        var crossed = false
        if cxp >= 0, cyp >= 0, cxp < w, cyp < h {
            let k = cyp * w + cxp
            let depth = f.hb[2 * k + 1] - f.hb[2 * k]
            crossed = depth > sp.depth * 0.5 && f.owner[k] != strokeID
        }
        let rc = sp.core * s, ro = sp.outer * s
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
                    f.hb[2 * k] += (base - sp.depth - f.hb[2 * k]) * 0.55 * (wgt * (2 - wgt))
                    if wgt > 0.35 { f.owner[k] = strokeID }
                } else {
                    let wgt = sinf((d - rc) / (ro - rc) * .pi)
                    let cur = f.hb[2 * k]
                    // raise a low spot to the tool's own berm, and shave anything taller (old berms, impressions) back down to it
                    let goal = min(max(cur, base - 0.3), base + sp.berm)
                    f.hb[2 * k] += (goal - cur) * 0.5 * wgt + max(0, base + sp.berm - cur) * 0.24 * wgt
                }
                x0 = min(x0, ix); y0 = min(y0, iy); x1 = max(x1, ix); y1 = max(y1, iy)
            }
        }
        if x1 >= 0 { markDirty(x0 - 1, y0 - 1, x1 + 1, y1 + 1); carvedSince = true }
        return crossed
    }

    /// Press the sand flat in a band centred here, running perpendicular to the direction of travel.
    private func flatten(_ f: SandField, cx: Float, cy: Float, dir: (Float, Float)) {
        let s = f.scale
        let halfW: Float = 24, halfT: Float = 5
        let R = Int((halfW + halfT) * s) + 2
        let px = -dir.1, py = dir.0       // along the bar
        let ccx = Int(cx * s), ccy = Int(cy * s)
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for dy in -R...R {
            let iy = ccy + dy; if iy < 1 || iy >= f.h - 1 { continue }
            for dx in -R...R {
                let ix = ccx + dx; if ix < 1 || ix >= f.w - 1 { continue }
                let k = iy * f.w + ix
                if f.mask[k] != 0 { continue }
                let ux = (Float(ix) + 0.5) / s - cx, uy = (Float(iy) + 0.5) / s - cy
                let along = ux * px + uy * py, across = ux * dir.0 + uy * dir.1
                let ex = max(0, abs(along) - halfW), ey = max(0, abs(across) - halfT)
                let dd = hypotf(ex, ey)
                if dd > 3 { continue }
                let wgt = 1 - dd / 3
                let before = abs(f.hb[2 * k] - f.hb[2 * k + 1])
                f.hb[2 * k] += (f.hb[2 * k + 1] - f.hb[2 * k]) * 0.55 * wgt
                flatAccum += before * 0.002 * wgt
                f.owner[k] = 0
                x0 = min(x0, ix); y0 = min(y0, iy); x1 = max(x1, ix); y1 = max(y1, iy)
            }
        }
        if x1 >= 0 { markDirty(x0 - 1, y0 - 1, x1 + 1, y1 + 1) }
    }

    /// Leaves an impression (shell, leaf or ring) in the sand.
    private func stamp(_ f: SandField, at p: CGPoint, angle: Float) {
        let s = f.scale
        let R: Float = 44
        let cxp = Int(Float(p.x) * s), cyp = Int(Float(p.y) * s), Ri = Int(R * s)
        let ca = cosf(angle), sa = sinf(angle)
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for dy in -Ri...Ri {
            let iy = cyp + dy; if iy < 1 || iy >= f.h - 1 { continue }
            for dx in -Ri...Ri {
                let ix = cxp + dx; if ix < 1 || ix >= f.w - 1 { continue }
                let k = iy * f.w + ix
                if f.mask[k] != 0 { continue }
                let wx = (Float(ix) + 0.5) / s - Float(p.x), wy = (Float(iy) + 0.5) / s - Float(p.y)
                let u = ca * wx + sa * wy, v = -sa * wx + ca * wy       // u across, v along (up is -v)
                var sdf: Float = 99, relief: Float = 1
                switch stampShape {
                case "ring":
                    let r = hypotf(u, v)
                    sdf = abs(r - 22) - 4.2; relief = 1
                case "leaf":
                    let a: Float = 15, b: Float = 34
                    let e = hypotf(u / a, v / b)
                    sdf = (e - 1) * 12
                    let vein = min(1, abs(u) / 2.2)                         // midrib groove
                    let side = 0.30 + 0.70 * abs(sinf((v - abs(u) * 1.7) * 0.62))
                    relief = 0.15 + 0.85 * min(vein, side)
                default: // shell: a fan with radial ribs, hinge at the bottom
                    let vv = -v - 2          // distance up from the hinge
                    let r = hypotf(u, vv), th = atan2f(u, max(vv, 0.001))
                    let tmax: Float = 1.05
                    let outer = r - 36 * (1 - powf(abs(th) / tmax, 6) * 0.35)
                    let wedge = (abs(th) - tmax) * max(r, 6) * 0.7
                    sdf = max(outer, wedge, -vv - 1)
                    relief = 0.10 + 0.90 * (0.5 + 0.5 * cosf(th / tmax * .pi * 6.5)) * min(1, r / 8)
                }
                if sdf > 4.0 { continue }
                let base = f.hb[2 * k + 1]
                var target = f.hb[2 * k]
                if sdf < 0 {
                    let edge = min(1, -sdf / 1.6)
                    target = base - 2.1 * edge * (0.30 + 0.70 * relief)
                    f.hb[2 * k] += (target - f.hb[2 * k]) * 0.9
                } else {
                    let rim = 0.55 * expf(-(sdf * sdf) / 2.4)           // pushed-up edge
                    f.hb[2 * k] += (max(f.hb[2 * k], base + rim) - f.hb[2 * k]) * 0.8
                }
                f.owner[k] = 0
                x0 = min(x0, ix); y0 = min(y0, iy); x1 = max(x1, ix); y1 = max(y1, iy)
            }
        }
        if x1 >= 0 { markDirty(x0 - 1, y0 - 1, x1 + 1, y1 + 1); carvedSince = true }
    }

    // MARK: Pebbles

    private func placePebble(at p: CGPoint) {
        guard let f = field else { return }
        // clicking an existing user pebble lifts it
        if let i = userStones.firstIndex(where: { $0.dist(Float(p.x), Float(p.y)) < 1.15 }) {
            let st = userStones.remove(at: i)
            liftPebble(st, f)
            savePebbles()
            let s = Synth.shared
            s.grain(freq: 520, q: 2.5, gain: 0.08, dur: 0.05, send: 0.2, pan: 0, click: 0.8)
            Haptics.shared.play(.levelChange)
            return
        }
        guard userStones.count < 9 else { NSSound.beep(); return }
        let rx = Float.random(in: 9...15)
        let st = SandStone(cx: Float(p.x), cy: Float(p.y), rx: rx, ry: rx * Float.random(in: 0.72...1.0), rot: Float.random(in: 0..<(2 * .pi)),
                           seed: Float.random(in: 1...40), tone: Float.random(in: 0...1), user: true)
        // not on top of another stone
        for o in stones where o.dist(st.cx, st.cy) < 1.3 { NSSound.beep(); return }
        userStones.append(st)
        settlePebble(st, f)
        savePebbles()
        let s = Synth.shared
        s.grain(freq: 190, q: 2.0, gain: 0.16, dur: 0.07, send: 0.3, pan: 0, click: 1.0)
        s.grain(freq: 640, q: 3.0, gain: 0.07, dur: 0.035, send: 0.25, pan: 0, click: 1.2)
        Haptics.shared.play(.levelChange)
    }

    /// Height profile a pebble pushes into the base sand: a raised berm outside its outline and a seat under it.
    private func pebbleProfile(_ d: Float) -> Float {
        let berm: Float = d > 1.0 ? 0.85 * expf(-powf((d - 1.30) / 0.40, 2)) : 0
        let settle: Float = d < 1.0 ? 0.5 * (1 - min(1, max(0, (d - 0.9) / 0.1))) : 0
        return berm - settle
    }

    /// Sets a pebble into the sand. Nothing is reset: the sand under the rock settles, marks near it are pushed
    /// outward and softened, and a smooth berm rises just outside its (irregular) silhouette. Only pixels within
    /// a radial falloff of the pebble are written, so there are no rectangular artifacts.
    private func settlePebble(_ st: SandStone, _ f: SandField) {
        let s = f.scale
        let reach: Float = 2.4
        let r = max(st.rx, st.ry)
        let pr = reach * r + 3
        let x0 = max(0, Int((st.cx - pr) * s)), x1 = min(f.w - 1, Int((st.cx + pr) * s))
        let y0 = max(0, Int((st.cy - pr) * s)), y1 = min(f.h - 1, Int((st.cy + pr) * s))
        guard x1 >= x0, y1 >= y0 else { return }
        let rw = x1 - x0 + 1, rh = y1 - y0 + 1
        // snapshot of the marks (height relative to the undisturbed base) before they are displaced
        var delta = [Float](repeating: 0, count: rw * rh)
        for y in y0...y1 { for x in x0...x1 { let k = y * f.w + x; delta[(y - y0) * rw + (x - x0)] = f.hb[2 * k] - f.hb[2 * k + 1] } }
        func sampleDelta(_ px: Float, _ py: Float) -> Float {
            let ix = min(max(Int((px * s).rounded()), x0), x1), iy = min(max(Int((py * s).rounded()), y0), y1)
            return delta[(iy - y0) * rw + (ix - x0)]
        }
        let all = stones
        for y in y0...y1 {
            for x in x0...x1 {
                let px = (Float(x) + 0.5) / s, py = (Float(y) + 0.5) / s
                let k = y * f.w + x
                let d = st.dist(px, py)
                if d < reach {
                    var nd = delta[(y - y0) * rw + (x - x0)]
                    if d > 0.95 {
                        // marks flow radially away from the rock and soften as they go
                        let vx = px - st.cx, vy = py - st.cy
                        let l = max(hypotf(vx, vy), 0.001)
                        let push = 0.5 * r * expf(-powf((d - 1.0) / 0.7, 2))
                        let sx = px - vx / l * push, sy = py - vy / l * push
                        nd = st.dist(sx, sy) < 1.02 ? 0 : sampleDelta(sx, sy) * (1 - 0.35 * expf(-powf((d - 1.0) / 0.9, 2)))
                    }
                    // Everything below is written to the editable height only. The base stays pristine sand.
                    let profile = pebbleProfile(d)
                    var nh: Float
                    if d < 1.0 { nh = max(nd + profile, -0.55) }                  // the seat can never dig deeper than one seat
                    else { nh = nd >= 1.0 ? nd : min(nd + profile, 1.0) }          // nor can the berm stack up on repeats
                    f.hb[2 * k] = f.hb[2 * k + 1] + nh
                }
                var m: UInt8 = 0
                for o in all where o.dist(px, py) < 1.16 { m = 1; break }
                f.mask[k] = m
                if d < 1.16 { f.owner[k] = 0 }
            }
        }
        markDirty(x0, y0, x1, y1)
    }

    /// Lifting a pebble only stops it blocking the tools. Its seat and berm stay in the editable height, exactly like
    /// a stamp, so raking, combing, the smoother, Smooth and Smooth-after-idle all clear them like any other mark.
    private func liftPebble(_ st: SandStone, _ f: SandField) {
        let s = f.scale
        let pr = 2.4 * max(st.rx, st.ry) + 3
        let x0 = max(0, Int((st.cx - pr) * s)), x1 = min(f.w - 1, Int((st.cx + pr) * s))
        let y0 = max(0, Int((st.cy - pr) * s)), y1 = min(f.h - 1, Int((st.cy + pr) * s))
        guard x1 >= x0, y1 >= y0 else { return }
        let all = stones
        for y in y0...y1 { for x in x0...x1 {
            let px = (Float(x) + 0.5) / s, py = (Float(y) + 0.5) / s
            var m: UInt8 = 0
            for o in all where o.dist(px, py) < 1.16 { m = 1; break }
            f.mask[y * f.w + x] = m
        } }
        markDirty(x0, y0, x1, y1)
    }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        guard let f = field, f.ready else { return }
        lastEvent = e.timestamp
        let sp = shape
        switch e.phase {
        case .down:
            if tool == .pebble { placePebble(at: e.location); return }
            if tool == .stamp {
                stamp(f, at: e.location, angle: Float.random(in: -0.5...0.5) + (stampShape == "ring" ? 0 : Float.random(in: -0.3...0.3)))
                let s = Synth.shared
                s.grain(freq: 150, q: 1.6, gain: 0.20, dur: 0.09, send: 0.3, pan: 0, click: 0.9)
                s.grain(freq: 1200, q: 0.9, gain: 0.06, dur: 0.06, send: 0.2, pan: 0, click: 0.6)
                Haptics.shared.play(.levelChange)
                return
            }
            pointerDown = true
            strokeID = strokeID &+ 1; if strokeID == 0 { strokeID = 1 }
            haveDir = false; head = nil
            tipPrevIn = [Bool](repeating: false, count: 16)
            colliding = false
            let s = Synth.shared
            switch tool {
            case .finger: s.grain(freq: 600, q: 0.8, gain: 0.03, dur: 0.09, send: 0.1, pan: 0, click: 0.1)
            case .smoother: s.grain(freq: 500, q: 0.7, gain: 0.05, dur: 0.12, send: 0.15, pan: 0, click: 0)
            case .comb: s.grain(freq: 2400, q: 0.9, gain: 0.04, dur: 0.07, send: 0.15, pan: 0, click: 0.3)
            default: s.grain(freq: 900, q: 0.8, gain: 0.07, dur: 0.12, send: 0.2, pan: 0, click: 0.4)
            }
            head = e.location
            dirX = 0; dirY = 1
        case .up, .exited:
            pointerDown = false; head = nil
        case .dragged:
            guard pointerDown, let last = head, tool != .stamp, tool != .pebble else { return }
            let dx = Float(e.location.x - last.x), dy = Float(e.location.y - last.y)
            let d = hypotf(dx, dy)
            if d < 1.5 { return }
            let nx = dx / d, ny = dy / d
            let haveOld = haveDir
            let oldDir = (dirX, dirY)
            if !haveDir { dirX = nx; dirY = ny; haveDir = true }
            else {
                // smooth the heading so curves look hand-drawn (a finger turns freely)
                let k = tool == .finger ? 1 : min(1, d / 16) * 0.55 + 0.08
                var ax = dirX * (1 - k) + nx * k, ay = dirY * (1 - k) + ny * k
                let l = max(hypotf(ax, ay), 0.001); ax /= l; ay /= l
                dirX = ax; dirY = ay
            }
            let (target, blocked) = constrain(e.location, dir: (dirX, dirY), shape: sp)
            if blocked && !colliding { Haptics.shared.play(.levelChange) }
            colliding = blocked
            let tips0 = tipPositions(center: last, dir: haveOld ? oldDir : (dirX, dirY), shape: sp)
            let tips1 = tipPositions(center: target, dir: (dirX, dirY), shape: sp)
            var maxMove: CGFloat = 0
            for i in 0..<sp.count { maxMove = max(maxMove, hypot(tips1[i].x - tips0[i].x, tips1[i].y - tips0[i].y)) }
            let steps = max(1, Int(maxMove / (tool == .comb ? 0.8 : (tool == .smoother ? 3.0 : (tool == .finger ? 1.8 : 1.1)))))
            for sIdx in 1...steps {
                let t = CGFloat(sIdx) / CGFloat(steps)
                var crossings = 0
                var cur = [CGPoint]()
                for i in 0..<sp.count {
                    let tp = CGPoint(x: tips0[i].x + (tips1[i].x - tips0[i].x) * t, y: tips0[i].y + (tips1[i].y - tips0[i].y) * t)
                    cur.append(tp)
                    if tool != .smoother {
                        if carve(f, tx: Float(tp.x), ty: Float(tp.y), sp) { if !tipPrevIn[i] { crossings += 1 }; tipPrevIn[i] = true } else { tipPrevIn[i] = false }
                    }
                }
                if tool == .smoother {
                    let cx = Float(cur.reduce(0) { $0 + $1.x }) / Float(cur.count), cy = Float(cur.reduce(0) { $0 + $1.y }) / Float(cur.count)
                    flatten(f, cx: cx, cy: cy, dir: (dirX, dirY))
                    if flatAccum > 0.35 { flatAccum = 0; Haptics.shared.play(.alignment) }
                }
                if crossings > 0 && tool != .comb { Haptics.shared.play(.alignment) }
                else if crossings > 2 && tool == .comb { Haptics.shared.play(.alignment) }
                for i in 0..<cur.count { tipPos[i] = cur[i] }
            }
            head = target
            speed = Float(min(e.speed, 3000))
            // grains scale with speed; each tool has its own character
            let s = Synth.shared
            if tool == .rake, Float.random(in: 0...1) < min(0.8, speed / 900) {
                s.grain(freq: Float.random(in: 3800...8200), q: Float.random(in: 0.9...2.2), gain: Float.random(in: 0.03...0.07) * min(1, speed / 500), dur: Float.random(in: 0.008...0.022), send: 0.12, pan: Float.random(in: -0.3...0.3), click: 0.6)
            } else if tool == .comb, Float.random(in: 0...1) < min(0.9, speed / 700) {
                s.grain(freq: Float.random(in: 6500...11000), q: Float.random(in: 1.2...3), gain: Float.random(in: 0.015...0.035) * min(1, speed / 500), dur: Float.random(in: 0.005...0.012), send: 0.1, pan: Float.random(in: -0.3...0.3), click: 0.3)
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
        guard let cb = core.queue.makeCommandBuffer() else { return }
        guard let f = field, f.ready, let tex else {
            // still preparing the sand: present a flat sand colour instead of leaving the layer empty
            drawPlaceholder(cb, drawable)
            return
        }
        time += Float(dt)
        let now = CACurrentMediaTime()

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
                tex.replace(region: MTLRegionMake2D(x0, y0, w, h), mipmapLevel: 0, withBytes: f.hb + (y0 * f.w + x0) * 2, bytesPerRow: f.w * 8)
            }
            dirty = nil
        }

        if idleMode != "never", carvedSince, sweepT < 0, !pointerDown {
            let limit: Double = idleMode == "1min" ? 60 : 300
            if now - lastCarveTime > limit { smooth() }
        }
        if pointerDown || dirty != nil { lastCarveTime = now }

        // continuous sound follows speed; each tool has its own voice
        let moving = pointerDown && now - lastEvent < 0.12
        let target: Float = moving ? min(1, speed / 700) : 0
        energy += (target - energy) * (target > energy ? 0.25 : 0.12)
        speed *= 0.92
        let sy = Synth.shared
        let sweeping: Float = sweepT >= 0 ? 1 : 0
        switch tool {
        case .rake:
            sy.bed(0, gain: energy * 0.22 + sweeping * 0.11, cutoff: 1500 + 3800 * energy + sweeping * 600, q: 0.55, type: 0, send: 0.12)
            sy.bed(1, gain: energy * 0.13 + sweeping * 0.06, cutoff: 420 + 500 * energy, q: 0.5, type: 1, send: 0.05)
        case .comb:
            sy.bed(0, gain: energy * 0.09 + sweeping * 0.11, cutoff: 5200 + 2600 * energy, q: 0.7, type: 0, send: 0.1)
            sy.bed(1, gain: energy * 0.03 + sweeping * 0.06, cutoff: 700 + 400 * energy, q: 0.5, type: 1, send: 0.05)
        case .finger:
            sy.bed(0, gain: energy * 0.06 + sweeping * 0.11, cutoff: 900 + 1300 * energy, q: 0.45, type: 0, send: 0.1)
            sy.bed(1, gain: energy * 0.05 + sweeping * 0.06, cutoff: 300 + 250 * energy, q: 0.5, type: 1, send: 0.05)
        case .smoother:
            sy.bed(0, gain: energy * 0.13 + sweeping * 0.11, cutoff: 700 + 900 * energy, q: 0.4, type: 0, send: 0.14)
            sy.bed(1, gain: energy * 0.10 + sweeping * 0.06, cutoff: 260 + 220 * energy, q: 0.5, type: 1, send: 0.06)
        default:
            sy.bed(0, gain: sweeping * 0.11, cutoff: 1500 + sweeping * 600, q: 0.55, type: 0, send: 0.12)
            sy.bed(1, gain: sweeping * 0.06, cutoff: 420, q: 0.5, type: 1, send: 0.05)
        }

        // uniforms
        uniforms.a.z = f.scale; uniforms.a.w = time
        let sp = shape
        let showTips = pointerDown && head != nil && tool != .stamp && tool != .pebble
        uniforms.head.x = showTips ? 1 : 0
        uniforms.head.y = Float(sp.count)
        uniforms.head.w = sp.tipR
        uniforms.tool.x = tool == .smoother ? 1 : 0
        uniforms.grain.w = Float(min(stones.count, 12))
        var stoneBuf = [SIMD4<Float>](repeating: .zero, count: 24)
        for (i, s) in stones.prefix(12).enumerated() { stoneBuf[i] = SIMD4(s.cx, s.cy, s.rx, s.ry); stoneBuf[12 + i] = SIMD4(s.rot, s.seed, 1, s.tone) }
        var tips = [SIMD4<Float>](repeating: .zero, count: 16)
        for i in 0..<min(sp.count, 16) { tips[i] = SIMD4(Float(tipPos[i].x), Float(tipPos[i].y), 1, 0) }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<SandUniforms>.size, index: 0)
        enc.setFragmentBytes(&stoneBuf, length: 24 * 16, index: 1)
        enc.setFragmentBytes(&tips, length: 16 * 16, index: 2)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }

    private func drawPlaceholder(_ cb: MTLCommandBuffer, _ drawable: CAMetalDrawable) {
        let c = uniforms.sandCol
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        cb.makeRenderCommandEncoder(descriptor: pass)!.endEncoding()
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        if tool == .pebble { return }
        let curve: (Double) -> CGPoint = { t in CGPoint(x: w * (0.14 + 0.72 * t), y: h * (0.55 + 0.13 * sin(t * 6.5))) }
        if tool == .stamp {
            runGesture(duration: 0.05, down: true, path: { _ in CGPoint(x: w * 0.5, y: h * 0.62) }, handler: { [weak self] e in self?.pointer(e) })
            return
        }
        runGesture(duration: 1.1, down: true, path: curve, handler: { [weak self] e in self?.pointer(e) })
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
    func demo() { view?.demo() }
    /// Smooth button.
    func smooth() { view?.smooth() }
}
