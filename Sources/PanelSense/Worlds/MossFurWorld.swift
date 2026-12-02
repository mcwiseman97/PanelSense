import AppKit
import Metal
import simd
import QuartzCore

private let mossSrc = MetalCore.common + """
struct FurU { float4 view; float4 a; float4 base; float4 tip; float4 b; };   // a: surface (0 moss,1 fur,2 velvet), strand freq, sheen, time ; b: grid w,h

fragment float4 furFrag(VOut in [[stage_in]], constant FurU& U [[buffer(0)]], texture2d<float> field [[texture(0)]]) {
    constexpr sampler lin(address::clamp_to_edge, filter::linear);
    float2 size = U.view.xy; float t = U.a.w;
    float2 uv = in.uv, p = uv * size;
    int surf = int(U.a.x + .5);
    float4 f = field.sample(lin, uv);
    float press = f.z;
    float fr = U.a.y;
    // Strands are computed in local coordinates around the four nearest cell centres and blended, so the pattern stays
    // coherent however the strand direction changes across the surface (and however far you are from the origin).
    float cs = surf == 0 ? 30.0 : 40.0;
    float2 g = p / cs - .5; float2 gi = floor(g), gf = fract(g);
    float strands = 0.0; float2 Tacc = float2(0); float wsum = 0.0;
    for (int j = -1; j <= 2; j++) for (int i = -1; i <= 2; i++) {
        float2 cell = gi + float2(i, j);
        float2 c = (cell + .5 + (hash22(cell + 3.0) - .5) * .8) * cs;
        float dd = distance(p, c) / (cs * .62);
        float wgt = exp(-dd * dd);
        wsum += wgt;
        float4 fc = field.sample(lin, c / size);
        float2 D = fc.xy; float mag = length(D);
        float ang = (surf == 0 ? vnoise(c * .012 + 3.0) * 6.2831 * 2.0 : 1.5708 + (vnoise(c * .007 + 3.0) - .5) * 1.8) + (hash21(cell) - .5) * .6;
        float2 T = normalize(mix(float2(cos(ang), sin(ang)), D / max(mag, 1e-4), smoothstep(.04, .55, mag)));
        float2 N = float2(-T.y, T.x);
        float2 q = p - c;
        float u1 = dot(q, T), w1 = dot(q, N);
        float sd = hash21(cell + 17.0) * 40.0;
        float s1 = vnoise(float2(w1 * .85 + sd, u1 * fr + sd));
        float s2 = vnoise(float2(w1 * 1.9 + 7.0 + sd, u1 * fr * 1.9 + 2.0));
        float s3 = vnoise(float2(w1 * 3.8 + 1.0 + sd, u1 * fr * 3.7 + 5.0));
        strands += wgt * (s1 * .45 + s2 * .35 + s3 * .20);
        Tacc += wgt * T;
    }
    strands /= max(wsum, 1e-3);
    float2 T = normalize(Tacc + 1e-4);
    float s2 = strands, s3 = strands;
    // clumps and hollows only modulate brightness gently: no contour bands
    float clump = fbm(p * .03 + 11.0);
    float depth = clamp(.5 + .9 * (clump - .5) - .5 * press, 0.0, 1.0);
    float3 under = U.base.rgb * .20;
    float3 body = mix(U.base.rgb * .55, U.base.rgb * 1.15, strands);
    float tipMix = smoothstep(.45, .85, s2 * .5 + s3 * .6) * (surf == 2 ? .25 : .85);
    float3 col = mix(under, mix(body, U.tip.rgb, tipMix), .30 + .70 * strands) * (.72 + .5 * depth);
    // light from the top left: strands shine where they are across the light, like real hair
    float3 L = normalize(float3(-.46, -.56, .69));
    float TL = dot(float3(T, 0.0), L);
    float kk = sqrt(max(1.0 - TL * TL, 0.0));
    float spec = pow(kk, 14.0 + (surf == 2 ? -6.0 : 10.0)) * U.a.z * (.4 + .9 * strands);
    col *= .60 + .55 * kk;
    col += U.tip.rgb * spec * .55;
    if (surf == 2) col += U.tip.rgb * pow(1.0 - kk, 2.0) * .12 * depth;
    // a pressed hollow is darker and flatter
    col *= 1.0 - .38 * press;
    if (surf == 0) {                // moss: tiny starry sporophytes and a damp sheen
        float cell = hash21(floor(p / 9.0));
        col += float3(.5, .6, .2) * step(.985, cell) * smoothstep(.22, .0, length(fract(p / 9.0) - .5)) * .5;
    }
    // mounds: large soft hills lit from the top left, with dark crevices between them (macro depth)
    float h0 = fbm(p * .012 + 40.0), hx = fbm((p + float2(6, 0)) * .012 + 40.0), hy = fbm((p + float2(0, 6)) * .012 + 40.0);
    float2 hg = float2(hx - h0, hy - h0) * 14.0;
    float hill = clamp(.62 + dot(-hg, normalize(float2(-.6, -.8))) * 1.8, .25, 1.4);
    col *= mix(.55, 1.25, smoothstep(.2, 1.3, hill));
    col *= .68 + .5 * smoothstep(.25, .75, h0);
    col = mix(col, col * float3(1.12, 1.05, .78), smoothstep(.55, .85, fbm(p * .02 + 70.0)) * (surf == 0 ? .55 : .2));      // sun-warmed patches
    // dew: tiny spherical lenses on the strands, each with a bright catch-light and a shadow
    {
        float cs2 = surf == 0 ? 17.0 : 26.0;
        float2 cell = floor(p / cs2), fc = fract(p / cs2) - .5;
        float2 off = (hash22(cell + 91.0) - .5) * .5;
        float2 dq = (fc - off) * cs2;
        float rr = 1.9 + 3.4 * hash21(cell + 13.0);
        float on = step(surf == 0 ? .62 : .84, hash21(cell + 5.0)) * (1.0 - press);
        float dr = length(dq) / rr;
        if (on > 0.0 && dr < 1.25) {
            float3 n = float3(dq / rr, sqrt(max(1.0 - dr * dr, 0.0)));
            float3 lens = col * 1.5 + U.tip.rgb * .12;
            float hl = pow(max(dot(n, normalize(float3(-.5, -.6, .65) + float3(0, 0, 1))), 0.0), 40.0);
            float rim = pow(1.0 - n.z, 2.0);
            float3 dc = lens * (.55 + .5 * smoothstep(-.8, .6, -n.x - n.y)) + float3(1.0) * hl * 1.6 + float3(.8, .95, 1.0) * rim * .25;
            col *= 1.0 - .45 * smoothstep(1.25, .8, length((dq - float2(1.5, 2.2)) / rr)) * step(1.0, dr);
            col = mix(col, dc, smoothstep(1.0, .88, dr) * on);
        }
    }
    float2 vc = uv - .5;
    col *= .55 + .45 * smoothstep(1.15, .25, length(vc * float2(1.5, 1.0)));      // soft depth-of-field falloff to the edges
    col += (hash21(in.pos.xy + t) - .5) / 255.0;
    return float4(col / (1.0 + col * .10), 1.0);
}
"""

@MainActor
final class MossFurView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let options: WorldSettings
    private var gw = 0, gh = 0
    private var field: [SIMD4<Float>] = []
    private var tex: MTLTexture?
    private var size = CGSize.zero
    private var time: Float = 0

    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false, down = false
    private var lastEvent: TimeInterval = 0
    private var combAccum: Float = 0
    private var energy: Float = 0
    private var pressAmt: Float = 0

    private var surface = "moss", tone = "warm", length = "medium", springBack = "slow"
    private var volume: Float = 1

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("fur", source: mossSrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "furFrag")
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        surface = o.string("surface", "moss"); tone = o.string("tone", "warm"); length = o.string("length", "medium"); springBack = o.string("spring", "slow")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        gw = max(20, Int(s.width / 4)); gh = max(20, Int(s.height / 4))
        field = [SIMD4<Float>](repeating: .zero, count: gw * gh)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: gw, height: gh, mipmapped: false)
        d.usage = .shaderRead
        tex = core.device.makeTexture(descriptor: d)
    }
    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false; down = false }

    func pointer(_ e: PointerEvent) {
        lastEvent = e.timestamp
        switch e.phase {
        case .exited: inside = false; down = false; pvx = 0; pvy = 0
        case .down:
            inside = true; down = true; px = Float(e.location.x); py = Float(e.location.y)
            Synth.shared.grain(freq: 130, q: 1.2, gain: 0.05, dur: 0.12, send: 0.2, pan: 0, click: 0)
            Haptics.shared.play(.levelChange)
        case .up: down = false
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
        }
    }
    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.2, down: false, path: { t in CGPoint(x: w * (0.15 + 0.7 * t), y: h * (0.45 + 0.1 * sin(t * 6))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let tex, gw > 0, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 16); pvx *= k; pvy *= k }
        let speed = hypotf(pvx, pvy)
        // grid space
        let rate: Float = ["slow": 0.35, "medium": 0.9, "quick": 2.6][springBack] ?? 0.35
        let radius: Float = down ? 40 : 28
        let cx = px / 4, cy = py / 4, r = radius / 4
        // stroke: strands near the cursor are laid along its motion; pressing flattens them
        if inside {
            let x0 = max(0, Int(cx - r - 1)), x1 = min(gw - 1, Int(cx + r + 1)), y0 = max(0, Int(cy - r - 1)), y1 = min(gh - 1, Int(cy + r + 1))
            if x0 <= x1 && y0 <= y1 {
                let dir = speed > 30 ? SIMD2<Float>(pvx, pvy) / speed : SIMD2<Float>(0, 0)
                for j in y0...y1 { for i in x0...x1 {
                    let d = hypotf(Float(i) - cx, Float(j) - cy) / r
                    if d >= 1 { continue }
                    let fall = (1 - d * d) * (1 - d * d)
                    var c = field[j * gw + i]
                    if speed > 30 {
                        let k = min(1, fall * min(1, speed / 500) * fdt * 24)
                        c.x += (dir.x * 1.0 - c.x) * k; c.y += (dir.y * 1.0 - c.y) * k
                    }
                    if down { c.z = min(1, c.z + fall * fdt * 5) }
                    field[j * gw + i] = c
                } }
            }
        }
        // strands spring back, and a pressed hollow recovers
        let kk = min(1, fdt * rate)
        for k in 0..<field.count {
            var c = field[k]
            c.x -= c.x * kk; c.y -= c.y * kk
            c.z -= c.z * min(1, fdt * rate * 1.4)
            field[k] = c
        }
        field.withUnsafeBytes { tex.replace(region: MTLRegionMake2D(0, 0, gw, gh), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: gw * 16) }

        // sound: soft brushing, a pad-like press
        energy += (min(1, speed / 700) - energy) * 0.2
        pressAmt += ((down ? 1 : 0) - pressAmt) * 0.15
        let s = Synth.shared
        s.bed(0, gain: energy * (surface == "velvet" ? 0.05 : 0.09), cutoff: surface == "moss" ? 2600 + 2200 * energy : 3600 + 2600 * energy, q: 0.55, type: 0, send: 0.1)
        s.bed(1, gain: pressAmt * 0.03 + energy * 0.02, cutoff: 420, q: 0.5, type: 1, send: 0.08)
        combAccum += speed * fdt
        if combAccum > 34 { combAccum = 0; Haptics.shared.play(.alignment) }

        let base: SIMD3<Float>, tip: SIMD3<Float>
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }
        switch (surface, tone) {
        case ("moss", "cool"): base = lin(0.14, 0.40, 0.26); tip = lin(0.55, 0.85, 0.55)
        case ("moss", "deep"): base = lin(0.26, 0.30, 0.10); tip = lin(0.78, 0.66, 0.28)
        case ("moss", _): base = lin(0.34, 0.58, 0.14); tip = lin(0.82, 0.94, 0.42)
        case ("fur", "cool"): base = lin(0.62, 0.64, 0.68); tip = lin(0.96, 0.97, 1.0)
        case ("fur", "deep"): base = lin(0.15, 0.13, 0.13); tip = lin(0.55, 0.50, 0.48)
        case ("fur", _): base = lin(0.62, 0.42, 0.20); tip = lin(0.98, 0.84, 0.52)
        case (_, "cool"): base = lin(0.08, 0.14, 0.34); tip = lin(0.35, 0.50, 0.95)
        case (_, "deep"): base = lin(0.05, 0.30, 0.20); tip = lin(0.28, 0.85, 0.6)
        default: base = lin(0.48, 0.07, 0.12); tip = lin(0.98, 0.34, 0.40)
        }
        let fr: Float = surface == "fur" ? (["short": 0.10, "medium": 0.05, "long": 0.028][length] ?? 0.05) : (surface == "velvet" ? 0.16 : (["short": 0.12, "medium": 0.07, "long": 0.04][length] ?? 0.07))
        var u = [SIMD4<Float>](repeating: .zero, count: 5)
        u[0] = SIMD4(Float(size.width), Float(size.height), 0, 0)
        u[1] = SIMD4(Float(["moss": 0, "fur": 1, "velvet": 2][surface] ?? 0), fr, surface == "moss" ? 0.5 : 1.0, time)
        u[2] = SIMD4(base, 1); u[3] = SIMD4(tip, 1); u[4] = SIMD4(Float(gw), Float(gh), 0, 0)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: 80, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }
}
