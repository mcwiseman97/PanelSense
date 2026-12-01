import AppKit
import Metal
import simd
import QuartzCore

private let tideBG = MetalCore.common + GlowShaders.source + """
struct TideU { float4 view; float4 c0; float4 c1; float4 c2; float4 shaft; };
fragment float4 tideBgFrag(VOut in [[stage_in]], constant TideU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z;
    float2 p = in.uv * size;
    float y = in.uv.y;
    float3 col = y < .5 ? mix(U.c0.rgb, U.c1.rgb, y * 2.0) : mix(U.c1.rgb, U.c2.rgb, (y - .5) * 2.0);
    // slow light shafts from the surface
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float x0 = size.x * (.12 + .27 * fi) + sin(t * .11 + fi * 1.7) * 46.0;
        float sx = p.x - x0 - p.y * (.20 + .03 * fi);
        float w = 34.0 + 16.0 * fi;
        float band = exp(-(sx * sx) / (w * w));
        float fall = pow(1.0 - y, 1.5);
        float flick = .55 + .45 * fbm(float2(fi * 3.7, p.y * .004 - t * .05));
        col += U.shaft.rgb * band * fall * flick * (.10 + .05 * sin(t * .2 + fi));
    }
    // soft bokeh motes, drifting up
    for (int i = 0; i < 20; i++) {
        float fi = float(i);
        float r = 20.0 + 52.0 * hash11(fi * 7.1);
        float sp = 3.0 + 7.0 * hash11(fi * 3.3);
        float yy = size.y + r - fract(hash11(fi * 1.7) + t * sp / (size.y + 2.0 * r)) * (size.y + 2.0 * r);
        float xx = size.x * hash11(fi * 9.9) + sin(t * .2 + fi) * 14.0;
        float d = length(p - float2(xx, yy));
        float a = (.018 + .03 * hash11(fi * 5.5)) * smoothstep(r, r * .55, d);
        a += .012 * smoothstep(r * .12, 0.0, abs(d - r * .85));
        col += U.shaft.rgb * a * 1.6;
    }
    col += (hash21(in.pos.xy) - .5) / 400.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class NightTideView: MetalSurfaceView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private struct P { var x: Float, y: Float, vx: Float = 0, vy: Float = 0, g: Float = 0, z: Float, s: Float, ph: Float }
    private var parts: [P] = []
    private struct Wake { var x: Float, y: Float, t: Float, k: Float }
    private var wake: [Wake] = []

    private var time: Float = 0
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEvent: TimeInterval = 0
    private var lastSpark: Double = 0
    private var wakeAmt: Float = 0
    private var lastWakePos = SIMD2<Float>(-999, -999)
    private var lastBurst: Double = 0

    // options
    private var glow = "cyan", afterglow = "medium", plankton = "normal", chimes = true
    private var builtCount = 0
    private var volume: Float = 1
    private var size = CGSize.zero
    private let pent: [Float] = [261.63, 293.66, 329.63, 392, 440, 523.25, 587.33, 659.25, 783.99, 880]

    init(settings: WorldSettings) {
        options = settings
        lib = core.library("tide", source: tideBG)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "tideBgFrag", format: .rgba16Float)
        batch = GlowBatch(capacity: 2400, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        glow = o.string("glow", "cyan"); afterglow = o.string("afterglow", "medium")
        plankton = o.string("plankton", "normal"); chimes = o.string("chimes", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let areaScale = size.width > 10 ? min(1, Float(size.width * size.height) / (344 * 900)) : 1
        let n = max(120, Int(Float(["sparse": 420, "normal": 820, "dense": 1300][plankton] ?? 820) * areaScale))
        if n != builtCount { builtCount = n; spawn(); return true }
        return false
    }

    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        spawn()
    }

    private func spawn() {
        guard size.width > 10 else { return }
        let W = Float(size.width), H = Float(size.height)
        parts = (0..<builtCount).map { _ in
            let z = Float.random(in: 0.35...1)
            return P(x: .random(in: 0...W), y: .random(in: 0...H), z: z, s: Float.random(in: 0.7...2) * z, ph: .random(in: 0..<6.28))
        }
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false; pvx = 0; pvy = 0
        default:
            inside = true
            px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
            lastEvent = e.timestamp
            if e.phase == .down { burstAt(px, py, strength: 1) }
        }
    }

    /// A click wakes everything nearby at once.
    private func burstAt(_ x: Float, _ y: Float, strength: Float) {
        for i in parts.indices {
            let dx = parts[i].x - x, dy = parts[i].y - y, d = hypotf(dx, dy)
            if d < 130 { let f = 1 - d / 130; parts[i].g = max(parts[i].g, f * strength); parts[i].vx += dx / (d + 1) * f * 1.4; parts[i].vy += dy / (d + 1) * f * 1.4 }
        }
        if chimes { chime(count: 2) }
        Haptics.shared.play(.generic)
    }

    private func chime(count: Int) {
        let s = Synth.shared
        for k in 0..<count {
            let n = pent[Int.random(in: 0..<pent.count)] * 2
            let delay = Double(k) * 0.09
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                s.partials(freq: n, gain: 0.034, decay: 2.2, send: 0.95, pan: Float.random(in: -0.6...0.6), set: 0)
            }
        }
    }

    private func palette() -> (core: SIMD3<Float>, mid: SIMD3<Float>, c0: SIMD3<Float>, c1: SIMD3<Float>, c2: SIMD3<Float>, shaft: SIMD3<Float>) {
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }
        switch glow {
        case "violet": return (SIMD3(0.95, 0.88, 1.0), SIMD3(0.58, 0.30, 1.0), lin(0.10, 0.045, 0.22), lin(0.06, 0.025, 0.14), lin(0.02, 0.01, 0.06), SIMD3(0.40, 0.22, 0.85))
        case "green": return (SIMD3(0.88, 1.0, 0.9), SIMD3(0.22, 1.0, 0.5), lin(0.02, 0.19, 0.12), lin(0.012, 0.11, 0.08), lin(0.004, 0.04, 0.03), SIMD3(0.18, 0.75, 0.40))
        default: return (SIMD3(0.86, 1.0, 1.0), SIMD3(0.20, 0.80, 1.0), lin(0.02, 0.165, 0.24), lin(0.012, 0.10, 0.17), lin(0.004, 0.04, 0.08), SIMD3(0.25, 0.70, 0.90))
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = Float(dt), k60 = fdt * 60
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 18); pvx *= k; pvy *= k }
        let W = Float(size.width), H = Float(size.height)
        let sp = hypotf(pvx, pvy) / 60       // px per frame, as in the prototype
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.35 : 1
        let decay = powf(["short": 0.978, "medium": 0.985, "long": 0.992][afterglow] ?? 0.985, k60)
        var fired = 0
        for i in parts.indices {
            var p = parts[i]
            p.vx += sinf(time * 0.4 + p.ph + p.y * 0.01) * 0.004 * p.z * k60 * calm
            p.vy += (cosf(time * 0.33 + p.ph + p.x * 0.01) * 0.003 * p.z - 0.0018 * p.z) * k60 * calm
            if inside {
                let dx = p.x - px, dy = p.y - py, d = hypotf(dx, dy), R: Float = 95
                if d < R {
                    let f = 1 - d / R
                    p.vx += pvx / 60 * f * 0.07 * p.z * k60; p.vy += pvy / 60 * f * 0.07 * p.z * k60
                    if sp > 0.8 { if p.g < 0.3 { fired += 1 }; p.g = max(p.g, min(1, f * 1.6 * min(1, sp / 6))) }
                }
            }
            p.x += p.vx * k60; p.y += p.vy * k60
            let damp = powf(0.97, k60); p.vx *= damp; p.vy *= damp
            p.g *= decay
            if p.x < -10 { p.x = W + 10 }; if p.x > W + 10 { p.x = -10 }
            if p.y < -10 { p.y = H + 10 }; if p.y > H + 10 { p.y = -10 }
            parts[i] = p
        }

        // wake trail
        wakeAmt += (min(sp / 14, 1) - wakeAmt) * (1 - powf(0.88, k60))
        if inside && sp > 0.6 {
            let cur = SIMD2<Float>(px, py)
            if simd_length(cur - lastWakePos) > 5 {
                wake.append(Wake(x: px, y: py, t: time, k: min(1, sp / 12)))
                lastWakePos = cur
            }
        }
        wake.removeAll { time - $0.t > 1.7 }
        if wake.count > 90 { wake.removeFirst(wake.count - 90) }

        // sound
        let now = CACurrentMediaTime()
        if chimes, fired > 2, now - lastSpark > 0.11 {
            lastSpark = now
            let n = pent[Int.random(in: 0..<pent.count)] * 2
            Synth.shared.partials(freq: n, gain: 0.032 * min(1, Float(fired) / 10), decay: 2.4, send: 0.95, pan: (px / W - 0.5) * 1.2, set: 0)
        }
        if fired > 3 && now - lastBurst > 0.09 { lastBurst = now; Haptics.shared.play(.generic) }
        Synth.shared.bed(0, gain: 0.020 + 0.008 * sinf(time * 0.21), cutoff: 180 + 40 * sinf(time * 0.13), q: 0.5, type: 1, send: 0.3)
        Synth.shared.bed(1, gain: 0.004 + 0.012 * wakeAmt, cutoff: 900 + 700 * wakeAmt, q: 0.5, type: 0, send: 0.5)

        // instances
        let pal = palette()
        batch.reset()
        for p in parts {
            let tw = 0.5 + 0.5 * sinf(time * 1.3 + p.ph)
            if p.g > 0.02 {
                let r = (p.s * 5 + p.g * 14) * p.z
                batch.add(GlowInst(pos: SIMD2(p.x, p.y), radius: r * 1.9, intensity: min(1, p.g * 1.1) * 1.5, color: SIMD4(pal.mid * 1.0 + pal.core * 0.2, 1), param: SIMD4(0, 2.0, 0, 0)))
                batch.add(GlowInst(pos: SIMD2(p.x, p.y), radius: p.s * 1.2 + p.g * 2.2, intensity: min(1, p.g * 1.4) * 2.0, color: SIMD4(pal.core, 1), param: SIMD4(1, 0.7, 0, 0)))
            }
            batch.add(GlowInst(pos: SIMD2(p.x, p.y), radius: p.s * 1.6, intensity: (0.16 + tw * 0.14) * 1.5, color: SIMD4(pal.mid * 0.8 + pal.core * 0.2, 1), param: SIMD4(1, 0.9, 0, 0)))
        }
        for w in wake {
            let age = (time - w.t) / 1.7
            let f = powf(max(0, 1 - age), 2.0) * w.k
            batch.add(GlowInst(pos: SIMD2(w.x, w.y), radius: 36 + 34 * age, intensity: f * 0.34, color: SIMD4(pal.mid, 1), param: SIMD4(0, 2.0, 0, 0)))
        }
        if inside && wakeAmt > 0.03 {
            batch.add(GlowInst(pos: SIMD2(px, py), radius: 110, intensity: wakeAmt * 0.40, color: SIMD4(pal.mid, 1), param: SIMD4(0, 1.6, 0, 0)))
        }

        var tu = [SIMD4<Float>](repeating: .zero, count: 5)
        tu[0] = SIMD4(W, H, time, 0); tu[1] = SIMD4(pal.c0, 1); tu[2] = SIMD4(pal.c1, 1); tu[3] = SIMD4(pal.c2, 1); tu[4] = SIMD4(pal.shaft, 1)
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&tu, length: 80, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(W, H))
        enc.endEncoding()
        bloom.strength = SIMD4(0.55, 0.8, 1.05, 0.30)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.0, down: false, path: { t in CGPoint(x: w * (0.15 + 0.7 * t), y: h * (0.62 - 0.3 * t + 0.06 * sin(t * 9))) }, handler: { [weak self] e in self?.pointer(e) })
    }
}

@MainActor
final class NightTideWorld: World {
    static var id: WorldID { .tide }
    private var view: NightTideView?
    func makeView(settings: WorldSettings) -> NSView { let v = NightTideView(settings: settings); view = v; return v }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    func demo() { view?.demo() }
}
