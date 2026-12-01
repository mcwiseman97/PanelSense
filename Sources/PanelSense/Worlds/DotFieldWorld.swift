import AppKit
import Metal
import simd
import QuartzCore

private let dotsSrc = MetalCore.common + GlowShaders.source + """
struct DotU { float4 view; float4 c0; float4 c1; };
fragment float4 dotsBgFrag(VOut in [[stage_in]], constant DotU& U [[buffer(0)]]) {
    float3 col = mix(U.c0.rgb, U.c1.rgb, in.uv.y);
    col += (hash21(in.pos.xy) - .5) / 400.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class DotFieldView: MetalSurfaceView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private struct Dot { var bx: Float, by: Float, dx: Float = 0, dy: Float = 0, vx: Float = 0, vy: Float = 0, m: Float = 0, row: Int, rowF: Float, hot = false }
    private var dots: [Dot] = []
    private struct Ring { var x: Float, y: Float, t: Float }
    private var rings: [Ring] = []

    private var px: Float = 0, py: Float = 0
    private var inside = false
    private var size = CGSize.zero
    private var time: Float = 0
    private var lastTick: Double = 0

    // options
    private var spacing: Float = 22, lens: Float = 0.5, color = "accent", ticks = true
    private var volume: Float = 1
    private var builtSpacing: Float = 0
    private var accent = SIMD3<Float>(0.04, 0.5, 1)
    private let pent: [Float] = [0, 2, 4, 7, 9, 12, 14, 16, 19, 21]

    init(settings: WorldSettings) {
        options = settings
        lib = core.library("dots", source: dotsSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "dotsBgFrag", format: .rgba16Float)
        batch = GlowBatch(capacity: 9000, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        spacing = ["fine": 16, "regular": 22, "wide": 30][o.string("spacing", "regular")] ?? 22
        lens = Float(o.double("lens", 0.5))
        color = o.string("color", "accent"); ticks = o.string("ticks", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        refreshAccent()
        if spacing != builtSpacing { builtSpacing = spacing; layoutDots(); return true }
        return false
    }

    private func refreshAccent() {
        let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        accent = SIMD3(powf(Float(c.redComponent), 2.2), powf(Float(c.greenComponent), 2.2), powf(Float(c.blueComponent), 2.2))
    }

    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        layoutDots()
    }

    private func layoutDots() {
        guard size.width > 10 else { return }
        let W = Float(size.width), H = Float(size.height), S = spacing
        let cols = Int((W - 24) / S) + 1, rows = Int((H - 44) / S) + 1
        let ox = (W - Float(cols - 1) * S) / 2, oy = (H - Float(rows - 1) * S) / 2
        dots = []
        for j in 0..<rows { for i in 0..<cols { dots.append(Dot(bx: ox + Float(i) * S, by: oy + Float(j) * S, row: j, rowF: Float(j) / Float(max(1, rows - 1)))) } }
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            if e.phase == .down {
                rings.append(Ring(x: px, y: py, t: 0))
                let s = Synth.shared
                s.partials(freq: 98, gain: 0.10, decay: 1.8, send: 0.5, pan: 0, set: 2)
                s.partials(freq: 196.4, gain: 0.035, decay: 1.2, send: 0.5, pan: 0, set: 2)
                Haptics.shared.play(.levelChange)
            }
        }
    }

    private func hsv(_ h: Float, _ s: Float, _ v: Float) -> SIMD3<Float> {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = v * s, x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Float, Float, Float)
        switch Int(hh) { case 0: (r, g, b) = (c, x, 0); case 1: (r, g, b) = (x, c, 0); case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c); case 4: (r, g, b) = (x, 0, c); default: (r, g, b) = (c, 0, x) }
        return SIMD3(powf(r + m, 2.2), powf(g + m, 2.2), powf(b + m, 2.2))
    }

    private func dotColor(m: Float, rowF: Float) -> SIMD3<Float> {
        switch color {
        case "mono": return SIMD3(repeating: 0.55 + 0.45 * m)
        case "aurora": return hsv(210 + m * 90 - rowF * 70, 0.55 + 0.25 * m, 0.95)
        default:
            // accent, lifting towards white as the lens swells it
            return simd_mix(accent * 1.1, SIMD3(1, 1, 1), SIMD3(repeating: 0.25 * m))
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, !dots.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        let sigma = 34 + 36 * lens
        let push = 16 * (0.6 + 0.8 * lens)
        for i in rings.indices { rings[i].t += fdt }
        rings.removeAll { $0.t > 1.83 }
        let damp = expf(-21.4 * fdt), mRate = 1 - powf(0.7, fdt * 60)
        let now = CACurrentMediaTime()
        var ticksThisFrame = 0
        let W = Float(size.width)
        for i in dots.indices {
            var d = dots[i]
            var fx: Float = 0, fy: Float = 0, m: Float = 0
            if inside {
                let ex = d.bx - px, ey = d.by - py, dd = hypotf(ex, ey)
                m = expf(-dd * dd / (2 * sigma * sigma))
                if dd > 0.5 { fx += ex / dd * m * push; fy += ey / dd * m * push }
            }
            for r in rings {
                let ex = d.bx - r.x, ey = d.by - r.y, dd = hypotf(ex, ey), rr = r.t * 204
                let w = expf(-powf((dd - rr) / 20, 2)) * (1 - r.t / 1.83)
                if dd > 0.5 && w > 0.001 { fx += ex / dd * w * 14; fy += ey / dd * w * 14; m = max(m, w * 0.8) }
            }
            d.vx += (fx - d.dx) * 576 * fdt; d.vy += (fy - d.dy) * 576 * fdt
            d.vx *= damp; d.vy *= damp
            d.dx += d.vx * fdt; d.dy += d.vy * fdt
            d.m += (m - d.m) * mRate
            if d.m > 0.55 && !d.hot {
                d.hot = true
                if ticks && ticksThisFrame < 3 && now - lastTick > 0.026 {
                    ticksThisFrame += 1; lastTick = now
                    let note = pent[min(pent.count - 1, Int(d.rowF * Float(pent.count)))]
                    let f = 523.25 * powf(2, note / 12)
                    Synth.shared.partials(freq: f, gain: 0.028, decay: 0.07, send: 0.32, pan: (d.bx / W - 0.5) * 0.9, set: 3)
                    Haptics.shared.play(.alignment)
                }
            } else if d.m < 0.3 { d.hot = false }
            dots[i] = d
        }
        Synth.shared.bed(0, gain: 0.004, cutoff: 260, q: 0.5, type: 1, send: 0.2)

        batch.reset()
        for d in dots {
            let s = 1.5 + d.m * 5.2
            let X = d.bx + d.dx, Y = d.by + d.dy
            let c = dotColor(m: d.m, rowF: d.rowF)
            if d.m > 0.12 {
                batch.add(GlowInst(pos: SIMD2(X, Y), radius: s * 3.6, intensity: d.m * 0.9, color: SIMD4(c, 1), param: SIMD4(0, 2.0, 0, 0)))
            }
            batch.add(GlowInst(pos: SIMD2(X, Y), radius: s, intensity: 0.42 + d.m * 0.9, color: SIMD4(c, 1), param: SIMD4(1, 0.35, 0, 0)))
            batch.add(GlowInst(pos: SIMD2(X - s * 0.28, Y - s * 0.32), radius: s * 0.55, intensity: 0.20 + d.m * 0.55, color: SIMD4(1, 1, 1, 1), param: SIMD4(0, 1.5, 0, 0)))
        }

        let H = Float(size.height)
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD4<Float> { SIMD4(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2), 1) }
        var u = [SIMD4<Float>](repeating: .zero, count: 3)
        u[0] = SIMD4(W, H, time, 0); u[1] = lin(0.086, 0.094, 0.114); u[2] = lin(0.02, 0.024, 0.03)
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: 48, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(W, H))
        enc.endEncoding()
        bloom.strength = SIMD4(0.35, 0.5, 1.0, 0.25)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 0.9, down: false, path: { t in CGPoint(x: w * (0.3 + 0.4 * t), y: h * (0.4 + 0.1 * sin(t * 6))) }, handler: { [weak self] e in self?.pointer(e) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.pointer(PointerEvent(location: CGPoint(x: w * 0.5, y: h * 0.5), velocity: .zero, pressure: 0.6, phase: .down, isDown: true, timestamp: ProcessInfo.processInfo.systemUptime))
        }
    }
}

@MainActor
final class DotFieldWorld: World {
    static var id: WorldID { .dots }
    private var view: DotFieldView?
    func makeView(settings: WorldSettings) -> NSView { let v = DotFieldView(settings: settings); view = v; return v }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    func demo() { view?.demo() }
}
