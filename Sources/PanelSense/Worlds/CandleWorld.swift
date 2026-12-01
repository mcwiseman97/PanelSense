import AppKit
import Metal
import simd
import QuartzCore

private let candleSrc = MetalCore.common + """
struct CandleU { float4 view; float4 candle; float4 style; float4 tone; float4 nodes[14]; };

float flameField(float2 p, constant CandleU& U, thread float& tOut, thread float& rOut) {
    float best = 1e9; tOut = 0; rOut = 1;
    for (int i = 0; i < 13; i++) {
        float2 a = U.nodes[i].xy, b = U.nodes[i + 1].xy;
        float ra = U.nodes[i].z, rb = U.nodes[i + 1].z;
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
        float r = mix(ra, rb, h);
        float d = length(pa - ba * h) - r;
        if (d < best) { best = d; tOut = (float(i) + h) / 13.0; rOut = max(r, 1.0); }
    }
    return best;
}

float3 flameColor(float t, float u, float3 outer, float3 mid, float3 core) {
    float3 c = mix(outer, mid, smoothstep(0.0, 0.45, u));
    c = mix(c, core, smoothstep(0.45, 1.0, u));
    // the blue base of the flame, just above the wick
    float blue = smoothstep(0.30, 0.0, t) * (1.0 - smoothstep(0.0, 0.55, u));
    return mix(c, float3(0.25, 0.45, 1.0), blue * 0.85);
}

float3 candleBackground(float2 p, constant CandleU& U, float flick, float2 fc) {
    float2 size = U.view.xy; float t = U.view.z;
    float baseY = U.candle.y;
    int room = int(U.style.y + .5);
    float3 warm = U.tone.rgb;
    float d = distance(p, fc);
    float L = flick * (exp(-d / 120.0) * .85 + exp(-d / 330.0) * .16);
    float3 col;
    if (p.y > baseY) {
        // a glossy dark table: warm pool of light, grain, and the flame's reflection below
        float grain = fbm(float2(p.x * .03, p.y * .5)) * .6 + fbm(p * .02) * .4;
        float3 wood = mix(float3(.022, .014, .010), float3(.07, .042, .026), grain);
        float depth = (p.y - baseY) / (size.y - baseY);
        col = wood * (.30 + 1.5 * L) + warm * L * .06;
        float2 rp = float2(p.x, 2.0 * baseY - p.y + 4.0);
        float rd = distance(rp, fc + float2(0, 14));
        col += warm * exp(-rd / 80.0) * .16 * flick * (1.0 - depth * .6);
        col *= 1.0 - .5 * depth;
    } else {
        float3 wall = mix(float3(.030, .026, .030), float3(.012, .010, .014), p.y / size.y);
        col = wall + warm * L * .12 * float3(1.0, .82, .6);
        if (room == 1) {            // dusk: a cold window glow above and to the left
            float2 q = (p - float2(size.x * .30, size.y * .14)) / float2(size.x * .42, size.y * .13);
            float win = smoothstep(1.0, .75, max(abs(q.x), abs(q.y)));
            float bars = smoothstep(.04, .0, abs(q.x)) + smoothstep(.06, .0, abs(q.y));
            col += float3(.05, .09, .18) * win * (1.0 - bars * .9);
            col += float3(.03, .05, .1) * exp(-length(q) * .9) * .6;
        } else if (room == 2) {     // distant warm lights, out of focus
            for (int i = 0; i < 14; i++) {
                float fi = float(i);
                float2 c = float2(size.x * hash11(fi * 3.7), size.y * (.05 + .35 * hash11(fi * 9.1)));
                float r = 12.0 + 26.0 * hash11(fi * 5.3);
                float a = smoothstep(r, r * .55, distance(p, c)) * (.025 + .03 * hash11(fi * 2.2)) * (.8 + .2 * sin(t * .5 + fi));
                col += float3(1.0, .62, .26) * a;
            }
        }
    }
    return col;
}

fragment float4 candleFrag(VOut in [[stage_in]], constant CandleU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z, flick = U.view.w;
    float2 p = in.uv * size;
    float cx = U.candle.x, baseY = U.candle.y, bw = U.candle.z, bh = U.candle.w;
    float topY = baseY - bh;
    float2 fc = U.nodes[5].xy;
    float3 warm = U.tone.rgb;
    float3 col = candleBackground(p, U, flick, fc);

    // ---- the candle ----
    float hw = bw * .5;
    bool votive = U.style.x > .5;
    if (p.y > topY - 2.0 && p.y < baseY + 3.0 && abs(p.x - cx) < hw + (votive ? 5.0 : 0.0)) {
        float nx = clamp((p.x - cx) / hw, -1.0, 1.0);
        float nz = sqrt(max(1.0 - nx * nx, 0.0));
        float h = clamp((p.y - topY) / bh, 0.0, 1.0);
        float3 wax = votive ? float3(.95, .62, .26) : float3(.97, .90, .74);
        // wax is translucent: the flame lights it from within near the top
        float glow = exp(-h * bh / (votive ? 38.0 : 55.0)) * (.6 + .4 * flick);
        float lit = .05 + .20 * pow(max(nz, 0.0), 1.2) * (.4 + 1.1 * glow) + .03 * (1.0 - nx);
        float3 c = wax * lit + warm * glow * (.35 + .3 * nz) * (votive ? .9 : .55);
        // drips and fine surface variation
        float drip = smoothstep(.55, .9, fbm(float2(nx * 5.0 + 3.0, h * 6.0))) * smoothstep(.45, 0.0, h) * .12;
        c *= 1.0 - drip + .06 * (fbm(p * .35) - .5);
        // soft edge shading and a faint glossy streak on the unlit side
        c *= .55 + .45 * smoothstep(1.0, .55, abs(nx));
        c += float3(1, .95, .85) * pow(max(1.0 - abs(nx + .45), 0.0), 8.0) * .05;
        if (votive) {
            // glass jar: bright edges and two long reflections
            float edge = smoothstep(.82, 1.0, abs(nx));
            c += float3(.9, .8, .6) * edge * .22 * (.5 + glow);
            c += float3(1) * (smoothstep(.06, .0, abs(nx + .62)) + .6 * smoothstep(.05, .0, abs(nx - .7))) * .10;
        }
        col = c;
    }
    // melted pool and rim at the top
    float2 pq = (p - float2(cx, topY)) / float2(hw * .94, 6.5);
    if (dot(pq, pq) < 1.0) {
        float rimLight = 1.0 - sqrt(dot(pq, pq));
        col = mix(col, warm * (1.5 + .5 * flick) * float3(1.0, .9, .65), .9 * (.55 + .45 * rimLight));
    }
    // wick: a dark filament that bends toward the flame, with an ember tip
    {
        float2 a = float2(cx, topY), b = U.nodes[0].xy + float2(0, 3);
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
        float dw = length(pa - ba * h);
        col = mix(col, float3(.02, .012, .01), smoothstep(1.6, .6, dw));
        col += float3(1.0, .35, .08) * smoothstep(2.4, .0, distance(p, b)) * 1.2;
    }
    // a brass dish under the candle
    {
        float2 dq = (p - float2(cx, baseY + 4.0)) / float2(hw + (votive ? 14.0 : 22.0), 6.0);
        float dd = dot(dq, dq);
        if (dd < 1.0) {
            float tone = .5 + .5 * smoothstep(.2, 1.0, 1.0 - dd);
            col = float3(.34, .22, .09) * (.4 + 1.2 * exp(-distance(p, fc) / 240.0) * flick) * tone + warm * .05;
        }
    }

    // ---- the flame ----
    float tt, rr;
    float sd = flameField(p, U, tt, rr);
    float u = clamp(-sd / rr, 0.0, 1.0);
    float inside = 1.0 - smoothstep(-1.5, 2.5, sd);
    float3 outerC = U.tone.rgb * float3(1.0, .5, .12), midC = U.tone.rgb * float3(1.2, .9, .35), coreC = float3(1.4, 1.2, .8);
    float3 fcol = flameColor(tt, u, outerC, midC, coreC);
    float inten = (.9 + 1.5 * smoothstep(.2, 1.0, u)) * (.9 + .25 * flick);
    // darker, cooler tip and a hollow near the wick
    inten *= mix(1.0, .55, smoothstep(.7, 1.0, tt));
    col = col * (1.0 - inside * .85) + fcol * inten * inside;
    // soft halo around the flame
    float halo = exp(-max(sd, 0.0) / 26.0) * .35 + exp(-max(sd, 0.0) / 90.0) * .12;
    col += warm * halo * flick * (1.0 - inside);
    col += (hash21(in.pos.xy + t) - .5) / 300.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class CandleView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let bloom = BloomChain()
    private let options: WorldSettings

    private static let K = 14
    private var dx = [Float](repeating: 0, count: 14)
    private var vx = [Float](repeating: 0, count: 14)
    private var time: Float = 0
    private var size = CGSize.zero

    // pointer
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEvent: TimeInterval = 0
    private var puff: Float = 0
    private var agitation: Float = 0
    private var crackleAccum: Float = 0

    // options
    private var candle = "taper", flameTone = "amber", room = "dark", draft = "gentle"
    private var volume: Float = 1

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("candle", source: candleSrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "candleFrag", format: .rgba16Float)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        candle = o.string("candle", "taper"); flameTone = o.string("flame", "amber")
        room = o.string("room", "dark"); draft = o.string("draft", "gentle")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
    }
    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false; pvx = 0; pvy = 0
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy); lastEvent = e.timestamp
            if e.phase == .down { puff = 1; Synth.shared.grain(freq: 450, q: 0.5, gain: 0.07, dur: 0.22, send: 0.3, pan: 0, click: 0) }
        }
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.1, down: false, path: { t in CGPoint(x: w * (0.15 + 0.7 * t), y: h * (0.62 + 0.03 * sin(t * 8))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private var geometry: (cx: Float, baseY: Float, bw: Float, bh: Float, flameH: Float, rMax: Float, votive: Bool) {
        let cx = Float(size.width) / 2, H = Float(size.height)
        switch candle {
        case "pillar": return (cx, H * 0.80, 62, 200, 100, 17, false)
        case "votive": return (cx, H * 0.80, 96, 74, 86, 20, true)
        default: return (cx, H * 0.80, 26, 330, 94, 15, false)
        }
    }

    private func tone() -> SIMD3<Float> {
        switch flameTone {
        case "gold": return SIMD3(1.0, 0.78, 0.30)
        case "rose": return SIMD3(1.0, 0.55, 0.50)
        default: return SIMD3(1.0, 0.62, 0.24)
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 14); pvx *= k; pvy *= k }
        let g = geometry
        let topY = g.baseY - g.bh
        let base = SIMD2<Float>(g.cx, topY - 6)
        let amb: Float = ["still": 0.15, "gentle": 0.55, "drafty": 1.25][draft] ?? 0.55
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.4 : 1
        puff = max(0, puff - fdt * 3)

        // flame chain: each node is a damped spring pushed by flicker noise and by the cursor's air
        var wind: Float = 0
        for i in 1..<Self.K {
            let t = Float(i) / Float(Self.K - 1)
            let stiff = 110 * powf(1 - t, 1.5) + 7
            let damp = 2 * sqrtf(stiff) * 0.55
            var f = amb * calm * (sinf(time * (6.5 + 8 * t) + Float(i) * 1.7) * 0.5 + (SandField.vnoise(time * 3.0, Float(i) * 0.7) - 0.5) * 1.6) * 90 * powf(t, 1.1)
            let ny = base.y - t * g.flameH
            let ddx = g.cx + dx[i] - px, ddy = ny - py
            let infl = inside ? expf(-(ddx * ddx + ddy * ddy) / (2 * 75 * 75)) : 0
            let sp = hypotf(pvx, pvy)
            f += (pvx * 0.9 + (ddx / (abs(ddx) + 20)) * sp * 0.4) * infl * (0.5 + t) * 3.2
            if puff > 0, inside { f += (ddx / (abs(ddx) + 12)) * puff * 900 * infl }
            wind += abs(pvx) * infl
            let coupling = 34 * (dx[i - 1] - dx[i]) + (i < Self.K - 1 ? 34 * (dx[i + 1] - dx[i]) : 0)
            let a = -stiff * dx[i] - damp * vx[i] + f + coupling
            vx[i] += a * fdt; dx[i] = max(-70, min(70, dx[i] + vx[i] * fdt))
        }
        dx[0] = 0
        agitation += (min(1, wind / 1500) - agitation) * min(1, fdt * 6)
        let flick = 0.88 + 0.12 * sinf(time * 11 + SandField.vnoise(time * 4, 3) * 6) + (SandField.vnoise(time * 7, 11) - 0.5) * 0.12 * amb

        // sound: a soft fire bed, sparse crackle, a whoosh when the air moves
        let s = Synth.shared
        s.bed(0, gain: 0.012 + 0.03 * agitation + 0.004 * flick, cutoff: 1500 + 1400 * agitation, q: 0.4, type: 0, send: 0.14)
        s.bed(1, gain: 0.02 + 0.015 * agitation, cutoff: 190 + 60 * sinf(time * 1.7), q: 0.5, type: 1, send: 0.1)
        crackleAccum += fdt * (0.5 + 5 * agitation + 0.4 * amb)
        if crackleAccum > 1 {
            crackleAccum = 0
            s.grain(freq: Float.random(in: 1800...6500), q: Float.random(in: 0.8...2.5), gain: Float.random(in: 0.025...0.07) * (0.6 + agitation), dur: Float.random(in: 0.004...0.02), send: 0.2, pan: Float.random(in: -0.3...0.3), click: 1.0)
            if agitation > 0.4 { Haptics.shared.play(.generic) }
        }
        if agitation > 0.55 && Float.random(in: 0...1) < fdt * 2 { s.grain(freq: 380, q: 0.5, gain: 0.05, dur: 0.25, send: 0.3, pan: 0, click: 0) }

        // nodes for the shader: position and radius
        var nodes = [SIMD4<Float>](repeating: .zero, count: 14)
        let hs = 1 - min(0.3, wind * 0.00015)
        for i in 0..<Self.K {
            let t = Float(i) / Float(Self.K - 1)
            let prof = powf(max(t, 0.0001), 0.4) * powf(1 - t, 0.85) * 2.18
            let fl = 1 + 0.10 * sinf(time * 9 + Float(i) * 0.9) * amb * calm + 0.06 * (flick - 1) * 8
            nodes[i] = SIMD4(g.cx + dx[i], base.y - t * g.flameH * hs, max(0.4, g.rMax * prof * fl * (1 + 0.15 * puff)), t)
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 4 + 14)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, flick)
        u[1] = SIMD4(g.cx, g.baseY, g.bw, g.bh)
        u[2] = SIMD4(g.votive ? 1 : 0, ["dark": 0, "dusk": 1, "bokeh": 2][room] ?? 0, 0, 0)
        u[3] = SIMD4(tone(), 1)
        for i in 0..<14 { u[4 + i] = nodes[i] }
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        bloom.strength = SIMD4(0.28, 0.5, 0.95, 0.5)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
