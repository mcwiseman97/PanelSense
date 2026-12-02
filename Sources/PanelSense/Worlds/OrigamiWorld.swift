import AppKit
import Metal
import simd
import QuartzCore

private let origamiSrc = MetalCore.common + """
struct OU { float4 view; float4 front; float4 back; float4 mat; };   // mat: fibre amount, 0,0,time
struct OV { float4 a; float4 b; };                                   // a: x,y,z,edge   b: face, nz, seed, 0
struct OO { float4 pos [[position]]; float edge; float face; float nz; float seed; float2 wp; float z; };

vertex OO origVert(uint vid [[vertex_id]], constant OV* v [[buffer(0)]], constant OU& U [[buffer(1)]]) {
    OV a = v[vid];
    float2 p = a.a.xy;
    float z = a.a.z;
    // a little perspective: raised paper looks slightly larger and shifts up-left toward the light
    float2 c = U.view.xy * .5;
    p = c + (p - c) * (1.0 + z / 1400.0) + float2(-z * .10, -z * .14);
    OO o;
    o.pos = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0, 1);
    o.edge = a.a.w; o.face = a.b.x; o.nz = a.b.y; o.seed = a.b.z; o.wp = a.a.xy; o.z = z;
    return o;
}
vertex OO shadowVert(uint vid [[vertex_id]], constant OV* v [[buffer(0)]], constant OU& U [[buffer(1)]]) {
    OV a = v[vid];
    float2 p = a.a.xy + float2(3.0 + a.a.z * .30, 5.0 + a.a.z * .42);
    OO o;
    o.pos = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0, 1);
    o.edge = a.a.w; o.face = 0; o.nz = 1; o.seed = a.b.z; o.wp = p; o.z = a.a.z;
    return o;
}
fragment float4 shadowFrag(OO in [[stage_in]]) {
    float soft = smoothstep(0.0, .22, in.edge);
    float a = .30 * soft * (1.0 - clamp(in.z / 90.0, 0.0, .6));
    return float4(float3(0.0), a);
}
fragment float4 paperFrag(OO in [[stage_in]], constant OU& U [[buffer(0)]]) {
    float2 p = in.wp;
    float3 base = in.face > .5 ? U.back.rgb : U.front.rgb;
    // paper fibres: long soft strands and a fine tooth
    float fib = vnoise(float2(p.x * .06 + in.seed, p.y * .9)) * .5 + vnoise(float2(p.x * .9, p.y * .06 + in.seed * 2.0)) * .5;
    float tooth = vnoise(p * 1.7 + in.seed * 3.0);
    base *= 1.0 + (fib - .5) * .30 * U.mat.x + (tooth - .5) * .14 * U.mat.x;
    float crinkle = (fbm(p * .08 + in.seed) - .5) * U.mat.y + (fbm(p * .35 + in.seed * 2.0) - .5) * U.mat.y * .5;
    float3 n = normalize(float3(crinkle * 5.0, crinkle * 3.4, 1.0));
    float3 L = normalize(float3(-.46, -.56, .69));
    // the polygon's tilt (from the fold angle) drives the lighting
    float tilt = clamp(abs(in.nz), 0.0, 1.0);
    // a sheet is never perfectly flat: it sags and ripples gently, which shows as soft gradients across the surface
    float sag = (fbm(p * .012 + in.seed * 1.7) - .5) * .9 + (vnoise(p * .03 + in.seed) - .5) * .25;
    float3 ns = normalize(float3(-sag * 1.4 + crinkle * 5.0, sag * 1.1 + crinkle * 3.4, 1.0));
    float diff = mix(.30, .95, pow(tilt, 1.0)) * (.40 + .60 * dot(ns, L) / .69);
    float3 col = base * (.42 + .62 * diff);
    // fine edge darkening, and a soft transmission glow where the paper is tilted toward the light
    col *= 1.0 - .10 * smoothstep(.88, 1.0, 1.0 - in.edge);
    col += base * .05 * (1.0 - tilt);
    col += float3(1.0, .97, .92) * pow(max(dot(reflect(-L, ns), float3(0, 0, 1)), 0.0), 40.0) * .06;     // faint satin sheen
    col += base * float3(1.0, .75, .55) * .10 * smoothstep(.0, .12, in.edge) * (1.0 - smoothstep(.12, .3, in.edge));   // light shining through the thin edge
    col += (hash21(in.pos.xy) - .5) / 255.0;
    return float4(col, 1.0);
}
fragment float4 origBgFrag(VOut in [[stage_in]], constant OU& U [[buffer(0)]]) {
    float2 p = in.uv * U.view.xy;
    // a linen-topped desk lit from a window at the upper left: warm weave, soft light pool, deep vignette
    float2 w = float2(vnoise(p * float2(1.2, .08)), vnoise(p * float2(.08, 1.2)));
    float weave = .5 * w.x + .5 * w.y;
    float3 linen = mix(float3(.30, .25, .20), float3(.52, .45, .37), weave) * (.85 + .3 * fbm(p * .02));
    float pool = smoothstep(1.0, .0, length((in.uv - float2(.30, .22)) * float2(1.1, .75)));
    float3 col = linen * (.30 + 1.15 * pool);
    col *= .55 + .45 * smoothstep(1.25, .35, length((in.uv - .5) * float2(1.5, 1.0)));
    col += (hash21(in.pos.xy) - .5) / 255.0;
    return float4(col, 1.0);
}
"""

private struct Poly { var v: [SIMD2<Float>]; var flip: Bool; var seed: Float }
private struct FoldLine { var p: SIMD2<Float>; var n: SIMD2<Float> }       // n points to the side that moves

@MainActor
final class OrigamiView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let paperPSO: MTLRenderPipelineState
    private let shadowPSO: MTLRenderPipelineState
    private let options: WorldSettings
    private var vbuf: MTLBuffer
    private let vcap = 6000

    private var base: [Poly] = []
    private var history: [(polys: [Poly], line: FoldLine)] = []
    private var active: FoldLine?
    private var theta: Float = 0, targetTheta: Float = 0
    private var phase: Phase = .idle
    private enum Phase { case idle, dragging, settling(commit: Bool), unfolding }
    private var grab: SIMD2<Float> = .zero
    private var downPoint: SIMD2<Float> = .zero
    private var moved: Float = 0
    private var size = CGSize.zero
    private var time: Float = 0
    private var crossedHalf = false
    private var rustle: Float = 0

    // options
    private var paper = "coral", reverse = "white", texture = "washi"
    private var volume: Float = 1

    override var debugState: String { super.debugState + " phase=\(phase) active=\(active != nil) theta=\(theta) target=\(targetTheta) hist=\(history.count) polys=\(base.count)" }

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("origami", source: origamiSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "origBgFrag")
        paperPSO = core.pipeline(lib, vertex: "origVert", fragment: "paperFrag", premultiplied: false)
        shadowPSO = core.pipeline(lib, vertex: "shadowVert", fragment: "shadowFrag", premultiplied: true)
        vbuf = core.device.makeBuffer(length: vcap * 32, options: .storageModeShared)!
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        paper = o.string("paper", "coral"); reverse = o.string("reverse", "white"); texture = o.string("texture", "washi")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }
    override func sizeChanged(_ s: CGSize) { size = s; reset() }

    private func reset() {
        guard size.width > 10 else { return }
        let c = SIMD2<Float>(Float(size.width) / 2, Float(size.height) * 0.44)
        let h: Float = min(Float(size.width) * 0.40, 150)
        base = [Poly(v: [c + SIMD2(-h, -h), c + SIMD2(h, -h), c + SIMD2(h, h), c + SIMD2(-h, h)], flip: false, seed: Float.random(in: 0...20))]
        history = []; active = nil; theta = 0; phase = .idle
        // start with a turned-down corner so the reverse side is on show straight away
        let corner = c + SIMD2(h, -h)
        let l = FoldLine(p: corner + (c - corner) * 0.36, n: simd_normalize(corner - c))
        base = apply(l, to: base)
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds() }

    // MARK: Geometry

    private func side(_ v: SIMD2<Float>, _ l: FoldLine) -> Float { simd_dot(v - l.p, l.n) }

    /// Splits a convex polygon by the fold line: returns (stay, move).
    private func split(_ poly: [SIMD2<Float>], _ l: FoldLine) -> ([SIMD2<Float>], [SIMD2<Float>]) {
        var stay: [SIMD2<Float>] = [], move: [SIMD2<Float>] = []
        let n = poly.count
        for i in 0..<n {
            let a = poly[i], b = poly[(i + 1) % n]
            let da = side(a, l), db = side(b, l)
            if da <= 0 { stay.append(a) }
            if da >= 0 { move.append(a) }
            if (da < 0 && db > 0) || (da > 0 && db < 0) {
                let t = da / (da - db)
                let x = a + (b - a) * t
                stay.append(x); move.append(x)
            }
        }
        return (stay.count >= 3 ? stay : [], move.count >= 3 ? move : [])
    }

    private func reflect(_ v: SIMD2<Float>, _ l: FoldLine) -> SIMD2<Float> { v - 2 * side(v, l) * l.n }

    private func apply(_ l: FoldLine, to polys: [Poly]) -> [Poly] {
        var stay: [Poly] = [], moved: [Poly] = []
        for p in polys {
            let (s, m) = split(p.v, l)
            if !s.isEmpty { stay.append(Poly(v: s, flip: p.flip, seed: p.seed)) }
            if !m.isEmpty { moved.append(Poly(v: m.map { reflect($0, l) }.reversed(), flip: !p.flip, seed: p.seed + 3)) }
        }
        return stay + moved.reversed()          // turned over, the moved layers stack in reverse order on top
    }

    private func centroid(_ polys: [Poly]) -> SIMD2<Float> {
        var s = SIMD2<Float>(0, 0), n: Float = 0
        for p in polys { for v in p.v { s += v; n += 1 } }
        return n > 0 ? s / n : .zero
    }

    private func contains(_ p: SIMD2<Float>, _ poly: [SIMD2<Float>]) -> Bool {
        var sign: Float = 0
        for i in 0..<poly.count {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let c = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if abs(c) < 1e-3 { continue }
            if sign == 0 { sign = c > 0 ? 1 : -1 } else if (c > 0 ? 1 : -1) != sign { return false }
        }
        return true
    }

    /// A fold that makes sense from where the paper was grabbed: a corner to the centre, or an edge over to the middle.
    private func chooseFold(at s: SIMD2<Float>) -> FoldLine? {
        let c = centroid(base)
        var nearest = SIMD2<Float>(0, 0), nd = Float.greatestFiniteMagnitude, far: Float = 0
        for p in base { for v in p.v { let d = simd_length(v - s); if d < nd { nd = d; nearest = v }; far = max(far, simd_length(v - c)) } }
        if nd < 56 {
            let dir = nearest - c
            guard simd_length(dir) > 14 else { return nil }
            return FoldLine(p: (nearest + c) * 0.5, n: simd_normalize(dir))
        }
        let sc = s - c
        guard simd_length(sc) > far * 0.38 else { return nil }
        return FoldLine(p: c, n: simd_normalize(sc))
    }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        guard size.width > 10 else { return }
        let p = SIMD2<Float>(Float(e.location.x), Float(e.location.y))
        switch e.phase {
        case .down:
            downPoint = p; grab = p; moved = 0; crossedHalf = false
            if case .idle = phase, base.contains(where: { contains(p, $0.v) || $0.v.contains(where: { simd_length($0 - p) < 56 }) }), let l = chooseFold(at: p) {
                // make sure the fold really moves part of the paper and leaves part behind
                var movedArea = 0, stayArea = 0
                for poly in base { let (s, m) = split(poly.v, l); stayArea += s.isEmpty ? 0 : 1; movedArea += m.isEmpty ? 0 : 1 }
                if movedArea > 0 && stayArea > 0 { active = l; phase = .dragging; theta = 0; targetTheta = 0 }
            }
        case .dragged:
            moved += simd_length(p - downPoint) * 0.0
            if case .dragging = phase, let l = active {
                let a = max(simd_dot(grab - l.p, l.n), 1)
                let progress = max(0, min(1, simd_dot(p - grab, -l.n) / (2 * a)))
                targetTheta = progress * .pi
            }
            if simd_length(p - downPoint) > 6 { moved = 10 }
        case .up, .exited:
            if case .dragging = phase {
                if moved < 6 {
                    // a tap: cancel and unfold the last fold instead
                    active = nil; phase = .idle; theta = 0; targetTheta = 0
                    unfoldLast()
                } else {
                    phase = .settling(commit: targetTheta > .pi * 0.42)
                    targetTheta = targetTheta > .pi * 0.42 ? .pi : 0
                }
            } else if case .idle = phase, moved < 6, e.phase == .up { unfoldLast() }
        default: break
        }
    }

    private func unfoldLast() {
        guard case .idle = phase, let last = history.popLast() else { return }
        base = last.polys; active = last.line; theta = .pi; targetTheta = 0; phase = .unfolding
        crinkle(0.5)
        Haptics.shared.play(.levelChange)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        reset()
        let cx = Float(w) / 2, cy = Float(h) * 0.44
        let corner = CGPoint(x: CGFloat(cx + 130), y: CGFloat(cy - 130))
        runGesture(duration: 1.0, down: true, path: { t in CGPoint(x: corner.x - CGFloat(t) * 150, y: corner.y + CGFloat(t) * 150) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func crinkle(_ amount: Float) {
        let s = Synth.shared
        for _ in 0..<Int(3 + amount * 5) { s.grain(freq: Float.random(in: 2500...8500), q: Float.random(in: 0.5...1.4), gain: Float.random(in: 0.02...0.06) * amount, dur: Float.random(in: 0.01...0.04), send: 0.2, pan: Float.random(in: -0.3...0.3), click: 0.9) }
    }

    // MARK: Frame

    private func colors() -> (front: SIMD3<Float>, back: SIMD3<Float>) {
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }
        let f: SIMD3<Float>, contrast: SIMD3<Float>
        switch paper {
        case "indigo": f = lin(0.18, 0.28, 0.58); contrast = lin(0.95, 0.78, 0.30)
        case "sage": f = lin(0.52, 0.66, 0.52); contrast = lin(0.92, 0.58, 0.58)
        case "washi": f = lin(0.93, 0.88, 0.78); contrast = lin(0.42, 0.32, 0.27)
        default: f = lin(0.94, 0.38, 0.32); contrast = lin(0.16, 0.48, 0.52)
        }
        switch reverse { case "contrast": return (f, contrast); case "gold": return (f, lin(0.86, 0.66, 0.26)); default: return (f, lin(0.96, 0.95, 0.92)) }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard size.width > 10, !base.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = min(Float(dt), 0.033)
        time += fdt
        let prev = theta
        // the flap follows the hand; once released it eases to flat or to fully folded
        switch phase {
        case .dragging: theta += (targetTheta - theta) * min(1, fdt * 22)
        case .settling(let commit):
            theta += (targetTheta - theta) * min(1, fdt * 9)
            if abs(targetTheta - theta) < 0.01 {
                theta = targetTheta
                if commit, let l = active { history.append((base, l)); base = apply(l, to: base); crinkle(1.0); Haptics.shared.play(.levelChange) }
                active = nil; theta = 0; phase = .idle
            }
        case .unfolding:
            theta += (targetTheta - theta) * min(1, fdt * 7)
            if theta < 0.01 { theta = 0; active = nil; phase = .idle }
        case .idle: break
        }
        let dTheta = abs(theta - prev) / max(fdt, 0.001)
        rustle += (min(1, dTheta / 4) - rustle) * 0.3
        if (prev < .pi / 2) != (theta < .pi / 2), active != nil { Haptics.shared.play(.alignment) }
        Synth.shared.bed(0, gain: rustle * 0.06, cutoff: 3800 + 2500 * rustle, q: 0.5, type: 2, send: 0.12)
        Synth.shared.bed(1, gain: rustle * 0.02, cutoff: 900, q: 0.5, type: 1, send: 0.05)

        // build triangles for every layer: a fan around each polygon's centre, rotated about the fold line where it moves
        struct Draw { var verts: [SIMD3<Float>]; var face: Float; var nz: Float; var seed: Float; var zmean: Float; var order: Int }
        var draws: [Draw] = []
        let sinT = sinf(theta), cosT = cosf(theta)
        for (idx, poly) in base.enumerated() {
            if let l = active {
                let (s, m) = split(poly.v, l)
                if !s.isEmpty { draws.append(Draw(verts: s.map { SIMD3($0.x, $0.y, 0) }, face: poly.flip ? 1 : 0, nz: 1, seed: poly.seed, zmean: 0, order: idx)) }
                if !m.isEmpty {
                    let vs = m.map { v -> SIMD3<Float> in
                        let q = simd_dot(v - l.p, l.n)
                        let t2 = (v - l.p) - q * l.n
                        let pos = l.p + t2 + q * cosT * l.n
                        return SIMD3(pos.x, pos.y, q * sinT)
                    }
                    let nzv = cosT
                    let flipFace = nzv < 0
                    let zm = vs.reduce(0) { $0 + $1.z } / Float(vs.count)
                    draws.append(Draw(verts: vs, face: (poly.flip != flipFace) ? 1 : 0, nz: abs(nzv) * 0.85 + 0.15 * (1 - abs(sinT)) + (sinT > 0 ? 0 : 0), seed: poly.seed, zmean: zm + 1000, order: idx))
                }
            } else {
                draws.append(Draw(verts: poly.v.map { SIMD3($0.x, $0.y, 0) }, face: poly.flip ? 1 : 0, nz: 1, seed: poly.seed, zmean: 0, order: idx))
            }
        }
        draws.sort { $0.zmean != $1.zmean ? $0.zmean < $1.zmean : $0.order < $1.order }

        // vertex buffer
        let ptr = vbuf.contents().bindMemory(to: Float.self, capacity: vcap * 8)
        var count = 0
        var ranges: [(Int, Int)] = []
        for d in draws {
            let n = d.verts.count
            var c = SIMD3<Float>(0, 0, 0); for v in d.verts { c += v }; c /= Float(n)
            let start = count
            for i in 0..<n {
                let a = d.verts[i], b = d.verts[(i + 1) % n]
                if count + 3 > vcap { break }
                for (v, e) in [(a, Float(0)), (b, Float(0)), (c, Float(1))] {
                    let o = count * 8
                    ptr[o] = v.x; ptr[o + 1] = v.y; ptr[o + 2] = v.z; ptr[o + 3] = e
                    ptr[o + 4] = d.face; ptr[o + 5] = d.nz; ptr[o + 6] = d.seed; ptr[o + 7] = 0
                    count += 1
                }
            }
            ranges.append((start, count - start))
        }

        let col = colors()
        var u = [SIMD4<Float>](repeating: .zero, count: 4)
        u[0] = SIMD4(Float(size.width), Float(size.height), 0, 0)
        u[1] = SIMD4(col.front, 1); u[2] = SIMD4(col.back, 1)
        u[3] = SIMD4(["smooth": 0.15, "washi": 1.0, "handmade": 2.0][texture] ?? 1.0, texture == "handmade" ? 0.55 : (texture == "washi" ? 0.10 : 0.0), 0, time)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: 64, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.setVertexBuffer(vbuf, offset: 0, index: 0)
        enc.setVertexBytes(&u, length: 64, index: 1)
        enc.setFragmentBytes(&u, length: 64, index: 0)
        for (start, n) in ranges where n > 0 {
            enc.setRenderPipelineState(shadowPSO)
            enc.drawPrimitives(type: .triangle, vertexStart: start, vertexCount: n)
            enc.setRenderPipelineState(paperPSO)
            enc.drawPrimitives(type: .triangle, vertexStart: start, vertexCount: n)
        }
        enc.endEncoding()
        finish(cb, drawable)
    }
}
