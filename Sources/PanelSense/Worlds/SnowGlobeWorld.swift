import AppKit
import Metal
import simd
import QuartzCore

private let snowSrc = MetalCore.common + GlowShaders.source + """
struct GlobeU { float4 view; float4 globe; float4 style; float4 tone; };   // globe: cx, cy, R, shakeTilt ; style: scene, flakeSize, 0, 0

float sdTri(float2 p, float2 c, float w, float h) {          // upward triangle, apex at the top
    float2 q = p - c;
    float k = clamp((q.y + h) / (2.0 * h), 0.0, 1.0);
    return max(abs(q.x) - w * k, max(q.y - h, -h - q.y)) ;
}
float sdBox(float2 p, float2 c, float2 hs) { float2 d = abs(p - c) - hs; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0); }

// the little world inside the glass, in globe-local units where R = 1
float3 innerScene(float2 g, int scene, float3 lightCol, float t) {
    float3 sky = mix(float3(.05, .07, .16), float3(.20, .27, .42), smoothstep(-.9, .5, g.y));
    // stars and a faint moon glow
    float st = step(.992, hash21(floor(g * 70.0))) * (.6 + .4 * sin(t * 2.0 + hash21(floor(g * 70.0)) * 9.0));
    sky += float3(.8, .85, 1.0) * st * smoothstep(.1, -.6, g.y) * .7;
    sky += float3(.25, .3, .45) * exp(-length(g - float2(-.45, -.5)) * 3.5) * .35;
    float3 col = sky;
    // rolling snow ground
    float ground = .36 + .05 * sin(g.x * 3.0 + .6) + .03 * sin(g.x * 7.0);
    float gmask = smoothstep(ground, ground + .012, g.y);
    float3 snow = mix(float3(.62, .70, .86), float3(.26, .34, .55), smoothstep(ground, ground + .5, g.y));
    // a warm pool of window light on the snow
    float2 win = scene == 0 ? float2(.02, .21) : float2(0.0, .02);
    snow += lightCol * exp(-length((g - float2(win.x + .12, ground + .02)) * float2(1.0, 2.5)) * 3.2) * .55;
    col = mix(col, snow, gmask);
    float3 dark = float3(.035, .05, .07);
    if (scene == 0) {
        // a cabin: walls, roof, a glowing window, and a chimney
        float body = sdBox(g, float2(.02, .24), float2(.20, .12));
        float roof = sdTri(g, float2(.02, .09), .27, .11);
        float chim = sdBox(g, float2(.16, .05), float2(.03, .07));
        col = mix(col, float3(.18, .11, .08) * (.6 + .4 * smoothstep(-.1, .3, g.y)), 1.0 - smoothstep(0.0, .006, body));
        col = mix(col, float3(.85, .88, .95), 1.0 - smoothstep(0.0, .006, roof));       // snow on the roof
        col = mix(col, dark, 1.0 - smoothstep(0.0, .006, chim));
        float win = sdBox(g, float2(-.02, .25), float2(.055, .045));
        col = mix(col, lightCol * 1.9, 1.0 - smoothstep(0.0, .008, win));
        float door = sdBox(g, float2(.10, .30), float2(.03, .06));
        col = mix(col, float3(.09, .05, .03), 1.0 - smoothstep(0.0, .006, door));
        col += lightCol * exp(-length(g - float2(-.02, .25)) * 7.0) * .45;
    }
    // pines
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float2 base = scene == 0 ? float2(-.52 + fi * .17 + (i > 1 ? .72 : 0.0), ground + .04 + .02 * hash11(fi)) : float2(-.30 + fi * .2, ground + .06);
        float s = scene == 0 ? .75 + .4 * hash11(fi * 7.0) : 1.35 + .3 * hash11(fi * 7.0);
        float tree = 1e9;
        for (int k = 0; k < 3; k++) { float kk = float(k); tree = min(tree, sdTri(g, base + float2(0, -.06 * s - kk * .07 * s), (.11 - kk * .02) * s, .06 * s)); }
        float lit = smoothstep(-.1, .15, g.x - base.x);
        col = mix(col, mix(float3(.03, .09, .08), float3(.10, .18, .16), 1.0 - lit), 1.0 - smoothstep(0.0, .006, tree));
        col = mix(col, float3(.82, .88, .96), (1.0 - smoothstep(0.0, .006, tree)) * smoothstep(.0, .8, fract(g.y * 9.0)) * .35);
    }
    if (scene == 1) {
        // a tree strung with warm lights
        for (int i = 0; i < 12; i++) {
            float fi = float(i);
            float2 lp = float2(0.0 + .09 * sin(fi * 2.3) * (1.0 - fi / 14.0), ground - .02 - fi * .035);
            col += lightCol * smoothstep(.014, .0, length(g - lp)) * (1.2 + .5 * sin(t * 2.0 + fi));
            col += lightCol * exp(-length(g - lp) * 40.0) * .35;
        }
    }
    return col;
}

fragment float4 globeBgFrag(VOut in [[stage_in]], constant GlobeU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z;
    float2 p = in.uv * size;
    float2 c = U.globe.xy; float R = U.globe.z;
    int scene = int(U.style.x + .5);
    float3 lightCol = U.tone.rgb;
    // the room: a dim backdrop lit by the globe itself
    float3 col = mix(float3(.022, .02, .028), float3(.008, .007, .012), in.uv.y);
    col += lightCol * exp(-length((p - c) / R) * 1.3) * .035;
    float2 g = (p - c) / R;
    float r = length(g);

    // wooden base and brass collar
    float baseTop = c.y + R * .90;
    if (p.y > baseTop - 4.0) {
        float hw = R * (.74 + .36 * smoothstep(baseTop, baseTop + R * .3, p.y));
        float edge = 1.0 - smoothstep(hw - 2.0, hw, abs(p.x - c.x));
        float nx = (p.x - c.x) / hw;
        float h = (p.y - baseTop) / (R * .42);
        float3 wood = mix(float3(.34, .16, .07), float3(.10, .045, .02), smoothstep(0.0, 1.0, h)) * 1.4;
        wood *= .8 + .4 * fbm(float2(p.x * .08, p.y * .8)) ;
        wood *= .55 + .45 * smoothstep(1.0, -.3, nx);
        float3 brass = float3(.62, .44, .16) * (.5 + .9 * pow(max(1.0 - abs(nx + .35), 0.0), 3.0) + .2 * (1.0 - h));
        float collar = smoothstep(.10, .0, abs(h - .0));
        float3 bcol = mix(wood, brass, smoothstep(.12, .0, h) * .9 + collar * .3);
        col = mix(col, bcol, edge * smoothstep(1.2, .0, h));
        col += lightCol * exp(-length((p - c) / R) * 1.4) * .04 * edge;
    }
    // a soft reflection of the globe on the surface below
    if (p.y > c.y + R * 1.25) col += lightCol * exp(-length((p - float2(c.x, c.y + R * 2.5)) / R) * 1.6) * .05;

    if (r < 1.0) {
        // magnify and slightly refract the world inside; stronger toward the rim
        float2 gi = g * (1.0 - .18 * r * r) * 1.08 + float2(0.0, .02);
        float3 inner = innerScene(gi, scene, lightCol, t);
        float rim = smoothstep(.55, 1.0, r);
        inner *= 1.0 - .55 * rim;
        col = mix(col, inner, smoothstep(1.0, .985, r));
    }
    return float4(col, 1.0);
}

// glass: highlights, fresnel rim and a bright caustic below, added over the flakes
fragment float4 globeGlassFrag(VOut in [[stage_in]], constant GlobeU& U [[buffer(0)]]) {
    float2 p = in.uv * U.view.xy;
    float2 c = U.globe.xy; float R = U.globe.z;
    float2 g = (p - c) / R;
    float r = length(g);
    float3 col = float3(0);
    float rimW = smoothstep(.80, 1.0, r) * (1.0 - smoothstep(1.0, 1.012, r));
    col += float3(.5, .6, .8) * rimW * .35;
    col += float3(.9, .95, 1.0) * smoothstep(.012, .0, abs(r - .992)) * .35;
    // soft window reflection in the upper left and a long thin streak
    float2 hp = (g - float2(-.42, -.50)) / float2(.20, .12);
    col += float3(1) * smoothstep(1.0, .0, length(hp)) * (1.0 - smoothstep(.2, 1.0, r)) * .55 * step(r, 1.0);
    float2 sp = g - float2(-.66, -.18);
    col += float3(.9, .95, 1.0) * smoothstep(.022, .0, abs(sp.x * .9 + sp.y * .35 + .0)) * smoothstep(.45, .0, abs(sp.y)) * .35 * step(r, 1.0);
    // warm caustic where light exits through the glass at the bottom
    float cb = exp(-pow((length(g - float2(.12, .78)) - .0) / .22, 2.0)) * smoothstep(1.0, .8, r) * step(.5, g.y);
    col += U.tone.rgb * cb * .22;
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
    private var size = CGSize.zero
    private var time: Float = 0
    private var agitation: Float = 0
    private var shakeOff = SIMD2<Float>(0, 0), shakeVel = SIMD2<Float>(0, 0)
    private var lastPointer: CGPoint?
    private var lastPV = SIMD2<Float>(0, 0)
    private var down = false, inside = false
    private var lastEvent: TimeInterval = 0
    private var noteTimer: Float = 0
    private var notesLeft = 0
    private var jingleAccum: Float = 0
    private var wasAgitated = false

    // options
    private var scene = "cabin", flakeSize = "fine", settle = "slow", glow = "warm", music = true
    private var volume: Float = 1
    private var builtFlakes = ""

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("snowglobe", source: snowSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "globeBgFrag", format: .rgba16Float)
        glassPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "globeGlassFrag", format: .rgba16Float, blend: true)
        batch = GlowBatch(capacity: 1400, library: lib)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var globeR: Float { min(Float(size.width) * 0.42, Float(size.height) * 0.22) }
    private var globeC: SIMD2<Float> { SIMD2(Float(size.width) / 2, Float(size.height) * 0.46) }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        scene = o.string("scene", "cabin"); flakeSize = o.string("flakes", "fine"); settle = o.string("settle", "slow")
        glow = o.string("glow", "warm"); music = o.string("music", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        var rebuilt = false
        if flakeSize != builtFlakes { builtFlakes = flakeSize; spawnFlakes(); rebuilt = true }
        return rebuilt
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        spawnFlakes()
    }

    /// Flakes start settled on the snowy ground inside the globe.
    private func spawnFlakes() {
        guard size.width > 10 else { return }
        let n = flakeSize == "large" ? 260 : 520
        let R = globeR
        flakes = (0..<n).map { _ in
            let x = Float.random(in: -0.8...0.8)
            let g = groundY(x)
            return Flake(x: x * R, y: (g + Float.random(in: 0.0...0.06)) * R, z: Float.random(in: 0.5...1.0), resting: true, ph: .random(in: 0..<6.28))
        }
    }
    private func groundY(_ x: Float) -> Float { 0.36 + 0.05 * sinf(x * 3.0 + 0.6) + 0.03 * sinf(x * 7.0) }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); down = false; inside = false; lastPointer = nil }

    func pointer(_ e: PointerEvent) {
        lastEvent = e.timestamp
        switch e.phase {
        case .exited: inside = false; down = false; lastPointer = nil
        case .down: down = true; inside = true; lastPointer = e.location
        case .up: down = false; lastPointer = nil
        default:
            inside = true
            if down, let l = lastPointer {
                // dragging shakes the globe: its offset follows the hand and the flakes feel the jerk
                shakeOff += SIMD2(Float(e.location.x - l.x), Float(e.location.y - l.y)) * 0.55
                lastPV = SIMD2(Float(e.velocity.dx), Float(e.velocity.dy))
            }
            if down { lastPointer = e.location }
        }
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.2, down: true, path: { t in CGPoint(x: w * (0.5 + 0.22 * sin(t * 22)), y: h * (0.46 + 0.05 * sin(t * 15))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func palette() -> SIMD3<Float> { glow == "cool" ? SIMD3(0.55, 0.80, 1.0) : SIMD3(1.0, 0.72, 0.34) }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, size.width > 10, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        let R = globeR, C = globeC
        let tau: Float = settle == "quick" ? 3.0 : 8.0

        // the globe's own wobble: a spring pulled toward the hand, then released
        let accel = -shakeOff * 260 - shakeVel * 14
        shakeVel += accel * fdt
        let prevOff = shakeOff
        shakeOff += shakeVel * fdt
        shakeOff.x = max(-40, min(40, shakeOff.x)); shakeOff.y = max(-40, min(40, shakeOff.y))
        let jerk = (shakeOff - prevOff) / max(fdt, 0.001) - (SIMD2<Float>(0, 0))   // velocity of the globe
        let jerkMag = simd_length(jerk)
        agitation = min(1.5, agitation + jerkMag * 0.0009 * fdt * 60)
        agitation *= expf(-fdt / tau)
        let calm: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.5 : 1

        let fall: Float = flakeSize == "large" ? 42 : 26
        let size_ = (flakeSize == "large" ? 3.4 : 1.9)
        for i in flakes.indices {
            var f = flakes[i]
            let gx = f.x / R, gy = f.y / R
            if f.resting {
                // disturbed flakes lift off the ground
                if agitation > 0.12 && Float.random(in: 0...1) < fdt * agitation * 14 { f.resting = false; f.vy = -Float.random(in: 30...90) * agitation }
                flakes[i] = f; continue
            }
            // flakes drift with a swirling field scaled by how recently the globe was shaken, and are thrown by its motion
            let sw = SandField.vnoise(gx * 3 + time * 0.5, gy * 3) - 0.5, sw2 = SandField.vnoise(gx * 3 + 9, gy * 3 - time * 0.4) - 0.5
            f.vx += (sw * 380 * agitation * calm - jerk.x * 0.5 * (agitation > 0.05 ? 1 : 0) * 0.04 - f.vx * 1.4) * fdt + sinf(time * 0.7 + f.ph) * 3 * fdt
            f.vy += (sw2 * 380 * agitation * calm + fall * 0.8 - jerk.y * 0.02 - f.vy * 1.4) * fdt
            f.x += f.vx * fdt; f.y += f.vy * fdt
            // the glass wall
            let d = hypotf(f.x, f.y)
            if d > R * 0.96 { let k = R * 0.96 / d; f.x *= k; f.y *= k; f.vx *= -0.3; f.vy *= -0.3 }
            // landing on the snow
            let gnd = groundY(f.x / R) * R
            if f.y > gnd { f.y = gnd + Float.random(in: 0...R * 0.05); f.resting = true; f.vx = 0; f.vy = 0 }
            flakes[i] = f
        }
        _ = size_

        // sound
        let s = Synth.shared
        jingleAccum += jerkMag * fdt * 0.012
        while jingleAccum >= 1 { jingleAccum -= 1; s.grain(freq: Float.random(in: 3800...9500), q: Float.random(in: 2...6), gain: Float.random(in: 0.015...0.04) * min(1, agitation + 0.3), dur: Float.random(in: 0.08...0.25), send: 0.6, pan: Float.random(in: -0.4...0.4), click: 0.3); Haptics.shared.play(.generic) }
        if jingleAccum > 3 { jingleAccum = 0 }
        s.bed(0, gain: min(0.03, agitation * 0.02), cutoff: 2600, q: 0.5, type: 2, send: 0.4)
        // a few music-box notes as it settles
        if agitation > 0.5 { wasAgitated = true }
        if wasAgitated && agitation < 0.3 && music { notesLeft = 7; wasAgitated = false; noteTimer = 0.4 }
        if notesLeft > 0 { noteTimer -= fdt; if noteTimer <= 0 { notesLeft -= 1; noteTimer = Float.random(in: 0.55...0.95)
            let scale: [Float] = [523.25, 587.33, 659.25, 783.99, 880, 1046.5, 783.99, 659.25]
            s.partials(freq: scale[Int.random(in: 0..<scale.count)], gain: 0.028, decay: 1.4, send: 0.8, pan: Float.random(in: -0.3...0.3), set: 3) } }
        if !music { notesLeft = 0 }

        // instances
        let tone = palette()
        let c = C + shakeOff
        batch.reset()
        let flakeCol = SIMD4<Float>(0.92, 0.96, 1.0, 1)
        for f in flakes {
            let X = c.x + f.x, Y = c.y + f.y
            let r = (flakeSize == "large" ? 2.6 : 1.5) * (0.7 + 0.5 * f.z)
            let tw = 0.8 + 0.2 * sinf(time * 3 + f.ph)
            batch.add(GlowInst(pos: SIMD2(X, Y), radius: r * 1.6, intensity: (f.resting ? 0.55 : 0.95) * tw, color: flakeCol, param: SIMD4(1, 0.8, 0, 0)))
        }
        var u = [SIMD4<Float>](repeating: .zero, count: 4)
        u[0] = SIMD4(Float(size.width), Float(size.height), time, 0)
        u[1] = SIMD4(c.x, c.y, R, 0)
        u[2] = SIMD4(scene == "pine" ? 1 : 0, 0, 0, 0)
        u[3] = SIMD4(tone, 1)
        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: 64, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        batch.encode(enc, view: SIMD2(Float(size.width), Float(size.height)))
        enc.setRenderPipelineState(glassPSO)
        enc.setFragmentBytes(&u, length: 64, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        bloom.strength = SIMD4(0.22, 0.4, 0.9, 0.55)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }
}
