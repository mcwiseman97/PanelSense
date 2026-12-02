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

float bicubicDens(texture2d<float> t, float2 uv) {
    constexpr sampler sm(address::clamp_to_edge, filter::linear);
    float2 sz = float2(t.get_width(), t.get_height());
    float2 x = uv * sz - .5, f = fract(x), i = floor(x);
    float2 w0 = f * (-.5 + f * (1.0 - .5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w2 = f * (.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-.5 + .5 * f);
    float2 g0 = w0 + w1, g1 = w2 + w3;
    float2 h0 = (i - .5 + w1 / g0 + .5) / sz, h1 = (i + 1.5 + w3 / g1 + .5) / sz;
    h0 = (i - 1.0 + w1 / g0 + .5) / sz; h1 = (i + 1.0 + w3 / g1 + .5) / sz;
    float r = g0.y * (g0.x * t.sample(sm, float2(h0.x, h0.y)).r + g1.x * t.sample(sm, float2(h1.x, h0.y)).r)
            + g1.y * (g0.x * t.sample(sm, float2(h0.x, h1.y)).r + g1.x * t.sample(sm, float2(h1.x, h1.y)).r);
    return max(r, 0.0);
}

fragment float4 smokeFrag(VOut in [[stage_in]], constant SmokeU& U [[buffer(0)]], texture2d<float> dens [[texture(0)]]) {
    constexpr sampler sm(address::clamp_to_edge, filter::linear);
    float2 size = U.view.xy; float t = U.view.z;
    float2 p = in.uv * size;
    // fine filaments: warp the lookup with a little noise so the coarse fluid grid reads as wisps
    float2 w = float2(fbm(p * .035 + t * .05), fbm(p * .035 + 7.0 - t * .04)) - .5;
    float2 uvw = in.uv + w * float2(.012, .005);
    float d = bicubicDens(dens, uvw);
    float fine = .86 + .28 * fbm(p * .05 + float2(0, -t * .4));
    d *= fine;
    if (d < .002) return float4(0);
    // light: a beam from the upper left. March toward it to find how much smoke is in the way.
    float2 a = float2(-40.0, -20.0);
    float2 L = normalize(a - p);
    float od = 0.0;
    for (int i = 1; i <= 6; i++) od += dens.sample(sm, uvw + L * float(i) * 14.0 / size).r;
    float shadow = exp(-od * .22);
    float2 dirB = normalize(U.src.xy - a), q = p - a;
    float along = dot(q, dirB), across = abs(q.x * dirB.y - q.y * dirB.x);
    float beam = exp(-pow(across / (90.0 + along * .12), 2.0)) * smoothstep(0.0, 160.0, along);
    float3 tone = U.tone.rgb;
    float3 col = tone * (.10 + .30 * shadow + 1.6 * beam * shadow) + float3(1.0, .72, .45) * smoothstep(.25, .0, d) * beam * .6;
    float alpha = 1.0 - exp(-d * 3.0 * U.tone.w);
    // fade at the very top so the plume dissolves rather than hitting the edge
    alpha *= smoothstep(0.0, .10, in.uv.y);
    return float4(col * alpha, alpha);
}
"""

final class SmokeFluid {
    let w: Int, h: Int
    var u: [Float], v: [Float], d: [Float]
    private var u0: [Float], v0: [Float], d0: [Float], d1: [Float], p: [Float], div: [Float], curl: [Float]
    init(w: Int, h: Int) {
        self.w = w; self.h = h
        let n = w * h
        u = .init(repeating: 0, count: n); v = u; d = u; u0 = u; v0 = u; d0 = u; d1 = u; p = u; div = u; curl = u
    }
    @inline(__always) private func ix(_ i: Int, _ j: Int) -> Int { min(max(j, 0), h - 1) * w + min(max(i, 0), w - 1) }
    private func sample(_ f: [Float], _ x: Float, _ y: Float) -> Float {
        let xx = min(max(x, 0), Float(w - 1) - 0.001), yy = min(max(y, 0), Float(h - 1) - 0.001)
        let i = Int(xx), j = Int(yy); let fx = xx - Float(i), fy = yy - Float(j)
        let a = f[j * w + i], b = f[j * w + i + 1], c = f[(j + 1) * w + i], e = f[(j + 1) * w + i + 1]
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + e * fx) * fy
    }
    private func advect(_ dst: inout [Float], _ src: [Float], dt: Float) {
        for j in 0..<h { for i in 0..<w {
            let k = j * w + i
            dst[k] = sample(src, Float(i) - dt * u[k], Float(j) - dt * v[k])
        } }
    }
    private func project() {
        for j in 1..<(h - 1) { for i in 1..<(w - 1) {
            let k = j * w + i
            div[k] = -0.5 * (u[k + 1] - u[k - 1] + v[k + w] - v[k - w]); p[k] = 0
        } }
        for _ in 0..<22 {
            for j in 1..<(h - 1) { for i in 1..<(w - 1) {
                let k = j * w + i
                p[k] = (div[k] + p[k - 1] + p[k + 1] + p[k - w] + p[k + w]) * 0.25
            } }
            for i in 0..<w { p[i] = 0 }                         // open top
            for j in 0..<h { p[j * w] = p[j * w + 1]; p[j * w + w - 1] = p[j * w + w - 2] }
            for i in 0..<w { p[(h - 1) * w + i] = p[(h - 2) * w + i] }
        }
        for j in 1..<(h - 1) { for i in 1..<(w - 1) {
            let k = j * w + i
            u[k] -= 0.5 * (p[k + 1] - p[k - 1]); v[k] -= 0.5 * (p[k + w] - p[k - w])
        } }
    }
    /// One step. dt in seconds, velocities in cells per second.
    func step(dt: Float, buoyancy: Float, vort: Float, dissipate: Float) {
        // buoyancy: smoke is warm, so it rises (negative y)
        for k in 0..<(w * h) { v[k] -= buoyancy * d[k] * dt }
        // vorticity confinement keeps the curls alive
        if vort > 0 {
            for j in 1..<(h - 1) { for i in 1..<(w - 1) {
                let k = j * w + i
                curl[k] = 0.5 * ((v[k + 1] - v[k - 1]) - (u[k + w] - u[k - w]))
            } }
            for j in 2..<(h - 2) { for i in 2..<(w - 2) {
                let k = j * w + i
                let gx = 0.5 * (abs(curl[k + 1]) - abs(curl[k - 1])), gy = 0.5 * (abs(curl[k + w]) - abs(curl[k - w]))
                let len = sqrtf(gx * gx + gy * gy) + 1e-5
                u[k] += vort * dt * (gy / len) * curl[k]; v[k] -= vort * dt * (gx / len) * curl[k]
            } }
        }
        project()
        advect(&u0, u, dt: dt); advect(&v0, v, dt: dt)
        swap(&u, &u0); swap(&v, &v0)
        project()
        // density: MacCormack advection (sharp, low diffusion), clamped to the local range
        advect(&d1, d, dt: dt)
        for j in 0..<h { for i in 0..<w {
            let k = j * w + i
            d0[k] = sample(d1, Float(i) + dt * u[k], Float(j) + dt * v[k])
        } }
        for j in 0..<h { for i in 0..<w {
            let k = j * w + i
            let x = Float(i) - dt * u[k], y = Float(j) - dt * v[k]
            let ii = min(max(Int(x), 0), w - 2), jj = min(max(Int(y), 0), h - 2)
            let a = d[jj * w + ii], b = d[jj * w + ii + 1], c = d[(jj + 1) * w + ii], e = d[(jj + 1) * w + ii + 1]
            let lo = min(min(a, b), min(c, e)), hi = max(max(a, b), max(c, e))
            var r = d1[k] + 0.5 * (d[k] - d0[k])
            r = min(max(r, lo), hi)
            d[k] = r * (1 - dissipate * dt)
        } }
        // a whisper of diffusion rounds off the grid's stair-steps
        for j in 1..<(h - 1) { for i in 1..<(w - 1) {
            let k = j * w + i
            d0[k] = d[k] + ((d[k - 1] + d[k + 1] + d[k - w] + d[k + w]) * 0.25 - d[k]) * 0.07
        } }
        for j in 1..<(h - 1) { for i in 1..<(w - 1) { d[j * w + i] = d0[j * w + i] } }
        for i in 0..<w { d[i] = 0; d[w + i] *= 0.5 }
        for j in 0..<h { d[j * w] = 0; d[j * w + w - 1] = 0 }
    }
    func addDensity(x: Float, y: Float, radius: Float, amount: Float) {
        let r = Int(radius * 2) + 1
        for j in (Int(y) - r)...(Int(y) + r) { for i in (Int(x) - r)...(Int(x) + r) {
            guard i > 0, i < w - 1, j > 0, j < h - 1 else { continue }
            let dx = Float(i) - x, dy = Float(j) - y
            d[j * w + i] += amount * expf(-(dx * dx + dy * dy) / (radius * radius))
        } }
    }
    func addVelocity(x: Float, y: Float, radius: Float, vx: Float, vy: Float, blend: Float) {
        let r = Int(radius * 2) + 1
        for j in (Int(y) - r)...(Int(y) + r) { for i in (Int(x) - r)...(Int(x) + r) {
            guard i > 0, i < w - 1, j > 0, j < h - 1 else { continue }
            let dx = Float(i) - x, dy = Float(j) - y
            let k = expf(-(dx * dx + dy * dy) / (radius * radius)) * blend
            u[j * w + i] += (vx - u[j * w + i]) * k; v[j * w + i] += (vy - v[j * w + i]) * k
        } }
    }
}

@MainActor
final class SmokeView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let smokePSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private var fluid: SmokeFluid?
    private var densTex: MTLTexture?
    private var half: [Float16] = []
    private var size = CGSize.zero
    private var time: Float = 0
    private var acc: Float = 0
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false
    private var lastEvent: TimeInterval = 0
    private var disturbance: Float = 0
    private var whispAccum: Float = 0
    private var smokeTick: Float = 0

    // options
    private var source = "incense", tone = "silver", wind = "none", density = "normal", style = "ribbon"
    private var volume: Float = 1
    private var builtKey = ""

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("smoke2", source: smokeSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "smokeBgFrag", format: .rgba16Float)
        smokePSO = core.pipeline(lib, vertex: "fsVertex", fragment: "smokeFrag", format: .rgba16Float, premultiplied: true)
        batch = GlowBatch(capacity: 64, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        source = o.string("source", "incense"); tone = o.string("tone", "silver"); wind = o.string("wind", "none"); density = o.string("density", "normal"); style = o.string("style", "ribbon")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let key = "\(source)-\(style)"
        if key != builtKey { let first = builtKey.isEmpty; builtKey = key; if !first && size.width > 10 { buildFluid(); return true } }
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        buildFluid()
    }
    private func buildFluid() {
        guard size.width > 10 else { return }
        let gw = 136, gh = max(80, Int(Float(gw) * Float(size.height / size.width)))
        fluid = SmokeFluid(w: gw, h: gh)
        half = [Float16](repeating: 0, count: gw * gh)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: gw, height: gh, mipmapped: false)
        d.usage = .shaderRead; d.storageMode = .shared
        densTex = core.device.makeTexture(descriptor: d)
        for _ in 0..<360 { stepFluid(1.0 / 30) }          // start with a plume already standing
    }
    func appear() { reloadOptions(); startRendering() }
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
        default: return SIMD2(W * 0.5, H * 0.70)
        }
    }

    private func stepFluid(_ dt: Float) {
        guard let f = fluid, size.width > 10 else { return }
        let cellX = Float(size.width) / Float(f.w), cellY = Float(size.height) / Float(f.h)
        let t0 = tip
        let gx = t0.x / cellX, gy = t0.y / cellY
        let ribbon = style == "ribbon"
        let rate: Float = (["light": 0.7, "normal": 1.3, "thick": 3.0][density] ?? 1.3) * (ribbon ? 0.55 : 1)
        let rad: Float = ribbon ? 0.7 : (source == "sage" ? 3.5 : (source == "cone" ? 1.8 : 0.9))
        f.addDensity(x: gx, y: gy, radius: rad, amount: rate * dt * (source == "sage" ? 1.2 : 1))
        let jitter = (SandField.vnoise(time * 1.3, 4) - 0.5) * (style == "ribbon" ? 0.6 : 3)
        f.addVelocity(x: gx, y: gy - 1, radius: rad + 1, vx: jitter, vy: -(style == "ribbon" ? 26 : (source == "sage" ? 12 : 17)), blend: min(1, dt * 12))
        // a breeze drifts across and wanders
        if wind == "breeze" {
            let gust = 3.2 + 2.2 * sinf(time * 0.35) + (SandField.vnoise(time * 0.6, 9) - 0.5) * 3
            for k in 0..<(f.w * f.h) { f.u[k] += (gust - f.u[k]) * min(1, dt * 0.35) * (k / f.w > Int(Float(f.h) * 0.05) ? 1 : 0) * 0.5 }
        }
        // the cursor stirs the air
        if inside {
            let sp = hypotf(pvx, pvy)
            if sp > 12 {
                f.addVelocity(x: px / cellX, y: py / cellY, radius: 6, vx: pvx / cellX * 0.55, vy: pvy / cellY * 0.55, blend: min(0.6, dt * 14))
            }
        }
        f.step(dt: dt, buoyancy: style == "ribbon" ? 46 : 34, vort: style == "ribbon" ? 3.2 : 9, dissipate: style == "ribbon" ? 0.11 : 0.075)
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer(), let f = fluid, let densTex else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 16); pvx *= k; pvy *= k }
        acc += fdt
        var n = 0
        while acc >= 1.0 / 60 && n < 2 { stepFluid(1.0 / 60); acc -= 1.0 / 60; n += 1 }
        if n == 2 { acc = 0 }
        for k in 0..<half.count { half[k] = Float16(min(f.d[k], 8)) }
        half.withUnsafeBytes { densTex.replace(region: MTLRegionMake2D(0, 0, f.w, f.h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: f.w * 2) }
        let sp = inside ? hypotf(pvx, pvy) : 0
        disturbance += (min(1, sp / 900) - disturbance) * min(1, fdt * 5)

        // sound: faint moving air, a soft whisp when disturbed
        let s = Synth.shared
        s.bed(0, gain: 0.006 + 0.03 * disturbance, cutoff: 1500 + 1800 * disturbance, q: 0.35, type: 0, send: 0.3)
        s.bed(1, gain: 0.006 + 0.012 * disturbance, cutoff: 260, q: 0.5, type: 1, send: 0.2)
        smokeTick -= fdt
        if disturbance > 0.15 && smokeTick <= 0 { smokeTick = 0.09 / max(0.5, Float(1 / Haptics.shared.cadence)); Haptics.shared.play(.alignment) }
        whispAccum += fdt * disturbance * 5
        if whispAccum > 1 { whispAccum = 0; s.grain(freq: Float.random(in: 900...2600), q: 0.5, gain: 0.03 * (0.5 + disturbance), dur: Float.random(in: 0.18...0.4), send: 0.5, pan: (px / Float(size.width) - 0.5), click: 0); if disturbance > 0.5 { Haptics.shared.play(.generic) } }

        let col: SIMD3<Float>
        switch tone { case "amber": col = SIMD3(1.0, 0.72, 0.42); case "violet": col = SIMD3(0.66, 0.58, 1.0); default: col = SIMD3(0.85, 0.88, 0.95) }
        let t0 = tip
        batch.reset()
        let flick = 0.85 + 0.15 * sinf(time * 7)
        if source != "sage" {
            batch.add(GlowInst(pos: t0, radius: 22, intensity: 0.5 * flick, color: SIMD4(1.0, 0.35, 0.1, 1), param: SIMD4(0, 2, 0, 0)))
            batch.add(GlowInst(pos: t0, radius: 3.2, intensity: 2.2 * flick, color: SIMD4(1.0, 0.55, 0.2, 1), param: SIMD4(1, 0.6, 0, 0)))
        } else {
            batch.add(GlowInst(pos: t0 + SIMD2(0, 4), radius: 26, intensity: 0.55 * flick, color: SIMD4(1.0, 0.35, 0.1, 1), param: SIMD4(0, 2, 0, 0)))
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 3)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, 0)
        u[1] = SIMD4(t0.x, t0.y, Float(["incense": 0, "sage": 1, "cone": 2][source] ?? 0), 0)
        u[2] = SIMD4(col, style == "ribbon" ? 1.5 : 1)
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: 48, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.setRenderPipelineState(smokePSO)
        enc.setFragmentBytes(&u, length: 48, index: 0)
        enc.setFragmentTexture(densTex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.endEncoding()
        bloom.strength = SIMD4(0.25, 0.4, 1.0, 0.5)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
