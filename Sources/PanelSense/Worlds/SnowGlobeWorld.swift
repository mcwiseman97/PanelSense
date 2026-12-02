import AppKit
import Metal
import simd
import QuartzCore

private let snowSrc = MetalCore.common + GlowShaders.source + """
struct GlobeU {
    float4 view;        // w, h, time, agitation
    float4 globe;       // cx, cy, R, spin
    float4 style;       // scene, time of day, tilt x, 0
    float4 tone;        // window glow rgb
    float4 mood;        // whiteout, 0, 0, 0
    float4 houses[8];   // x, half width, wall height, roof height
    float4 houseB[8];   // windows, seed, type (0 house, 1 church, 2 cabin), 0
};

float sdTri(float2 p, float2 c, float w, float h) {
    float2 q = p - c;
    float k = clamp((q.y + h) / (2.0 * h), 0.0, 1.0);
    return max(abs(q.x) - w * k, max(q.y - h, -h - q.y));
}
float sdBox(float2 p, float2 c, float2 hs) { float2 d = abs(p - c) - hs; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0); }
float cov(float d, float aa) { return 1.0 - smoothstep(0.0, aa, d); }
float gyAt(float x) { return .55 + .03 * sin(x * 3.1 + .6) + .018 * sin(x * 7.3); }

float3 pine(float3 col, float2 g, float x, float base, float s, float3 dark, float3 snowc, float3 skyc) {
    float tree = 1e9;
    for (int k = 0; k < 4; k++) {
        float kk = float(k);
        tree = min(tree, sdTri(g, float2(x, base - .05 * s - kk * .07 * s), (.115 - kk * .02) * s, .055 * s));
    }
    float m = cov(tree, .004);
    float lit = smoothstep(-.12, .12, g.x - x);                                      // lit from the left
    float3 c = mix(dark * 1.25, dark * .55, lit);
    c = mix(c, snowc, smoothstep(.0, .8, fract((g.y - base) / (.07 * s) + .5)) * .35 * (1.0 - lit * .5));
    c += skyc * .06;
    return mix(col, c, m);
}

float3 innerScene(float2 g, constant GlobeU& U, float t) {
    int scene = int(U.style.x + .5), tod = int(U.style.y + .5);
    float spin = U.globe.w;
    float3 glow = U.tone.rgb;
    float3 top, hor;
    if (tod == 0) { top = float3(.035, .05, .17); hor = float3(1.0, .50, .30); }
    else if (tod == 1) { top = float3(.01, .018, .07); hor = float3(.10, .20, .42); }
    else { top = float3(.10, .14, .36); hor = float3(1.0, .68, .52); }
    float sky = smoothstep(-.95, .46, g.y);
    float3 col = mix(top, hor, pow(sky, 1.7));
    float h = hash21(floor(g * 85.0 + spin * 12.0));
    col += float3(.9, .95, 1.0) * step(.987, h) * smoothstep(.25, -.5, g.y) * (.5 + .5 * sin(t * 2.0 + h * 50.0)) * (tod == 2 ? .15 : (tod == 0 ? .5 : 1.1));
    float2 mp = tod == 2 ? float2(.30 - spin * .02, .22) : float2(-.38 - spin * .02, -.44);
    float3 body = tod == 2 ? float3(1.0, .78, .5) : float3(.78, .86, 1.0);
    col += body * (exp(-length(g - mp) * (tod == 2 ? 5.0 : 12.0)) * (tod == 2 ? .9 : .6) + smoothstep(.065, .05, length(g - mp)) * (tod == 2 ? 0.0 : 1.5));
    // far hills, hazier with distance
    for (int k = 0; k < 2; k++) {
        float kk = float(k);
        float hy = .31 + .06 * kk + .06 * sin(g.x * (2.2 + kk) + spin * (.05 + .07 * kk) + kk * 2.0) + .02 * sin(g.x * 9.0 + kk);
        float3 hc = mix(hor * .30 + float3(.025, .03, .06), float3(.03, .04, .08), kk * .6);
        col = mix(col, hc, smoothstep(hy, hy + .012, g.y));
    }
    float3 snowc = mix(float3(.80, .86, .98), hor * .9, .22);
    float3 pineDark = float3(.03, .09, .08);
    // distant trees
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float x = -.8 + fi * .4 + (hash11(fi * 3.3) - .5) * .2 + spin * .06;
        col = pine(col, g, x, gyAt(x) - .05, .55, pineDark * 1.4, snowc, hor);
    }
    // the buildings
    for (int i = 0; i < 8; i++) {
        float4 H = U.houses[i], B = U.houseB[i];
        if (H.y < .001) continue;
        float cx = H.x + spin * .12;
        float gy = gyAt(cx);
        float wallH = H.z, roofH = H.w;
        float2 bc = float2(cx, gy - wallH);
        float body = sdBox(g, bc, float2(H.y, wallH));
        float seed = B.y;
        float3 wall = mix(float3(.24, .13, .09), float3(.10, .15, .22), hash11(seed * 7.1));
        if (B.z > 1.5) wall = float3(.20, .11, .07);
        wall *= .5 + .6 * smoothstep(1.0, -1.0, (g.x - cx) / H.y);                 // lit from the left
        col = mix(col, wall, cov(body, .004));
        float roof = sdTri(g, float2(cx, gy - wallH * 2.0 - roofH), H.y * 1.15, roofH);
        float3 roofc = float3(.07, .07, .11);
        col = mix(col, roofc, cov(roof, .004));
        // the snow cap along the roof edge
        float cap = sdTri(g, float2(cx, gy - wallH * 2.0 - roofH + .012), H.y * 1.15, roofH);
        col = mix(col, snowc * (.75 + .25 * smoothstep(1.0, -1.0, (g.x - cx) / H.y)), cov(cap, .004) * step(g.y, gy - wallH * 2.0 - roofH * (1.0 - .35)) * .95 + cov(cap, .004) * .0);
        col = mix(col, snowc * .95, cov(roof, .004) * smoothstep(.0, .2, (gy - wallH * 2.0 - roofH * .55) - g.y + .12) * .85 * step(.5, 1.0));
        // glowing windows
        int nw = int(B.x + .5);
        for (int k = 0; k < 4; k++) {
            if (k >= nw) break;
            float kk = float(k);
            float wx = cx + (kk - (float(nw) - 1.0) * .5) * (H.y * 2.0 / (float(nw) + .3)) * .8;
            float wy = gy - wallH * (k % 2 == 0 ? 1.15 : .85);
            float on = step(.18, hash21(float2(seed * 9.0 + kk, floor(t * .05) + kk)));
            float flick = .88 + .12 * sin(t * (2.0 + kk) + seed * 20.0);
            float2 ws = float2(.018 + .005 * hash11(seed + kk), .026);
            float d = sdBox(g, float2(wx, wy), ws);
            col = mix(col, float3(.04, .03, .03), cov(d, .004) * (1.0 - on));
            col = mix(col, glow * 2.6 * flick, cov(d, .004) * on);
            col += glow * exp(-max(d, 0.0) * 34.0) * .22 * on * flick;
        }
        if (B.z > .5 && B.z < 1.5) {          // the church: a tall tower, a spire and a round window
            float tower = sdBox(g, float2(cx + H.y * .55, gy - wallH * 2.8), float2(H.y * .34, wallH * 1.8));
            col = mix(col, wall * 1.1, cov(tower, .004));
            float spire = sdTri(g, float2(cx + H.y * .55, gy - wallH * 4.6 - .07), H.y * .42, .09);
            col = mix(col, float3(.07, .07, .11), cov(spire, .004));
            float rw = length(g - float2(cx + H.y * .55, gy - wallH * 3.6)) - .02;
            col = mix(col, glow * 3.0, cov(rw, .004));
            col += glow * exp(-max(rw, 0.0) * 30.0) * .3;
        }
        if (B.z > 1.5) {                       // cabin: a chimney with a thread of smoke
            float ch = sdBox(g, float2(cx + H.y * .5, gy - wallH * 2.0 - roofH - .02), float2(.018, .05));
            col = mix(col, float3(.08, .06, .06), cov(ch, .004));
            float2 sp = g - float2(cx + H.y * .5 + .025 * sin(g.y * 20.0 + t), 0);
            col += float3(.55, .55, .6) * smoothstep(.02, .0, abs(sp.x)) * smoothstep(gy - wallH * 2.0 - roofH - .07, gy - wallH * 2.0 - roofH - .3, g.y) * step(g.y, gy - wallH * 2.0 - roofH - .06) * .25;
        }
    }
    // nearer trees, in front of the buildings
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float side = (i % 2 == 0) ? -1.0 : 1.0;
        float x = side * (.55 + .12 * float(i / 2)) + (hash11(fi * 5.7) - .5) * .12 + spin * .22;
        col = pine(col, g, x, gyAt(x) + .045, 1.2 + .5 * hash11(fi * 2.1), pineDark, snowc, hor);
    }
    // a lamp post with its pool of light
    {
        float lx = -.12 + spin * .22;
        float pole = sdBox(g, float2(lx, gyAt(lx) - .08), float2(.004, .08));
        col = mix(col, float3(.03), cov(pole, .003));
        float2 lp = float2(lx, gyAt(lx) - .165);
        col += glow * 2.2 * smoothstep(.014, .006, length(g - lp));
        col += glow * exp(-length(g - lp) * 22.0) * .45;
    }
    // the snowy ground, warmed by the windows
    float gy0 = gyAt(g.x);
    float gm = smoothstep(gy0, gy0 + .012, g.y);
    float3 gs = mix(float3(.50, .58, .78), float3(.26, .32, .52), smoothstep(gy0, gy0 + .40, g.y)) * mix(float3(1.0), hor * 1.1 + .2, .25);
    gs *= .75 + .25 * smoothstep(-.8, .6, -g.x);
    float path = smoothstep(.07, .0, abs(g.x - (.05 + .25 * sin(g.y * 3.0 + .5))) * (1.0 + (g.y - gy0) * -1.0));
    gs = mix(gs, gs * 1.18 + glow * .04, path * .5);
    float pool = 0.0;
    for (int i = 0; i < 8; i++) { float4 H = U.houses[i]; if (H.y < .001) continue; pool += exp(-abs(g.x - (H.x + spin * .12)) * 5.5) * exp(-(g.y - gy0) * 3.0); }
    gs += glow * pool * .34;
    col = mix(col, gs, gm);
    // an atmospheric glow along the horizon
    col += hor * exp(-abs(g.y - .34) * 11.0) * .10;
    return col;
}

float3 roomBg(float2 p, constant GlobeU& U) {
    float2 size = U.view.xy; float t = U.view.z;
    float2 c = U.globe.xy; float R = U.globe.z;
    float tableY = c.y + R * 1.12;
    float3 col = mix(float3(.045, .030, .030), float3(.010, .008, .012), smoothstep(0.0, tableY, p.y));
    // a cool window upper left and a warm lamp upper right, both out of focus
    col += float3(.10, .15, .26) * exp(-length((p - float2(size.x * -.05, size.y * .08)) / (size.y * .16)) * 1.4) * .55;
    col += float3(.34, .18, .08) * exp(-length((p - float2(size.x * 1.0, size.y * .22)) / (size.y * .15)) * 1.5) * .45;
    // a string of fairy lights as soft discs
    for (int i = 0; i < 14; i++) {
        float fi = float(i);
        float2 lc = float2(size.x * (.04 + .92 * hash11(fi * 3.1)), size.y * (.05 + .12 * hash11(fi * 7.7)) + 14.0 * sin(fi * 1.3 + t * .3));
        float r = 7.0 + 19.0 * hash11(fi * 2.9);
        float3 lcol = mix(float3(1.0, .72, .38), float3(1.0, .50, .45), hash11(fi * 9.1));
        col += lcol * smoothstep(r, r * .55, distance(p, lc)) * (.18 + .12 * sin(t * .7 + fi)) ;
    }
    if (p.y > tableY) {
        // the polished table, with a warm reflection of the lit globe
        float k = (p.y - tableY) / (size.y - tableY);
        float3 wood = mix(float3(.14, .065, .03), float3(.04, .018, .01), smoothstep(0.0, 1.0, k)) * (.8 + .4 * fbm(float2(p.x * .03, p.y * .5)));
        col = wood;
        float2 rp = float2(p.x, 2.0 * tableY - p.y);
        float3 refl = innerScene((rp - c) / R * float2(1.0, 1.0) * .9, U, t) * .12;
        col += refl * smoothstep(.9, .0, length((rp - c) / R)) * (1.0 - k);
        col += float3(.7, .45, .25) * exp(-length((p - float2(c.x, tableY + R * .15)) / float2(R * 1.5, R * .5)) * 1.3) * .10;
    }
    return col;
}

fragment float4 globeBgFrag(VOut in [[stage_in]], constant GlobeU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z;
    float2 p = in.uv * size;
    float2 c = U.globe.xy; float R = U.globe.z;
    float3 col = roomBg(p, U);
    float2 g = (p - c) / R;
    float r = length(g);

    // the base: dark walnut with a brass collar and a gentle highlight
    float baseTop = c.y + R * .90;
    if (p.y > baseTop - 3.0 && p.y < c.y + R * 1.18) {
        float h = (p.y - baseTop) / (R * .28);
        float hw = R * (.70 + .34 * smoothstep(0.0, 1.0, h));
        float edge = 1.0 - smoothstep(hw - 1.5, hw, abs(p.x - c.x));
        float nx = (p.x - c.x) / hw;
        float3 wood = mix(float3(.30, .14, .06), float3(.08, .035, .018), smoothstep(0.0, 1.0, h)) * (.8 + .5 * fbm(float2(p.x * .07, p.y * .9)));
        wood *= .45 + .65 * smoothstep(1.0, -.5, nx);
        float collar = smoothstep(.16, .0, abs(h - .08));
        float3 brass = float3(.80, .56, .20) * (.45 + 1.0 * pow(max(1.0 - abs(nx + .38), 0.0), 3.0));
        float3 bc = mix(wood, brass, collar);
        bc += float3(1.0, .9, .7) * smoothstep(.04, .0, abs(h - .09 - .0)) * pow(max(1.0 - abs(nx + .38), 0.0), 6.0) * .5;
        col = mix(col, bc, edge);
    }
    if (r < 1.0) {
        float3 inner = innerScene(g * (1.0 - .14 * r * r) * 1.06, U, t);
        // the glass is thick near the rim: the room behind it appears upside down and squeezed
        float2 ref = c + (p - c) * -.58;
        float3 refr = roomBg(ref, U) * 1.7;
        float rim = smoothstep(.72, 1.0, r);
        inner = mix(inner, refr + inner * .3, rim * .8);
        // a hard shake turns the whole globe white with snow
        float fogN = .7 + .3 * fbm(g * 6.0 + t * .4);
        float3 fogc = mix(float3(.80, .86, .98), U.tone.rgb * .9 + .2, .25);
        inner = mix(inner, fogc * (.55 + .45 * smoothstep(1.0, -.5, g.x)), clamp(U.mood.x, 0.0, .9) * fogN);
        inner *= 1.0 - .30 * rim;
        col = mix(col, inner, smoothstep(1.0, .987, r));
    }
    return float4(col, 1.0);
}

// glass: window reflections, a fresnel rim with a little dispersion, and a bright caustic below
fragment float4 globeGlassFrag(VOut in [[stage_in]], constant GlobeU& U [[buffer(0)]]) {
    float2 p = in.uv * U.view.xy;
    float2 c = U.globe.xy; float R = U.globe.z;
    float2 g = (p - c) / R;
    float r = length(g);
    float3 col = float3(0);
    float inside = step(r, 1.0);
    float fres = pow(smoothstep(.62, 1.0, r), 2.6);
    col += float3(.55, .70, 1.0) * fres * .10 * inside;
    col += float3(1.0, .55, .45) * smoothstep(.012, .0, abs(r - .985)) * .14 + float3(.45, .6, 1.0) * smoothstep(.012, .0, abs(r - .996)) * .20;
    col += float3(.95, .97, 1.0) * smoothstep(.010, .0, abs(r - .965)) * .15;
    // two rectangular window panes reflected on the upper left, with a mullion
    float2 q = (g - float2(-.40, -.46)) / float2(.24, .16);
    float pane = smoothstep(1.0, .86, max(abs(q.x), abs(q.y))) * (1.0 - smoothstep(.0, .06, abs(q.x))) ;
    pane *= 1.0 - .8 * smoothstep(.06, .0, abs(q.y));
    col += float3(1.0, .98, .95) * pane * (1.0 - smoothstep(.2, .95, r)) * .55 * inside;
    // a thin curved streak on the left and a small spark on the right
    float2 sp = g - float2(-.70, -.10);
    col += float3(.9, .95, 1.0) * smoothstep(.020, .0, abs(sp.x * .95 + sp.y * sp.y * .6)) * smoothstep(.40, .0, abs(sp.y)) * .45 * inside;
    col += float3(1.0, .96, .9) * exp(-length(g - float2(.62, -.50)) * 26.0) * .55 * inside;
    // warm light gathering where the globe meets the base
    col += U.tone.rgb * exp(-pow(length(g - float2(.05, .80)) / .24, 2.0)) * smoothstep(1.0, .8, r) * step(.45, g.y) * .26;
    return float4(col, 1.0);
}
"""

@MainActor
final class SnowGlobeView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let glassPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings

    private struct Flake { var x: Float, y: Float, vx: Float = 0, vy: Float = 0, z: Float, resting: Bool, ph: Float }
    private var flakes: [Flake] = []
    private struct House { var x: Float, hw: Float, wall: Float, roof: Float, windows: Float, seed: Float, type: Float }
    private var houses: [House] = []
    private var size = CGSize.zero
    private var time: Float = 0
    private var agitation: Float = 0
    private var shakeOff = SIMD2<Float>(0, 0), shakeVel = SIMD2<Float>(0, 0)
    private var spin: Float = 0, spinVel: Float = 0
    private var tilt: Float = 0
    private var lastPointer: CGPoint?
    private var down = false, inside = false
    private var lastEvent: TimeInterval = 0
    private var noteTimer: Float = 0
    private var notes: [Float] = []
    private var jingleAccum: Float = 0
    private var wasAgitated = false

    // options
    private var scene = "village", timeOfDay = "dusk", glow = "warm", snow = "normal", settle = "slow", music = "lullaby"
    private var volume: Float = 1
    private var builtKey = ""

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("snowglobe2", source: snowSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "globeBgFrag", format: .rgba16Float)
        glassPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "globeGlassFrag", format: .rgba16Float, blend: true)
        batch = GlowBatch(capacity: 2400, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var globeR: Float { min(Float(size.width) * 0.43, Float(size.height) * 0.22) }
    private var globeC: SIMD2<Float> { SIMD2(Float(size.width) / 2, Float(size.height) * 0.45) }
    private func groundY(_ x: Float) -> Float { 0.55 + 0.03 * sinf(x * 3.1 + 0.6) + 0.018 * sinf(x * 7.3) }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        scene = o.string("scene", "village"); timeOfDay = o.string("time", "dusk"); glow = o.string("glow", "warm")
        snow = o.string("snow", "normal"); settle = o.string("settle", "slow"); music = o.string("music", "lullaby")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let key = "\(scene)-\(snow)"
        if key != builtKey { builtKey = key; buildScene(); spawnFlakes(); return true }
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        buildScene(); spawnFlakes()
    }

    private func buildScene() {
        if scene == "forest" {
            houses = [House(x: 0.04, hw: 0.17, wall: 0.075, roof: 0.11, windows: 2, seed: 3.3, type: 2)]
        } else {
            houses = [House(x: -0.66, hw: 0.10, wall: 0.060, roof: 0.075, windows: 2, seed: 1.1, type: 0),
                      House(x: -0.40, hw: 0.12, wall: 0.075, roof: 0.09, windows: 3, seed: 2.7, type: 0),
                      House(x: -0.13, hw: 0.115, wall: 0.085, roof: 0.10, windows: 3, seed: 4.2, type: 1),
                      House(x: 0.15, hw: 0.10, wall: 0.060, roof: 0.075, windows: 2, seed: 5.9, type: 0),
                      House(x: 0.40, hw: 0.12, wall: 0.07, roof: 0.085, windows: 3, seed: 7.4, type: 0),
                      House(x: 0.66, hw: 0.09, wall: 0.055, roof: 0.07, windows: 2, seed: 9.1, type: 0)]
        }
    }

    /// The highest point snow can land on at this x (ground, or the nearest roof).
    private func surfaceY(_ x: Float) -> Float {
        var y = groundY(x)
        for h in houses {
            let cx = h.x + spin * 0.12
            let d = abs(x - cx)
            if d < h.hw * 1.15 {
                let gy = groundY(cx)
                let apex = gy - h.wall * 1.25 * 2 - h.roof * 1.25 * 2
                let eave = gy - h.wall * 1.25 * 2
                let t = d / (h.hw * 1.15)
                y = min(y, apex + (eave - apex) * t)
            }
        }
        return y
    }

    private func spawnFlakes() {
        guard size.width > 10 else { return }
        let n = ["light": 380, "normal": 720, "blizzard": 1200][snow] ?? 720
        let R = globeR
        flakes = (0..<n).map { _ in
            let x = Float.random(in: -0.82...0.82)
            return Flake(x: x * R, y: (groundY(x) + Float.random(in: 0.0...0.05)) * R, z: Float.random(in: 0.25...1.0), resting: true, ph: .random(in: 0..<6.28))
        }
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); down = false; inside = false; lastPointer = nil }

    func pointer(_ e: PointerEvent) {
        lastEvent = e.timestamp
        let C = globeC
        switch e.phase {
        case .exited: inside = false; down = false; lastPointer = nil
        case .down:
            down = true; inside = true; lastPointer = e.location
            // a tap on the glass: a small puff of snow near the finger, a faint tick
            let lx = (Float(e.location.x) - C.x) / globeR, ly = (Float(e.location.y) - C.y) / globeR
            let strength = 0.5 + Float(e.pressure) * 0.9
            for i in flakes.indices where hypotf(flakes[i].x / globeR - lx, flakes[i].y / globeR - ly) < 0.32 * strength {
                flakes[i].resting = false; flakes[i].vy = -Float.random(in: 20...80) * strength; flakes[i].vx = Float.random(in: -40...40)
            }
            agitation = min(1.5, agitation + 0.12 * strength)
            Synth.shared.grain(freq: 5200, q: 3, gain: 0.03 * strength, dur: 0.08, send: 0.5, pan: 0, click: 0.5)
            Haptics.shared.play(.levelChange)
        case .up: down = false; lastPointer = nil
        default:
            inside = true
            if down, let l = lastPointer {
                let dx = Float(e.location.x - l.x), dy = Float(e.location.y - l.y)
                // a slow drag spins the globe's world and tips it; a sharp drag shakes it
                spinVel += dx * 0.0016
                shakeOff += SIMD2(dx, dy) * 0.55
                tilt = max(-0.7, min(0.7, (Float(e.location.x) - C.x) / globeR * 0.5))
                lastPointer = e.location
            }
        }
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.3, down: true, path: { t in CGPoint(x: w * (0.5 + 0.22 * sin(t * 24)), y: h * (0.45 + 0.05 * sin(t * 17))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func palette() -> SIMD3<Float> {
        switch glow { case "cool": return SIMD3(0.55, 0.80, 1.0); case "white": return SIMD3(1.0, 0.93, 0.82); default: return SIMD3(1.0, 0.68, 0.28) }
    }

    private var tunes: [String: [Float]] {
        let c: Float = 523.25, d: Float = 587.33, e: Float = 659.25, f: Float = 698.46, g: Float = 783.99, a: Float = 880, b: Float = 987.77, c2: Float = 1046.5
        return ["lullaby": [e, e, g, e, e, g, e, g, c2, b, a, a, g, d, e, f, d],
                "carol": [g, a, g, e, g, a, g, e, c2, c2, b, a, a, g, a, g, e],
                "waltz": [c, e, g, g, e, g, c, e, g, a, f, a, g, e, d, c]]
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        let R = globeR, C = globeC
        let tau: Float = settle == "quick" ? 2.5 : 5.5
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.5 : 1

        // the globe's own wobble and the world's spin, both with inertia
        let accel = -shakeOff * 260 - shakeVel * 14
        shakeVel += accel * fdt
        let prevOff = shakeOff
        shakeOff += shakeVel * fdt
        shakeOff.x = max(-44, min(44, shakeOff.x)); shakeOff.y = max(-44, min(44, shakeOff.y))
        let jerk = (shakeOff - prevOff) / max(fdt, 0.001)
        let jerkMag = simd_length(jerk)
        agitation = min(1.6, agitation + jerkMag * 0.00085 * fdt * 60)
        agitation *= expf(-fdt / tau)
        spin += spinVel; spinVel *= expf(-fdt * 1.6)
        spin = max(-3, min(3, spin)); spin *= expf(-fdt * 0.15)
        if !down { tilt *= expf(-fdt * 2.5) }

        let fall: Float = snow == "blizzard" ? 34 : 26
        let bigFlake = snow == "blizzard"
        for i in flakes.indices {
            var f = flakes[i]
            let gx = f.x / R, gy = f.y / R
            if f.resting {
                // disturbed flakes lift off the ground and roofs
                if agitation > 0.10 && Float.random(in: 0...1) < fdt * agitation * 16 { f.resting = false; f.vy = -Float.random(in: 30...100) * min(1, agitation); f.vx = Float.random(in: -30...30) }
                flakes[i] = f; continue
            }
            let sw = SandField.vnoise(gx * 3 + time * 0.5, gy * 3) - 0.5, sw2 = SandField.vnoise(gx * 3 + 9, gy * 3 - time * 0.4) - 0.5
            let drift = sinf(time * 0.7 + f.ph) * 3 + tilt * 40 * f.z
            f.vx += (sw * 420 * agitation * calm - jerk.x * 0.002 - f.vx * 1.3 + drift) * fdt
            f.vy += (sw2 * 420 * agitation * calm + fall * (0.55 + 0.6 * f.z) - jerk.y * 0.002 - f.vy * 1.3) * fdt
            f.x += f.vx * fdt; f.y += f.vy * fdt
            let d = hypotf(f.x, f.y)
            if d > R * 0.96 { let k = R * 0.96 / d; f.x *= k; f.y *= k; f.vx *= -0.3; f.vy *= -0.3 }
            let sy = surfaceY(f.x / R) * R
            if f.y > sy { f.y = sy + Float.random(in: 0...R * 0.012); f.resting = true; f.vx = 0; f.vy = 0 }
            flakes[i] = f
        }

        // sound: glass jingles when shaken, a hush when the snow is thick, then a music-box tune as it settles
        let s = Synth.shared
        jingleAccum += jerkMag * fdt * 0.012
        while jingleAccum >= 1 { jingleAccum -= 1; s.grain(freq: Float.random(in: 3800...9500), q: Float.random(in: 2...6), gain: Float.random(in: 0.015...0.04) * min(1, agitation + 0.3), dur: Float.random(in: 0.08...0.25), send: 0.6, pan: Float.random(in: -0.4...0.4), click: 0.3); Haptics.shared.play(.generic) }
        if jingleAccum > 3 { jingleAccum = 0 }
        s.bed(0, gain: min(0.04, agitation * 0.03), cutoff: 2600, q: 0.5, type: 2, send: 0.4)
        s.bed(1, gain: min(0.03, agitation * 0.02), cutoff: 600 + 400 * agitation, q: 0.4, type: 1, send: 0.3)
        if agitation > 0.5 { wasAgitated = true }
        if wasAgitated && agitation < 0.3 && music != "off" { notes = tunes[music] ?? []; wasAgitated = false; noteTimer = 0.5 }
        if !notes.isEmpty { noteTimer -= fdt; if noteTimer <= 0 { let n = notes.removeFirst(); noteTimer = Float.random(in: 0.5...0.7)
            s.partials(freq: n, gain: 0.03, decay: 1.5, send: 0.8, pan: Float.random(in: -0.3...0.3), set: 3) } }
        if music == "off" { notes.removeAll() }

        // instances: flakes sorted by depth, with glints and bokeh on the near ones
        let tone = palette()
        let c = C + shakeOff
        batch.reset()
        let flakeCol = SIMD4<Float>(0.92, 0.96, 1.0, 1)
        for f in flakes {
            let X = c.x + f.x, Y = c.y + f.y
            let near = f.z > 0.82
            var r = (bigFlake ? 2.6 : 1.7) * (0.55 + 0.85 * f.z)
            if near { r *= 1.8 }
            let glint = powf(max(0, sinf(time * 5 + f.ph * 3)), 24) * (f.resting ? 0.4 : 1.2)
            let base: Float = (f.resting ? 0.28 : 0.85) * (0.5 + 0.7 * f.z) * (near ? 0.55 : 1)
            batch.add(GlowInst(pos: SIMD2(X, Y), radius: r * 1.5, intensity: base + glint, color: flakeCol, param: SIMD4(1, near ? 1.0 : 0.7, 0, 0)))
            if glint > 0.4 { batch.add(GlowInst(pos: SIMD2(X, Y), radius: r * 4, intensity: glint * 0.5, color: SIMD4(1, 1, 1, 1), param: SIMD4(0, 2.5, 0, 0))) }
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 5 + 16)
        let tod = ["dusk": 0, "night": 1, "dawn": 2][timeOfDay] ?? 0
        u[0] = SIMD4(Float(size.width), Float(size.height), time, agitation)
        u[1] = SIMD4(c.x, c.y, R, spin)
        u[2] = SIMD4(scene == "forest" ? 1 : 0, Float(tod), tilt, 0)
        u[3] = SIMD4(tone, 1)
        u[4] = SIMD4(min(1, max(0, (agitation - 0.8) * 1.0)), 0, 0, 0)
        for (i, h) in houses.prefix(8).enumerated() {
            u[5 + i] = SIMD4(h.x, h.hw, h.wall, h.roof)
            u[13 + i] = SIMD4(h.windows, h.seed, h.type, 0)
        }
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.setRenderPipelineState(glassPSO)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        bloom.strength = SIMD4(0.16, 0.28, 0.82, 0.55)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
