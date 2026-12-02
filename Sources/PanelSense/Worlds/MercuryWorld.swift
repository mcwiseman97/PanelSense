import AppKit
import Metal
import simd
import QuartzCore

private let mercurySrc = MetalCore.common + """
struct MercU { float4 view; float4 tone; float4 beads[40]; float4 aux[40]; float4 rip[4]; float4 misc; };   // misc.x: bead count, y: tray style

float3 studio(float3 R, float3 tint) {
    // a photographic studio seen in a mirror: a gridded ceiling softbox, a deep dark room, strip lights at the horizon, a warm bounce card
    float elev = clamp(R.z, -1.0, 1.0);
    float az = atan2(R.y, R.x);
    float3 c = mix(float3(.20, .21, .25), float3(.62, .65, .72), smoothstep(.15, .95, elev));
    float2 q = R.xy / max(R.z, .12);
    float2 w = abs(q - float2(-.22, .12));
    float box = smoothstep(1.35, 1.12, max(w.x * .85, w.y)) * smoothstep(.12, .45, R.z);
    float2 g = abs(fract(q * 1.1 + .5) - .5);
    float bars = smoothstep(.055, .02, min(g.x, g.y));
    c += float3(1.7, 1.72, 1.8) * box * (1.0 - .8 * bars);
    c += float3(.10, .15, .26) * smoothstep(.1, .7, elev) * (1.0 - box) * .8;                   // cool ambient sky
    float horizon = smoothstep(.34, .02, elev) * smoothstep(-.15, .04, elev);
    float boxA = smoothstep(.55, .08, abs(az + 2.3)) * 3.4;                                 // big soft box, upper left
    float boxB = smoothstep(.20, .03, abs(az - .45)) * 2.4;                                 // tall strip, right
    float boxC = smoothstep(.35, .05, abs(az + .55)) * .9;
    c += float3(1.0, .96, .9) * horizon * (boxA + boxC) + float3(.85, .93, 1.0) * horizon * boxB;
    c += float3(.9, .45, .20) * smoothstep(.45, .0, abs(az - 2.5)) * smoothstep(.45, .1, elev) * smoothstep(-.1, .1, elev) * .8;   // a warm bounce card
    c += float3(.10, .105, .12) * smoothstep(.0, -1.0, elev);
    return c * tint;
}

fragment float4 mercuryFrag(VOut in [[stage_in]], constant MercU& U [[buffer(0)]]) {
    float2 size = U.view.xy; float t = U.view.z;
    float2 p = in.uv * size;
    int n = int(U.misc.x + .5);
    // the tray: a dark, faintly glossy surface with a soft vignette
    float3 tray = mix(float3(.075, .08, .09), float3(.02, .022, .027), smoothstep(.1, .9, length((in.uv - .5) * float2(1.3, 1.0))));
    tray *= .8 + .4 * fbm(p * .02);
    tray += float3(.02, .022, .028) * smoothstep(.6, .0, length(in.uv - float2(.3, .2)));
    float3 col = tray;
    // ripples that run out across the tray when two drops snap together
    for (int k = 0; k < 4; k++) {
        float4 rp = U.rip[k];
        if (rp.w <= 0.0) continue;
        float dd = length(p - rp.xy), R = rp.z * 260.0;
        float ring = exp(-pow((dd - R) / 6.0, 2.0)) * rp.w;
        col += float3(.15, .16, .20) * ring * (1.0 - rp.z);
    }

    // the beads as a metaball field
    float F = 0.0; float2 grad = float2(0); float Rw = 0.0;
    float Fs = 0.0;
    for (int i = 0; i < 40; i++) {
        if (i >= n) break;
        float4 b = U.beads[i];
        float4 ax = U.aux[i];
        float2 d = p - b.xy;
        float d2 = dot(d, d) + 1.0;
        float wobR = b.z * (1.0 + b.w * cos(2.0 * atan2(d.y, d.x) - ax.y * t + ax.x));
        float r2 = wobR * wobR;
        F += r2 / d2;
        Rw += wobR * (r2 / d2);
        grad += -2.0 * r2 * d / (d2 * d2);
        float2 ds = p - (b.xy + float2(7.0, 10.0));
        Fs += r2 * 1.2 / (dot(ds, ds) + 40.0);
    }
    col *= 1.0 - .55 * smoothstep(.2, 1.0, Fs) * (1.0 - smoothstep(.95, 1.05, F));
    float cover = smoothstep(.97, 1.03, F);
    if (cover > 0.0) {
        // treat the field as a dome: height ~ sqrt(1 - 1/F), steep at the rim and flat at the crown, like a real drop
        float Fc = max(F, 1.0001);
        float sq = sqrt(max(1.0 - 1.0 / Fc, 1e-4));
        float2 gradZ = (grad / (Fc * Fc)) / (2.0 * sq);
        float reff = Rw / max(F, 1e-3);
        float3 nrm = normalize(float3(-reff * gradZ, 1.0));
        float3 R = reflect(float3(0, 0, -1), nrm);
        float3 env = studio(R, U.tone.rgb);
        float fres = pow(1.0 - nrm.z, 3.0);
        float graze = 1.0 - nrm.z;
        float3 m = env * mix(1.0, 1.5, fres) * (1.0 - .80 * smoothstep(.45, .93, graze)) + U.tone.rgb * .02 + float3(.9, .95, 1.0) * smoothstep(.955, .995, graze) * .55;     // metal: Fresnel-boosted mirror, darker where it turns away
        // a sharp specular glint from the key light
        float3 Lk = normalize(float3(-.55, -.6, .6));
        m += float3(1.0, .98, .95) * pow(max(dot(nrm, normalize(Lk + float3(0, 0, 1))), 0.0), 120.0) * 1.2;
        col = mix(col, m, cover);
    }
    col *= .85 + .15 * smoothstep(1.1, .3, length((in.uv - .5) * float2(1.4, 1.0)));
    col += (hash21(in.pos.xy + t) - .5) / 255.0;
    return float4(col / (1.0 + col * .15), 1.0);
}
"""

@MainActor
final class MercuryView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let options: WorldSettings

    private struct Bead { var x: Float, y: Float, vx: Float = 0, vy: Float = 0, r: Float, wob: Float = 0, ph: Float = Float.random(in: 0..<6.28) }
    private struct Ripple { var x: Float, y: Float, age: Float }
    private var ripples: [Ripple] = []
    private var heldMoved = false
    private var heldDown = SIMD2<Float>(0, 0)
    private var strandPts: [(SIMD2<Float>, Float)] = []
    private var strandLast = SIMD2<Float>(0, 0)
    private var beads: [Bead] = []
    private var size = CGSize.zero
    private var time: Float = 0
    private var px: Float = 0, py: Float = 0, pvx: Float = 0, pvy: Float = 0
    private var inside = false, down = false
    private var lastEvent: TimeInterval = 0
    private var slosh: Float = 0
    private var held: Int?
    private var tickLimiter: Float = 0

    // options
    private var metal = "mercury", count = "normal", tension = "normal"
    private var volume: Float = 1
    private var builtCount = ""

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("mercury", source: mercurySrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "mercuryFrag")
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        metal = o.string("metal", "mercury"); count = o.string("count", "normal"); tension = o.string("tension", "normal")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        var rebuilt = false
        if count != builtCount { builtCount = count; spawn(); rebuilt = true }
        return rebuilt
    }
    override func sizeChanged(_ s: CGSize) { size = s; spawn() }

    private func spawn() {
        guard size.width > 10 else { return }
        let n = ["few": 5, "normal": 9, "many": 16][count] ?? 9
        let W = Float(size.width), H = Float(size.height)
        // keep total volume similar whatever the count
        let area: Float = 9 * 27 * 27
        beads = (0..<n).map { _ in
            let r = sqrtf(area / Float(n)) * Float.random(in: 0.55...1.35)
            return Bead(x: Float.random(in: 40...(W - 40)), y: Float.random(in: 120...(H - 150)), r: r)
        }
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); inside = false; down = false; held = nil }

    func pointer(_ e: PointerEvent) {
        lastEvent = e.timestamp
        switch e.phase {
        case .exited: inside = false; down = false; releaseHeld(); pvx = 0; pvy = 0
        case .down:
            inside = true; down = true; px = Float(e.location.x); py = Float(e.location.y)
            // pressing a bead picks it up: a tap splits it, a drag carries it (small) or pulls a strand out of it (large)
            if let i = beads.indices.min(by: { hypotf(beads[$0].x - px, beads[$0].y - py) < hypotf(beads[$1].x - px, beads[$1].y - py) }),
               hypotf(beads[i].x - px, beads[i].y - py) < beads[i].r + 6 {
                held = i; heldMoved = false; heldDown = SIMD2(px, py)
            }
        case .up:
            down = false
            if let i = held, !heldMoved, i < beads.count, beads[i].r > 12, beads.count < 22 { split(i) }
            releaseHeld()
        default:
            inside = true; px = Float(e.location.x); py = Float(e.location.y)
            pvx = Float(e.velocity.dx); pvy = Float(e.velocity.dy)
            if held != nil, hypotf(px - heldDown.x, py - heldDown.y) > 7 { heldMoved = true }
        }
    }

    /// Let go: a carried bead keeps the hand's velocity, so it can be flung and will skid; a pulled strand snaps back and merges.
    private func releaseHeld() {
        if let i = held, i < beads.count, heldMoved {
            if beads[i].r < 14 {
                let sp = min(1800, hypotf(pvx, pvy))
                if sp > 1 { beads[i].vx = pvx / max(1, hypotf(pvx, pvy)) * sp; beads[i].vy = pvy / max(1, hypotf(pvx, pvy)) * sp }
                beads[i].wob = min(0.25, sp * 0.0002)
            } else if !strandPts.isEmpty {
                beads[i].wob = 0.22
                ripples.append(Ripple(x: beads[i].x, y: beads[i].y, age: 0))
                Synth.shared.bubble(freq: Float.random(in: 420...640), gain: 0.06, decay: 0.1, sweep: 0.5, send: 0.4, pan: beads[i].x / Float(size.width) - 0.5)
            }
        }
        strandPts = []; held = nil; heldMoved = false
    }

    private func split(_ i: Int) {
        let b = beads[i]
        let r2 = b.r / 1.4142
        let a = Float.random(in: 0..<(2 * .pi))
        let dx = cosf(a), dy = sinf(a)
        beads[i] = Bead(x: b.x + dx * r2 * 0.6, y: b.y + dy * r2 * 0.6, vx: b.vx + dx * 90, vy: b.vy + dy * 90, r: r2, wob: 0.22)
        beads.append(Bead(x: b.x - dx * r2 * 0.6, y: b.y - dy * r2 * 0.6, vx: b.vx - dx * 90, vy: b.vy - dy * 90, r: r2, wob: 0.22))
        ripples.append(Ripple(x: b.x, y: b.y, age: 0))
        let s = Synth.shared
        s.bubble(freq: Float.random(in: 700...1200), gain: 0.1, decay: 0.07, sweep: 0.7, send: 0.5, pan: (b.x / Float(size.width) - 0.5))
        Haptics.shared.play(.levelChange)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 1.3, down: false, path: { t in CGPoint(x: w * (0.15 + 0.7 * t), y: h * (0.5 + 0.08 * sin(t * 9))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func clink(_ a: Bead, _ b: Bead, speed: Float) {
        guard speed > 25, tickLimiter <= 0 else { return }
        tickLimiter = 0.04
        let s = Synth.shared
        let f = 1400 + 900 * Float.random(in: 0...1) - (a.r + b.r) * 6
        s.partials(freq: max(500, f), gain: min(0.06, 0.012 + speed * 0.00035), decay: 0.16, send: 0.5, pan: ((a.x + b.x) / 2 / Float(size.width) - 0.5), set: 0)
        Haptics.shared.play(.alignment)
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard size.width > 10, !beads.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        tickLimiter -= fdt
        if inside, CACurrentMediaTime() - lastEvent > 0.05 { let k = expf(-fdt * 14); pvx *= k; pvy *= k }
        let W = Float(size.width), H = Float(size.height)
        let mergeK: Float = ["loose": 0.62, "normal": 0.78, "sticky": 0.95][tension] ?? 0.78
        let sp = hypotf(pvx, pvy)
        var moving: Float = 0

        for i in beads.indices {
            var b = beads[i]
            b.wob *= expf(-fdt * 2.6)
            if i == held, heldMoved, inside {
                if b.r < 14 {
                    // carried: the drop follows the fingertip on a soft spring and takes its velocity
                    b.vx = (px - b.x) * 16; b.vy = (py - b.y) * 16
                    b.x += b.vx * fdt; b.y += b.vy * fdt
                    b.wob = max(b.wob, min(0.12, hypotf(b.vx, b.vy) * 0.0001))
                    beads[i] = b
                    continue
                } else {
                    // pulled: a necking strand of tiny drops runs from the bead to the finger, and pinches off into droplets when stretched
                    let o = SIMD2<Float>(b.x, b.y), pp = SIMD2<Float>(px, py)
                    let dist = simd_length(pp - o)
                    strandPts = []
                    if dist > b.r * 1.15 {
                        let dir = (pp - o) / dist
                        let len = dist - b.r * 0.6
                        let cnt = min(30, Int(len / 4.5))
                        for k in 0..<max(cnt, 0) {
                            let t = Float(k) / Float(max(cnt - 1, 1))
                            let neck = 1 - 0.78 * sinf(min(1, len / 120) * .pi * 0.5) * sinf(t * .pi)        // the middle thins as it stretches
                            strandPts.append((o + dir * (b.r * 0.6 + Float(k) * 4.5), max(1.3, 5.6 * (1 - 0.45 * t) * neck + 0.9)))
                        }
                        if len > 120 && b.r > 9 {
                            // pinch off: the tip becomes a free droplet and the strand retracts
                            let tipR: Float = 5.2
                            beads.append(Bead(x: pp.x, y: pp.y, vx: pvx * 0.35, vy: pvy * 0.35, r: tipR, wob: 0.25))
                            b.r = sqrtf(max(b.r * b.r - tipR * tipR, 64))
                            b.wob = 0.2
                            heldDown = pp                       // restart the pull
                            Synth.shared.bubble(freq: Float.random(in: 900...1500), gain: 0.05, decay: 0.05, sweep: 0.7, send: 0.5, pan: b.x / W - 0.5)
                            Haptics.shared.play(.alignment)
                        }
                    }
                    b.vx *= 0.9; b.vy *= 0.9
                    beads[i] = b
                    continue
                }
            }
            if inside {
                let dx = b.x - px, dy = b.y - py, d = hypotf(dx, dy)
                let reach = b.r + 34
                if d < reach {
                    let infl = 1 - d / reach
                    // the finger pushes the bead along and away, like a fingertip on a droplet
                    b.vx += (pvx * 0.5 * infl + dx / (d + 1) * sp * 0.25 * infl) * min(1, fdt * 10)
                    b.vy += (pvy * 0.5 * infl + dy / (d + 1) * sp * 0.25 * infl) * min(1, fdt * 10)
                    if down { b.vx += -dx * 5 * infl * fdt * 10 * 0.12; b.vy += -dy * 5 * infl * fdt * 10 * 0.12 }  // pressing gathers
                }
            }
            // a very slight tilt of the tray, so the beads wander
            b.vx += sinf(time * 0.21 + Float(i)) * 6 * fdt; b.vy += cosf(time * 0.17 + Float(i) * 1.3) * 6 * fdt
            // friction: slow drops settle, fast ones skid a long way
            let spd = hypotf(b.vx, b.vy)
            let damp = expf(-fdt * (0.35 + 1.9 * expf(-spd / 260)))
            b.vx *= damp; b.vy *= damp
            b.x += b.vx * fdt; b.y += b.vy * fdt
            // tray walls
            let m: Float = 16
            if b.x < m + b.r * 0.7 { b.x = m + b.r * 0.7; b.wob = max(b.wob, min(0.2, abs(b.vx) * 0.0006)); b.vx = abs(b.vx) * 0.6 }
            if b.x > W - m - b.r * 0.7 { b.x = W - m - b.r * 0.7; b.wob = max(b.wob, min(0.2, abs(b.vx) * 0.0006)); b.vx = -abs(b.vx) * 0.6 }
            if b.y < 60 + b.r * 0.7 { b.y = 60 + b.r * 0.7; b.wob = max(b.wob, min(0.2, abs(b.vy) * 0.0006)); b.vy = abs(b.vy) * 0.6 }
            if b.y > H - 100 - b.r * 0.7 { b.y = H - 100 - b.r * 0.7; b.wob = max(b.wob, min(0.2, abs(b.vy) * 0.0006)); b.vy = -abs(b.vy) * 0.6 }
            moving += hypotf(b.vx, b.vy)
            beads[i] = b
        }
        // bead vs bead: touching beads are pushed apart, but ones pressed together merge into a larger drop
        var i = 0
        while i < beads.count {
            var j = i + 1
            while j < beads.count {
                let a = beads[i], b = beads[j]
                let dx = b.x - a.x, dy = b.y - a.y, d = max(hypotf(dx, dy), 0.001)
                let touch = a.r + b.r
                if d < touch * mergeK && (hypotf(a.vx - b.vx, a.vy - b.vy) > 18 || d < touch * 0.5) {
                    let area = a.r * a.r + b.r * b.r
                    let wa = a.r * a.r / area
                    let merged = Bead(x: a.x * wa + b.x * (1 - wa), y: a.y * wa + b.y * (1 - wa), vx: a.vx * wa + b.vx * (1 - wa), vy: a.vy * wa + b.vy * (1 - wa), r: sqrtf(area))
                    var mm = merged; mm.wob = 0.26; ripples.append(Ripple(x: mm.x, y: mm.y, age: 0))
                    beads[i] = mm; beads.remove(at: j)
                    if held == j { held = nil } else if let h = held, h > j { held = h - 1 }
                    let s = Synth.shared
                    s.bubble(freq: Float.random(in: 380...620), gain: 0.09, decay: 0.12, sweep: 0.5, send: 0.5, pan: (merged.x / W - 0.5))
                    Haptics.shared.play(.levelChange)
                    continue
                } else if d < touch * 0.92 {
                    let push = (touch * 0.92 - d) * 0.5
                    beads[i].x -= dx / d * push; beads[i].y -= dy / d * push
                    beads[j].x += dx / d * push; beads[j].y += dy / d * push
                    let rel = hypotf(a.vx - b.vx, a.vy - b.vy)
                    let nx = dx / d, ny = dy / d
                    let vrel = (b.vx - a.vx) * nx + (b.vy - a.vy) * ny
                    if vrel < 0 { beads[i].vx += nx * vrel * 0.5; beads[i].vy += ny * vrel * 0.5; beads[j].vx -= nx * vrel * 0.5; beads[j].vy -= ny * vrel * 0.5; clink(a, b, speed: rel); beads[i].wob = max(beads[i].wob, min(0.16, rel * 0.0009)); beads[j].wob = max(beads[j].wob, min(0.16, rel * 0.0009)) }
                }
                j += 1
            }
            i += 1
        }
        slosh += (min(1, moving / Float(max(beads.count, 1)) / 120) - slosh) * min(1, fdt * 6)
        Synth.shared.bed(0, gain: slosh * 0.035, cutoff: 700 + 900 * slosh, q: 0.5, type: 1, send: 0.2)

        let tint: SIMD3<Float>
        switch metal { case "gold": tint = SIMD3(1.0, 0.74, 0.32); case "copper": tint = SIMD3(0.98, 0.52, 0.36); case "chrome": tint = SIMD3(0.50, 0.60, 0.78); default: tint = SIMD3(0.93, 0.96, 1.0) }
        for i in ripples.indices.reversed() { ripples[i].age += fdt * 1.3; if ripples[i].age > 1 { ripples.remove(at: i) } }
        var u = [SIMD4<Float>](repeating: .zero, count: 2 + 40 + 40 + 4 + 1)
        u[0] = SIMD4(W, H, time, 0)
        u[1] = SIMD4(tint, 1)
        var all: [(SIMD4<Float>, SIMD4<Float>)] = beads.map { (SIMD4($0.x, $0.y, $0.r, $0.wob), SIMD4($0.ph, 12 + 90 / max($0.r, 6), 0, 0)) }
        for (pt, r) in strandPts { all.append((SIMD4(pt.x, pt.y, r, 0), SIMD4(0, 0, 0, 0))) }
        for (k, b) in all.prefix(40).enumerated() { u[2 + k] = b.0; u[42 + k] = b.1 }
        for (k, r) in ripples.suffix(4).enumerated() { u[82 + k] = SIMD4(r.x, r.y, r.age, 0.9) }
        u[86] = SIMD4(Float(min(all.count, 40)), 0, 0, 0)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }
}
