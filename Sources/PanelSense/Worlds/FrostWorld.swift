import AppKit
import Metal
import simd
import QuartzCore

private let frostSrc = MetalCore.common + """
struct FrostU { float4 view; float4 a; float4 b; float4 drops[14]; };   // view: w,h,time,scene ; a: frost level, ridge scale, 0,0 ; b: mask size

float3 frostScene(float2 p, float2 size, float t, int scene) {
    float2 uv = p / size;
    float3 col;
    if (scene == 1) {
        // winter dawn: a pale sky, a low sun, a dark tree line and drifting snow
        col = mix(float3(.95, .62, .52), float3(.30, .45, .70), smoothstep(.95, .1, uv.y));
        col += float3(1.0, .72, .45) * exp(-distance(uv * float2(size.x / size.y, 1), float2(.28, .72)) * 3.0) * .55;
        float ridge = .80 + .06 * fbm(float2(uv.x * 9.0, 1.0)) + .04 * sin(uv.x * 40.0 + fbm(float2(uv.x * 20.0, 3.0)) * 5.0);
        col = mix(col, float3(.06, .09, .13), smoothstep(ridge, ridge + .01, uv.y));
        for (int i = 0; i < 18; i++) {
            float fi = float(i);
            float2 c = float2(fract(hash11(fi * 3.1) + t * .006 * (1.0 + hash11(fi))), fract(hash11(fi * 7.7) + t * .01));
            float r = 5.0 + 14.0 * hash11(fi * 1.7);
            col += float3(1) * smoothstep(r, r * .4, distance(p, c * size)) * .12;
        }
    } else if (scene == 2) {
        // a warm room with fairy lights
        col = mix(float3(.16, .07, .04), float3(.05, .025, .02), uv.y);
        col += float3(1.0, .45, .15) * exp(-distance(uv, float2(.5, 1.05)) * 2.2) * .55;
        for (int i = 0; i < 26; i++) {
            float fi = float(i);
            float2 c = float2(hash11(fi * 5.3), .08 + .55 * hash11(fi * 2.9) + .03 * sin(t * .4 + fi));
            float r = 9.0 + 26.0 * hash11(fi * 9.9);
            float3 lc = mix(float3(1.0, .72, .35), float3(1.0, .45, .3), hash11(fi * 1.3));
            col += lc * smoothstep(r, r * .5, distance(p, c * size)) * (.5 + .28 * sin(t * (.6 + hash11(fi)) + fi));
        }
    } else {
        // night city: out-of-focus lights of every colour, with a little traffic
        col = mix(float3(.03, .035, .09), float3(.012, .012, .03), uv.y);
        col += float3(.15, .08, .22) * exp(-distance(uv, float2(.5, .62)) * 2.6) * .5;
        for (int i = 0; i < 46; i++) {
            float fi = float(i);
            float r = 7.0 + 30.0 * hash11(fi * 3.9);
            float2 c = float2(fract(hash11(fi * 1.9) + (i % 5 == 0 ? t * .006 : 0.0)), .30 + .62 * hash11(fi * 6.1));
            float3 lc = i % 3 == 0 ? float3(1.0, .75, .4) : (i % 3 == 1 ? float3(.5, .75, 1.0) : float3(1.0, .4, .5));
            col += lc * smoothstep(r, r * .55, distance(p, c * size)) * (.42 + .3 * hash11(fi * 8.8));
        }
    }
    col = mix(float3(dot(col, float3(.3, .59, .11))), col, 1.35);
    return col * (scene == 1 ? .85 : 1.45);
}

float ridged(float2 p) { return 1.0 - abs(2.0 * vnoise(p) - 1.0); }

float dseg(float2 p, float2 a, float2 b) { float2 pa = p - a, ba = b - a; float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0); return length(pa - ba * h); }

// ice ferns: six-armed dendrites with side branches, one per jittered seed, each with its own orientation and reach
float crystals(float2 p, float growth) {
    const float cs = 190.0;
    float2 g = floor(p / cs);
    float best = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 cell = g + float2(i, j);
        float2 c = (cell + .2 + .6 * hash22(cell + 5.0)) * cs;
        float rot = hash21(cell + 11.0) * 1.0472, reach = (60.0 + 70.0 * hash21(cell + 3.0)) * growth;
        float2 d = p - c;
        float r = length(d);
        if (r > reach) continue;
        float a = atan2(d.y, d.x) - rot;
        float w = fmod(a + 12.5664, 1.0472) - .5236;                       // fold into one 60 degree wedge
        float2 q = float2(r * cos(w), r * sin(w));                          // along / across the nearest arm
        float stem = smoothstep(2.0, .2, abs(q.y)) * smoothstep(reach, reach * .85, q.x);
        float br = 0.0;
        float sp = 13.0;
        for (int k = 1; k < 9; k++) {                                       // side branches, shorter toward the tip
            float u0 = float(k) * sp;
            float L = (reach - u0) * .38;
            if (L < 2.0) break;
            float2 a0 = float2(u0, 0.0);
            float2 b0 = a0 + L * float2(cos(1.0472), sin(1.0472));
            float2 b1 = a0 + L * float2(cos(1.0472), -sin(1.0472));
            br = max(br, smoothstep(1.8, .1, min(dseg(q, a0, b0), dseg(q, a0, b1))));
        }
        best = max(best, max(stem, br * .85) * smoothstep(reach, reach * .5, r) * (.55 + .45 * smoothstep(8.0, 30.0, r)));
    }
    return best;
}

fragment float4 frostFrag(VOut in [[stage_in]], constant FrostU& U [[buffer(0)]], texture2d<float> mask [[texture(0)]]) {
    constexpr sampler lin(address::clamp_to_edge, filter::linear);
    float2 size = U.view.xy; float t = U.view.z; int scene = int(U.view.w + .5);
    float2 uv = in.uv, p = uv * size;
    float2 e = 1.0 / U.b.xy;
    float m = mask.sample(lin, uv).r;
    float mx = mask.sample(lin, uv + float2(e.x, 0)).r - mask.sample(lin, uv - float2(e.x, 0)).r;
    float my = mask.sample(lin, uv + float2(0, e.y)).r - mask.sample(lin, uv - float2(0, e.y)).r;

    // crystalline growth: frost closes in first along the ridges of an ice-fern pattern
    float2 w2 = float2(vnoise(p * .02) - .5, vnoise(p * .02 + 9.0) - .5) * 16.0;
    float2 q = p + w2 + (vnoise(p * .09) - .5) * 9.0;
    float fern = ridged(q * float2(.05, .09)) * .45 + ridged(q * float2(.11, .17) + 7.0) * .3 + ridged(q * .32 + 3.0) * .25;
    fern = pow(clamp(fern, 0.0, 1.0), 1.7) * 1.5;
    float vein = crystals(p, smoothstep(.15, .95, m));
    float grain = hash21(floor(p * 1.5)) * .5 + .5 * vnoise(p * .8);
    fern = clamp(fern * .75 + vein * .55, 0.0, 1.4);
    float cover = smoothstep(.34, .66, m + (fern - .5) * .55);
    float level = U.a.x;                       // frost thickness
    float rim = smoothstep(.15, .85, length((uv - float2(.5, .45)) * float2(1.7, 1.0)));
    float frost = cover * level * (.38 + .72 * rim);

    // what you see through the glass: sharp where clear (slightly refracted at the edges), soft where frosted
    float2 refr = float2(mx, my) * 7.0;
    float3 sharp = frostScene(p + refr, size, t, scene);
    float3 soft = float3(0);
    float blur = 5.0 + 22.0 * frost;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * 0.785398 + hash21(floor(p * .1)) * 6.28;
        soft += frostScene(p + float2(cos(a), sin(a)) * blur * (.5 + .5 * float(i % 3) * .5), size, t, scene);
    }
    soft = (soft / 8.0 + frostScene(p, size, t, scene)) * .5;
    float3 scenec = mix(sharp, soft * 1.5, smoothstep(0.0, .55, frost));

    // frost body: cool white, brighter on the crystal ridges, with fine sparkle
    float3 ice = mix(float3(.60, .70, .80), float3(.93, .97, 1.0), fern);
    float lightTL = .75 + .25 * dot(normalize(float2(-1, -1)), normalize(float2(mx, my) + 1e-4)) * min(1.0, length(float2(mx, my)) * 12.0);
    float amount = frost * (.30 + .30 * fern + .12 * grain);
    float3 col = mix(scenec * (1.0 - .1 * frost), ice * lightTL * (.34 + 1.0 * length(scenec)), clamp(amount, 0.0, .72));
    col += float3(.92, .97, 1.0) * vein * frost * (.10 + .22 * length(scenec));
    float glint = step(.9965, hash21(floor(p * .9) + floor(t * .6))) * frost;
    col += float3(1.0, .98, .95) * glint * .8;

    // condensation beads along the edge of the cleared patch
    float edge = smoothstep(.05, .35, m) * (1.0 - smoothstep(.45, .8, m));
    float2 cell = floor(p / 8.0), f = fract(p / 8.0) - .5;
    float2 jit = (hash22(cell) - .5) * .5;
    float r = .16 + .16 * hash21(cell + 4.0);
    float bead = smoothstep(r, r * .6, length(f - jit)) * step(.35, hash21(cell + 9.0)) * edge;
    float3 bn = normalize(float3((f - jit) * 3.0, 1.0));
    col = mix(col, scenec * .55 + float3(.8, .9, 1.0) * pow(max(dot(bn, normalize(float3(-.5, -.6, .65))), 0.0), 12.0) * .8, bead * .9);

    // droplets that have condensed and are running down: little lenses that show the scene upside down
    int nd = int(U.b.z + .5);
    for (int i = 0; i < 14; i++) {
        if (i >= nd) break;
        float4 dr = U.drops[i];
        float2 dd = p - dr.xy;
        float rad = dr.z;
        float2 dn = dd / float2(rad, rad * 1.25);
        float rr = dot(dn, dn);
        if (rr < 1.4) {
            float3 nrm = normalize(float3(dn, sqrt(max(1.0 - min(rr, 1.0), 0.0))));
            float3 lens = frostScene(p - dd * 2.4, size, t, scene) * 1.2 + float3(.04, .05, .07);
            float hl = pow(max(dot(nrm, normalize(float3(-.5, -.6, .65) + float3(0, 0, 1))), 0.0), 36.0);
            float3 dc = lens * (.8 + .3 * (1.0 - nrm.z)) + float3(1.0) * hl * 1.4 + float3(.7, .85, 1.0) * pow(1.0 - nrm.z, 2.5) * .35;
            col *= 1.0 - .35 * smoothstep(1.4, .9, length((dn - float2(.25, .4)))) * step(1.0, rr);
            col = mix(col, dc, smoothstep(1.0, .85, rr));
        }
    }
    // a faint sheen across the glass, and a cold vignette
    float sheen = smoothstep(.25, .0, abs(uv.x * .8 + uv.y * .5 - .55)) * .05;
    col += float3(.8, .9, 1.0) * sheen;
    col *= .78 + .22 * smoothstep(1.1, .3, length((uv - .5) * float2(1.5, 1.0)));
    col = col / (1.0 + col * .5) * 1.35;
    col += (hash21(in.pos.xy + t) - .5) / 255.0;
    return float4(col, 1.0);
}
"""

@MainActor
final class FrostView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let options: WorldSettings
    private var mask: [Float] = []
    private var tmp: [Float] = []
    private var tex: MTLTexture?
    private var gw = 0, gh = 0
    private var time: Float = 0
    private var size = CGSize.zero

    // pointer
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false, down = false
    private var hold: Float = 0
    private var lastEvent: TimeInterval = 0
    private var last: CGPoint?
    private var wipeAccum: CGFloat = 0
    private var energy: Float = 0
    private var tickAccum: Float = 0
    private struct Drop { var x: Float, y: Float, r: Float, vy: Float, age: Float, run: Float, sway: Float }
    private var drops: [Drop] = []
    private var dropTimer: Float = 0

    // options
    private var scene = "city", thickness = "normal", regrow = "medium", squeak = true
    private var volume: Float = 1

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("frost", source: frostSrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "frostFrag")
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        scene = o.string("scene", "city"); thickness = o.string("frost", "normal")
        regrow = o.string("regrow", "medium"); squeak = o.string("squeak", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }

    override func sizeChanged(_ s: CGSize) {
        size = s
        gw = max(24, Int(s.width / 3)); gh = max(24, Int(s.height / 3))
        mask = [Float](repeating: 1, count: gw * gh); tmp = mask
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: gw, height: gh, mipmapped: false)
        d.usage = .shaderRead
        tex = core.device.makeTexture(descriptor: d)
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false; down = false; last = nil }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: inside = false; hold = 0; last = nil; pvx = 0; pvy = 0
        case .down: down = true; inside = true; px = Float(e.location.x); py = Float(e.location.y); lastEvent = e.timestamp
        case .up: down = false
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy); lastEvent = e.timestamp
        }
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.4, down: true, path: { t in CGPoint(x: w * (0.2 + 0.6 * t), y: h * (0.42 + 0.12 * sin(t * 7))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func clear(at x: Float, _ y: Float, radius: Float, amount: Float) {
        let cx = x / 3, cy = y / 3, r = radius / 3
        let x0 = max(0, Int(cx - r - 1)), x1 = min(gw - 1, Int(cx + r + 1)), y0 = max(0, Int(cy - r - 1)), y1 = min(gh - 1, Int(cy + r + 1))
        if x0 > x1 || y0 > y1 { return }
        for j in y0...y1 { for i in x0...x1 {
            let d = hypotf(Float(i) - cx, Float(j) - cy) / r
            if d < 1 { let k = j * gw + i; let fall = (1 - d * d) * (1 - d * d); mask[k] = max(0, mask[k] - amount * (0.15 + 0.85 * fall)) }
        } }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let tex, gw > 0, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        let now = CACurrentMediaTime()
        if inside, now - lastEvent > 0.05 { let k = expf(-fdt * 16); pvx *= k; pvy *= k }
        let speed = hypotf(pvx, pvy)

        // breath: holding still over the glass opens a clear patch that grows; a finger wipes a narrower, cleaner track
        if inside {
            hold = speed < 40 ? min(hold + fdt, 2.5) : max(0, hold - fdt * 2)
            let breathR = 15 + 24 * min(1, hold / 1.4)
            clear(at: px, py, radius: breathR, amount: fdt * (1.2 + 1.6 * min(1, hold)))
            if down { clear(at: px, py, radius: 19, amount: 1.0) }
        }
        if down, let l = last {
            // fill in the stroke between events
            let dx = CGFloat(px) - l.x, dy = CGFloat(py) - l.y, d = hypot(dx, dy)
            if d > 3 { for i in 1..<Int(d / 3) { let f = CGFloat(i) / CGFloat(Int(d / 3)); clear(at: Float(l.x + dx * f), Float(l.y + dy * f), radius: 19, amount: 1.0) } }
            wipeAccum += d
            if wipeAccum > 46 * Haptics.shared.cadence { wipeAccum = 0; Haptics.shared.play(.alignment) }
        }
        last = down ? CGPoint(x: CGFloat(px), y: CGFloat(py)) : nil

        // breath fog condenses into droplets: they bead, grow, then run down the glass leaving a clear trail
        dropTimer -= fdt
        if inside && hold > 0.9 && dropTimer <= 0 && drops.count < 14 {
            dropTimer = Float.random(in: 0.35...0.9)
            let a = Float.random(in: 0..<6.283), rr = Float.random(in: 8...26)
            drops.append(Drop(x: px + cosf(a) * rr, y: py + sinf(a) * rr, r: 2.2, vy: 0, age: 0, run: Float.random(in: 0.8...2.2), sway: Float.random(in: 0..<6.28)))
        }
        for i in drops.indices.reversed() {
            var d = drops[i]
            d.age += fdt
            d.r = min(6.2, d.r + fdt * 1.6)
            if d.age > d.run { d.vy = min(150, d.vy + fdt * 90); d.x += sinf(time * 3 + d.sway) * fdt * 6 }
            d.y += d.vy * fdt
            if d.vy > 5 { clear(at: d.x, d.y - 3, radius: d.r * 1.15 + 1.5, amount: 0.7); d.r = max(3.2, d.r - fdt * 0.25) }
            if d.y > Float(size.height) + 10 { drops.remove(at: i); continue }
            if d.vy > 5 && Float.random(in: 0...1) < fdt * 1.4 { Synth.shared.grain(freq: Float.random(in: 3000...5200), q: 2.5, gain: 0.012, dur: 0.01, send: 0.3, pan: d.x / Float(size.width) - 0.5, click: 0.6) }
            drops[i] = d
        }
        // frost creeps back: faster beside frost that's already there, so it closes in from the edges
        let rate: Float = ["slow": 0.020, "medium": 0.055, "fast": 0.14][regrow] ?? 0.055
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.5 : 1
        for j in 1..<(gh - 1) { for i in 1..<(gw - 1) {
            let k = j * gw + i
            let n = (mask[k - 1] + mask[k + 1] + mask[k - gw] + mask[k + gw]) * 0.25
            tmp[k] = min(0.94, mask[k] + fdt * rate * calm * (0.12 + 1.3 * n * n) * (1 - mask[k] * 0.4))
        } }
        for j in 1..<(gh - 1) { for i in 1..<(gw - 1) { mask[j * gw + i] = tmp[j * gw + i] } }
        mask.withUnsafeBytes { tex.replace(region: MTLRegionMake2D(0, 0, gw, gh), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: gw * 4) }

        // sound: a squeak while wiping, a soft breath while holding, tiny ice ticks as frost regrows
        energy += (min(1, (down ? speed : 0) / 500) - energy) * 0.2
        let s = Synth.shared
        let breath: Float = inside && !down ? min(1, hold / 1.0) * 0.5 : 0
        s.bed(0, gain: squeak ? energy * 0.05 : 0, cutoff: 1100 + 1500 * min(1, speed / 700), q: 7, type: 0, send: 0.1)
        s.bed(1, gain: breath * 0.045 + 0.003, cutoff: 700 + 500 * breath, q: 0.6, type: 0, send: 0.2)
        tickAccum += fdt * (0.8 + rate * 12)
        if tickAccum > 1 {
            tickAccum = 0
            s.grain(freq: Float.random(in: 4500...9000), q: Float.random(in: 2...5), gain: Float.random(in: 0.012...0.03), dur: Float.random(in: 0.004...0.012), send: 0.4, pan: Float.random(in: -0.5...0.5), click: 0.5)
        }

        let level: Float = ["thin": 0.72, "normal": 0.92, "thick": 1.1][thickness] ?? 0.92
        var u = [SIMD4<Float>](repeating: .zero, count: 17)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, Float(["city": 0, "dawn": 1, "room": 2][scene] ?? 0))
        u[1] = SIMD4(level, 1, 0, 0)
        u[2] = SIMD4(Float(gw), Float(gh), Float(min(14, drops.count)), 0)
        for (i, d) in drops.prefix(14).enumerated() { u[3 + i] = SIMD4(d.x, d.y, d.r, 0) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }
}
