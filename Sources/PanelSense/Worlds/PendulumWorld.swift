import AppKit
import Metal
import simd
import QuartzCore

private let pendulumSrc = MetalCore.common + GlowShaders.source + """
struct PendU { float4 view; float4 bar; float4 bobs[24]; float4 cols[24]; };
fragment float4 pendBgFrag(VOut in [[stage_in]], constant PendU& U [[buffer(0)]]) {
    float2 p = in.uv * U.view.xy;
    float3 col = mix(float3(.012, .012, .02), float3(.03, .03, .05), smoothstep(0.0, 1.0, in.uv.y));
    col += float3(.05, .06, .09) * smoothstep(.5, 0.0, length((in.uv - float2(.5, .0)) * float2(1.2, .9)));
    // the support bar: brushed metal with a lit top edge
    float by = U.bar.x, bh = U.bar.y;
    float d = p.y - by;
    if (abs(d) < bh) {
        float k = d / bh;
        float3 m = float3(.30, .31, .34) * (.55 + .45 * smoothstep(1.0, -1.0, k)) * (.85 + .3 * fbm(float2(p.x * .5, p.y * 6.0)));
        m += float3(1) * smoothstep(.2, .0, abs(k + .85)) * .35;
        col = mix(col, m, smoothstep(1.0, .85, abs(k)));
    }
    int nb = int(U.bar.z + .5);
    // continuous strings: thin anti-aliased lines from the bar to each bob, with a slight glint
    for (int i = 0; i < 24; i++) {
        if (i >= nb) break;
        float2 a = float2(U.cols[i].a, U.bar.x + 6.0), b = U.bobs[i].xy;
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
        float dl = length(pa - ba * h);
        float line = smoothstep(.9, .15, dl);
        float glint = .55 + .9 * smoothstep(.75, 1.0, sin(h * 40.0 + float(i)) * .5 + .5) * .5;
        col = mix(col, mix(float3(.55, .56, .62), U.cols[i].rgb, .35) * glint * (1.0 + 1.2 * U.view.w), line * .8 * smoothstep(0.0, .02, h));
    }
    // soft shadows on the wall behind (light from the upper left), then the polished spheres themselves
    for (int i = 0; i < 24; i++) {
        if (i >= nb) break;
        float4 b = U.bobs[i];
        float2 ds = p - (b.xy + float2(13.0, 20.0));
        col *= 1.0 - .55 * smoothstep(b.z * 1.9, b.z * .45, length(ds)) * smoothstep(0.0, 40.0, b.y - U.bar.x);
    }
    for (int i = 0; i < 24; i++) {
        if (i >= nb) break;
        float4 b = U.bobs[i];
        float2 d = (p - b.xy) / b.z;
        float r2 = dot(d, d);
        if (r2 < 1.0) {
            float3 n = float3(d, sqrt(1.0 - r2));
            float3 hue = U.cols[i].rgb;
            float3 R = reflect(float3(0, 0, -1), n);
            // a little studio in the sphere: bright top softbox, dark room, a warm floor bounce
            float up = clamp(-R.y, -1.0, 1.0);
            float3 env = mix(float3(.02, .02, .03), float3(.9, .92, 1.0), smoothstep(.15, .85, up));
            env += float3(.9, .95, 1.0) * smoothstep(.07, .0, abs(R.x + .35 * R.y + .45) - .03) * smoothstep(-.2, .5, up) * .8;
            env += hue * .45 * smoothstep(.1, -.9, up);
            float3 L = normalize(float3(-.5, -.6, .65));
            float diff = max(dot(n, L), 0.0);
            float fres = pow(1.0 - n.z, 3.0);
            float3 c = hue * (.10 + .75 * diff) + env * (.35 + .65 * fres) * mix(float3(1.0), hue * .6 + .4, .5);
            c += float3(1.0) * pow(max(dot(reflect(-L, n), float3(0, 0, 1)), 0.0), 60.0) * 1.1;
            col = mix(col, c, smoothstep(1.0, .965, r2));
        }
    }
    col += (hash21(in.pos.xy) - .5) / 300.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class PendulumView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private struct Pend { var x: Float, v: Float, omega: Float, len: Float, hue: SIMD3<Float>, trail: [SIMD2<Float>] = [], lastSign: Bool }
    private var pends: [Pend] = []
    private var size = CGSize.zero
    private var time: Float = 0
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEvent: TimeInterval = 0
    private var trailTimer: Float = 0
    private var resetT: Float = 0
    private var noteLimiter: Float = 0
    private var align: Float = 0
    private var strumTick: Float = 0

    // options
    private var count = 15, palette = "aurora", trails = true, period = "classic", notes = true
    private var volume: Float = 1
    private var builtKey = ""
    private let barY: Float = 54

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("pendulum", source: pendulumSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "pendBgFrag", format: .rgba16Float)
        batch = GlowBatch(capacity: 2600, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        let c = Int(o.double("count", 15)); count = [9, 15, 21].contains(c) ? c : 15
        palette = o.string("palette", "aurora"); trails = o.string("trails", "on") == "on"
        period = o.string("period", "classic"); notes = o.string("notes", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let key = "\(count)-\(palette)-\(period)"
        if key != builtKey { builtKey = key; build(); return true }
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        build()
    }

    private var spacing: Float { (Float(size.width) - 40) / Float(max(1, count - 1)) }
    private func pivotX(_ i: Int) -> Float { 20 + Float(i) * spacing }
    private var amp: Float { min(spacing * 1.25, 46) }

    private func hsv(_ h: Float, _ s: Float, _ v: Float) -> SIMD3<Float> {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = v * s, x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Float, Float, Float)
        switch Int(hh) { case 0: (r, g, b) = (c, x, 0); case 1: (r, g, b) = (x, c, 0); case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c); case 4: (r, g, b) = (x, 0, c); default: (r, g, b) = (c, 0, x) }
        return SIMD3(r + m, g + m, b + m)
    }

    private func build() {
        guard size.width > 10 else { return }
        let T: Float = ["fast": 30, "classic": 60, "slow": 120][period] ?? 60
        let H = Float(size.height)
        let Lmax = H * 0.66
        let N0: Float = 33.8 * (Float(count) / 15)       // keeps the length ratio at ~1.5 whatever the count
        pends = (0..<count).map { i in
            let f = (N0 + Float(i)) / T                     // cycles per second: they realign every T seconds
            let len = Lmax * powf(N0 / (N0 + Float(count - 1)), 2) * powf((N0 + Float(count - 1)) / (N0 + Float(i)), 2)
            let t = Float(i) / Float(max(1, count - 1))
            let col: SIMD3<Float>
            switch palette {
            case "ember": col = hsv(6 + t * 46, 0.85, 1)
            case "moon": col = hsv(210 + t * 30, 0.28, 1)
            default: col = hsv(300 - t * 190, 0.8, 1)
            }
            return Pend(x: amp, v: 0, omega: 2 * .pi * f, len: len, hue: col, lastSign: true)
        }
        time = 0
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false }

    func pointer(_ e: PointerEvent) {
        lastEvent = e.timestamp
        switch e.phase {
        case .exited: inside = false; pvx = 0; pvy = 0
        case .down:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            if py < barY + 18 { resetT = 1 }          // pressing the bar releases them all together again
            // striking a bob sets it swinging, away from where it was hit
            for i in pends.indices {
                let bx = pivotX(i) + pends[i].x, by = barY + 6 + pends[i].len
                if hypotf(px - bx, py - by) < 26 { Haptics.shared.play(.levelChange); pends[i].v += (bx >= px ? 1 : -1) * amp * pends[i].omega * 1.4 }
            }
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
        }
    }
    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.2, down: false, path: { t in CGPoint(x: w * (0.1 + 0.8 * t), y: h * 0.55) }, handler: { [weak self] e in self?.pointer(e) })
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, !pends.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        noteLimiter -= fdt
        strumTick -= fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 14); pvx *= k; pvy *= k }
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.6 : 1
        let A = amp
        resetT = max(0, resetT - fdt * 1.8)
        let s = Synth.shared
        let scale: [Float] = [0, 2, 4, 7, 9]
        for i in pends.indices {
            var p = pends[i]
            let bobY = barY + 6 + p.len
            // simple harmonic motion with a whisper of damping; a nudge adds velocity
            let steps = 3
            for _ in 0..<steps {
                let h = fdt / Float(steps)
                p.v += (-p.omega * p.omega * p.x - 0.004 * p.v) * h
                p.x += p.v * h
            }
            if inside {
                let dx = (pivotX(i) + p.x) - px, dy = bobY - py
                let d = hypotf(dx, dy)
                let reach: Float = 46
                if d < reach {
                    let infl = 1 - d / reach
                    if abs(pvx) > 150 && infl > 0.3 && strumTick <= 0 { strumTick = 0.05; Haptics.shared.play(.alignment) }
                    p.v += pvx * 0.9 * infl * fdt * 20 * calm
                    p.v = max(-A * p.omega * 2.4, min(A * p.omega * 2.4, p.v))
                }
            }
            if resetT > 0 {          // the gentle release: ease everything back to the aligned start
                let k = min(1, fdt * 5 * resetT)
                p.x += (A - p.x) * k; p.v += (0 - p.v) * k
            }
            // zero crossings ring a note: a pentatonic marimba that the drifting phases turn into music
            let sign = p.x >= 0
            if sign != p.lastSign {
                p.lastSign = sign
                if notes, noteLimiter <= 0, abs(p.v) > A * p.omega * 0.35 {
                    noteLimiter = 0.012
                    let deg = i % 5, oct = i / 5
                    let f = 261.63 * powf(2, (scale[deg] + Float(oct) * 12) / 12)
                    s.partials(freq: f, gain: 0.02 * (1 + 0.9 * align), decay: 0.9 + 0.5 * align, send: 0.5, pan: (pivotX(i) / Float(size.width) - 0.5) * 1.2, set: 1)
                    Haptics.shared.play(.alignment)
                }
            }
            pends[i] = p
        }
        var mean: Float = 0
        for p in pends { mean += p.x / A }
        let alignRaw = abs(mean / Float(pends.count))
        align += (alignRaw - align) * min(1, fdt * 6)
        trailTimer += fdt
        if trailTimer > 1.0 / 30 {
            trailTimer = 0
            for i in pends.indices { var t = pends[i].trail; t.append(SIMD2(pivotX(i) + pends[i].x, barY + 6 + pends[i].len)); if t.count > 26 { t.removeFirst() }; pends[i].trail = t }
        }
        s.bed(0, gain: 0.004, cutoff: 220, q: 0.5, type: 1, send: 0.3)

        batch.reset()
        for i in pends.indices {
            let p = pends[i]
            let px0 = pivotX(i), by = barY + 6
            let bx = px0 + p.x, bY = by + p.len
            // the string: a thin line of tiny glow points
            batch.add(GlowInst(pos: SIMD2(px0, by), radius: 3.2, intensity: 0.9, color: SIMD4(0.9, 0.75, 0.45, 1), param: SIMD4(1, 0.7, 0, 0)))
            if trails {
                for (k, tp) in p.trail.enumerated() {
                    let f = Float(k) / Float(p.trail.count)
                    batch.add(GlowInst(pos: tp, radius: 7 * f + 2, intensity: 0.10 * f * f, color: SIMD4(p.hue, 1), param: SIMD4(0, 1.6, 0, 0)))
                }
            }
            let speed = abs(p.v) / max(1, A * p.omega)
            batch.add(GlowInst(pos: SIMD2(bx, bY), radius: 26, intensity: 0.22 + 0.5 * speed + 0.9 * align, color: SIMD4(p.hue, 1), param: SIMD4(0, 2.0, 0, 0)))
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 50)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, align)
        let bobR = min(spacing * 0.42, 15)
        u[1] = SIMD4(barY, 8, Float(min(24, pends.count)), 0)
        for (i, p) in pends.prefix(24).enumerated() {
            u[2 + i] = SIMD4(pivotX(i) + p.x, barY + 6 + p.len, bobR, 0)
            u[26 + i] = SIMD4(p.hue, pivotX(i))
        }
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.endEncoding()
        bloom.strength = SIMD4(0.5 + 0.25 * align, 0.7, 1.0 + 0.4 * align, 0.4)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
