import AppKit
import Metal
import simd
import QuartzCore

private let smokeSrc = MetalCore.common + GlowShaders.source + """
struct SmokeU { float4 view; float4 src; float4 tone; };   // src: x, y (tip), type, 0

float3 smokeBackground(float2 p, constant SmokeU& U) {
    float2 size = U.view.xy;
    float3 col = mix(float3(.022, .022, .028), float3(.006, .006, .01), p.y / size.y);
    // a beam of light from the upper left, visible in the dust of the air
    float2 a = float2(-40.0, -20.0), dir = normalize(U.src.xy - a);
    float2 q = p - a;
    float along = dot(q, dir), across = abs(q.x * dir.y - q.y * dir.x);
    float beam = exp(-pow(across / (70.0 + along * .10), 2.0)) * smoothstep(0.0, 200.0, along);
    col += float3(.55, .6, .75) * beam * .07 * (.7 + .3 * fbm(p * .01 + U.view.z * .02));
    return col;
}

fragment float4 smokeBgFrag(VOut in [[stage_in]], constant SmokeU& U [[buffer(0)]]) {
    float2 size = U.view.xy;
    float2 p = in.uv * size;
    float3 col = smokeBackground(p, U);
    float2 tip = U.src.xy; int type = int(U.src.z + .5);
    float below = p.y - tip.y;
    if (type == 0) {
        // an incense stick leaning slightly, in a small ceramic holder
        float x0 = tip.x + below * .06;
        float d = abs(p.x - x0);
        if (below > 0.0 && below < size.y * .22) col = mix(col, float3(.20, .12, .07) * (.7 + .5 * smoothstep(2.0, 0.0, d)), smoothstep(1.8, .8, d));
        float2 hq = (p - float2(tip.x + size.y * .22 * .06, tip.y + size.y * .22)) / float2(46.0, 9.0);
        if (dot(hq, hq) < 1.0) col = float3(.10, .09, .09) * (.5 + .7 * smoothstep(1.0, .0, dot(hq, hq))) + float3(.02);
    } else if (type == 1) {
        // a bundle of dried sage, bound with twine
        float2 q = (p - (tip + float2(0, 60))) / float2(15.0 + 6.0 * sin(below * .12), 66.0);
        float body = smoothstep(1.0, .85, length(q * float2(1.0, .7)));
        float3 leaf = mix(float3(.18, .22, .16), float3(.34, .38, .30), fbm(p * float2(.5, .2))) * (.6 + .5 * fbm(p * .7));
        col = mix(col, leaf, body);
        col = mix(col, float3(.22, .14, .08), body * smoothstep(.12, .0, abs(fract(below / 26.0) - .5) - .38) * step(0.0, below));
    } else {
        // a cone of incense on a small dish
        float cone = (p.y - tip.y) / 38.0;
        float hw = cone * 20.0;
        if (cone > 0.0 && cone < 1.0) col = mix(col, float3(.13, .08, .06) * (.5 + .6 * smoothstep(1.0, -.5, (p.x - tip.x) / max(hw, 1.0))), smoothstep(hw, hw - 1.5, abs(p.x - tip.x)));
        float2 dq = (p - (tip + float2(0, 40.0))) / float2(54.0, 9.0);
        if (dot(dq, dq) < 1.0) col = float3(.16, .15, .15) * (.5 + .8 * smoothstep(1.0, .0, dot(dq, dq))) + float3(.03);
    }
    col += (hash21(in.pos.xy) - .5) / 300.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class SmokeView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private struct P { var x: Float, y: Float, vx: Float, vy: Float, age: Float, life: Float, size: Float, seed: Float }
    private var parts: [P] = []
    private var size = CGSize.zero
    private var time: Float = 0
    private var emitAccum: Float = 0
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEvent: TimeInterval = 0
    private var disturbance: Float = 0
    private var whispAccum: Float = 0

    // options
    private var source = "incense", tone = "silver", wind = "none", density = "normal"
    private var volume: Float = 1
    private var builtKey = ""

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("smoke", source: smokeSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "smokeBgFrag", format: .rgba16Float)
        batch = GlowBatch(capacity: 3200, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        source = o.string("source", "incense"); tone = o.string("tone", "silver"); wind = o.string("wind", "none"); density = o.string("density", "normal")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let key = "\(source)-\(density)"
        if key != builtKey { let first = builtKey.isEmpty; builtKey = key; if !first && size.width > 10 { parts.removeAll(); prewarm(); return true } }
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
    }
    func appear() { reloadOptions(); startRendering(); if parts.isEmpty { prewarm() } }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false; pvx = 0; pvy = 0
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy); lastEvent = e.timestamp
        }
    }
    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.3, down: false, path: { t in CGPoint(x: w * (0.82 - 0.64 * t), y: h * (0.55 + 0.04 * sin(t * 8))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private var tip: SIMD2<Float> {
        let H = Float(size.height), W = Float(size.width)
        switch source {
        case "sage": return SIMD2(W * 0.5, H * 0.74)
        case "cone": return SIMD2(W * 0.5, H * 0.80)
        default: return SIMD2(W * 0.5 - H * 0.22 * 0.06 * 0.0, H * 0.70)
        }
    }

    private func prewarm() {
        guard size.width > 10 else { return }
        for _ in 0..<240 { step(1.0 / 30, emit: true) }
    }

    private func step(_ dt: Float, emit: Bool) {
        let t0 = tip
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.5 : 1
        let rate: Float = ["light": 55, "normal": 100, "thick": 170][density] ?? 100
        let spread: Float = source == "sage" ? 9 : (source == "cone" ? 3 : 1.2)
        if emit {
            emitAccum += dt * rate * (source == "sage" ? 1.2 : 1)
            while emitAccum >= 1 && parts.count < 3000 {
                emitAccum -= 1
                parts.append(P(x: t0.x + Float.random(in: -spread...spread), y: t0.y, vx: Float.random(in: -4...4), vy: -Float.random(in: 38...60),
                               age: 0, life: Float.random(in: 6.5...9.5), size: Float.random(in: 5...9), seed: .random(in: 0..<100)))
            }
        }
        let breeze: Float = wind == "breeze" ? 1 : 0
        let sp = hypotf(pvx, pvy)
        for i in parts.indices.reversed() {
            var p = parts[i]
            p.age += dt
            if p.age > p.life { parts.remove(at: i); continue }
            let grow = min(1, p.age / 2.2)
            // curl-like meander that strengthens with height; a laminar column at first, then it breaks into eddies
            let n1 = SandField.vnoise(p.x * 0.011 + time * 0.12 + p.seed, p.y * 0.009 - time * 0.10) - 0.5
            let n2 = SandField.vnoise(p.x * 0.02 - time * 0.2, p.y * 0.014 + p.seed) - 0.5
            let ax = (n1 * 220 * grow + n2 * 120 * grow * grow) * calm + breeze * (14 + 10 * sinf(time * 0.3)) * grow
            let targetVy = -(46 + 26 * grow) * (0.8 + 0.4 * (SandField.vnoise(p.seed, 3) ))
            p.vx += (ax - p.vx * 0.7) * dt
            p.vy += (targetVy - p.vy) * min(1, dt * 0.8)
            if inside {
                let dx = p.x - px, dy = p.y - py, d = hypotf(dx, dy)
                let infl = expf(-(d * d) / (2 * 72 * 72))
                if infl > 0.01 {
                    let k = min(1, dt * 9)
                    p.vx += (pvx * 0.75 * infl + (dx / (d + 12)) * sp * 0.14 * infl - (dy / (d + 12)) * sp * 0.18 * infl) * k
                    p.vy += (pvy * 0.75 * infl + (dy / (d + 12)) * sp * 0.14 * infl + (dx / (d + 12)) * sp * 0.18 * infl) * k
                }
            }
            p.x += p.vx * dt; p.y += p.vy * dt
            p.size = 5 + 52 * powf(min(1, p.age / 5.5), 0.75)
            parts[i] = p
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 16); pvx *= k; pvy *= k }
        step(fdt, emit: true)
        let sp = inside ? hypotf(pvx, pvy) : 0
        disturbance += (min(1, sp / 900) - disturbance) * min(1, fdt * 5)

        // sound: faint moving air, a soft whisp when disturbed
        let s = Synth.shared
        s.bed(0, gain: 0.006 + 0.03 * disturbance, cutoff: 1500 + 1800 * disturbance, q: 0.35, type: 0, send: 0.3)
        s.bed(1, gain: 0.006 + 0.012 * disturbance, cutoff: 260, q: 0.5, type: 1, send: 0.2)
        whispAccum += fdt * disturbance * 5
        if whispAccum > 1 { whispAccum = 0; s.grain(freq: Float.random(in: 900...2600), q: 0.5, gain: 0.03 * (0.5 + disturbance), dur: Float.random(in: 0.18...0.4), send: 0.5, pan: (px / Float(size.width) - 0.5), click: 0); if disturbance > 0.5 { Haptics.shared.play(.generic) } }

        // palette
        let col: SIMD3<Float>
        switch tone { case "amber": col = SIMD3(1.0, 0.72, 0.42); case "violet": col = SIMD3(0.66, 0.58, 1.0); default: col = SIMD3(0.85, 0.88, 0.95) }
        let t0 = tip
        batch.reset()
        // ember at the tip
        let flick = 0.85 + 0.15 * sinf(time * 7)
        batch.add(GlowInst(pos: t0, radius: 22, intensity: 0.5 * flick, color: SIMD4(1.0, 0.35, 0.1, 1), param: SIMD4(0, 2, 0, 0)))
        batch.add(GlowInst(pos: t0, radius: 3.2, intensity: 2.2 * flick, color: SIMD4(1.0, 0.55, 0.2, 1), param: SIMD4(1, 0.6, 0, 0)))
        let beamDir = simd_normalize(t0 - SIMD2<Float>(-40, -20))
        for p in parts {
            let age = p.age / p.life
            let fadeIn = min(1, p.age / 0.7)
            let a = 0.030 * fadeIn * powf(max(0, 1 - age), 1.6)
            // brighter where the beam of light crosses the smoke
            let q = SIMD2<Float>(p.x + 40, p.y + 20)
            let across = abs(q.x * beamDir.y - q.y * beamDir.x), along = q.x * beamDir.x + q.y * beamDir.y
            let beam = expf(-powf(across / (70 + along * 0.10), 2)) * min(1, max(0, along / 200))
            batch.add(GlowInst(pos: SIMD2(p.x, p.y), radius: p.size, intensity: a * (0.55 + 1.5 * beam), color: SIMD4(col, 1), param: SIMD4(0, 1.5, 0, 0)))
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 3)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, 0)
        u[1] = SIMD4(t0.x, t0.y, Float(["incense": 0, "sage": 1, "cone": 2][source] ?? 0), 0)
        u[2] = SIMD4(col, 1)
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: 48, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.endEncoding()
        bloom.strength = SIMD4(0.25, 0.4, 1.0, 0.5)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
