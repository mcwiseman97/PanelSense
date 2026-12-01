import AppKit
import Metal
import simd
import QuartzCore

private let harpSrc = MetalCore.common + GlowShaders.source + """
struct HarpU { float4 view; float4 c0; float4 c1; float4 c2; float4 cols[18]; };
fragment float4 harpBgFrag(VOut in [[stage_in]], constant HarpU& U [[buffer(0)]]) {
    float y = in.uv.y;
    float3 col = y < .6 ? mix(U.c0.rgb, U.c1.rgb, y / .6) : mix(U.c1.rgb, U.c2.rgb, (y - .6) / .4);
    float2 d = (in.uv - float2(.5, .55)) * float2(1.0, 1.9);
    col += U.c1.rgb * 1.6 * exp(-dot(d, d) * 4.0) * .35;
    col += (hash21(in.pos.xy) - .5) / 400.0;
    return float4(col, 1.0);
}
struct HV { float2 pos; float across; float s; float en; float sidx; };
struct HO { float4 pos [[position]]; float across; float s; float en; float sidx; };
vertex HO harpVert(uint vid [[vertex_id]], constant HV* v [[buffer(0)]], constant HarpU& U [[buffer(1)]]) {
    HV a = v[vid];
    HO o;
    o.pos = float4(a.pos.x / U.view.x * 2.0 - 1.0, 1.0 - a.pos.y / U.view.y * 2.0, 0, 1);
    o.across = a.across; o.s = a.s; o.en = a.en; o.sidx = a.sidx;
    return o;
}
fragment float4 harpFrag(HO in [[stage_in]], constant HarpU& U [[buffer(0)]]) {
    float d = in.across * 24.0;     // half-width of the ribbon is 24 pt
    float en = in.en;
    float fil = exp(-(d * d) / (.55 * .55)) * 1.3;
    float core = exp(-(d * d) / (1.5 * 1.5)) * (.50 + en * .9);
    float glow = exp(-(d * d) / (6.5 * 6.5)) * (.10 + en * .65);
    float halo = exp(-(d * d) / (17.0 * 17.0)) * (.025 + en * .30);
    int si = int(in.sidx + .5);
    float3 cA = U.cols[si * 2].rgb, cB = U.cols[si * 2 + 1].rgb;
    float3 c = mix(cA, cB, smoothstep(.1, .9, in.s));
    float fade = smoothstep(0.0, .10, in.s) * smoothstep(1.0, .90, in.s);
    float3 outc = c * (core + glow + halo) + float3(1.0, .97, .93) * fil * (.32 + .6 * en);
    return float4(outc * fade, 1.0);
}
"""

@MainActor
final class LightHarpView: MetalSurfaceView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let bgPSO: MTLRenderPipelineState
    private let stringPSO: MTLRenderPipelineState
    private let batch: GlowBatch
    private let bloom = BloomChain()
    private let options: WorldSettings
    private var vbufs: [MTLBuffer] = []
    private var vindex = 0

    private static let NN = 64
    private struct Str {
        var x: Float
        var u = [Float](repeating: 0, count: LightHarpView.NN)
        var v = [Float](repeating: 0, count: LightHarpView.NN)
        var en: Float = 0
        var freq: Float
        var color: (SIMD3<Float>, SIMD3<Float>)
        var lastPluck: Double = 0
    }
    private var strings: [Str] = []
    private struct Flare { var x: Float, y: Float, age: Float, color: SIMD3<Float> }
    private var flares: [Flare] = []
    private var prev: CGPoint?
    private var simAccum: Float = 0
    private var time: Float = 0
    private var size = CGSize.zero

    // options
    private var count = 7, scale = "pentatonic", timbre = "harp", palette = "aurora"
    private var volume: Float = 1
    private var builtKey = ""

    init(settings: WorldSettings) {
        options = settings
        lib = core.library("harp", source: harpSrc)
        bgPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "harpBgFrag", format: .rgba16Float)
        stringPSO = core.pipeline(lib, vertex: "harpVert", fragment: "harpFrag", format: .rgba16Float, blend: true)
        batch = GlowBatch(capacity: 64, library: lib)
        super.init(frame: .zero)
        for _ in 0..<3 { vbufs.append(core.device.makeBuffer(length: 12 * Self.NN * 2 * 24, options: .storageModeShared)!) }
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        let n = Int(o.double("strings", 7)); count = [5, 7, 9].contains(n) ? n : 7
        scale = o.string("scale", "pentatonic"); timbre = o.string("timbre", "harp"); palette = o.string("palette", "aurora")
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        let key = "\(count)-\(scale)-\(palette)"
        if key != builtKey { builtKey = key; rebuild(); return true }
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        bloom.resize(pixelWidth: Int(s.width * pixelScale), height: Int(s.height * pixelScale))
        rebuild()
    }

    private func hsv(_ h: Float, _ s: Float, _ v: Float) -> SIMD3<Float> {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = v * s, x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Float, Float, Float)
        switch Int(hh) { case 0: (r, g, b) = (c, x, 0); case 1: (r, g, b) = (x, c, 0); case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c); case 4: (r, g, b) = (x, 0, c); default: (r, g, b) = (c, 0, x) }
        return SIMD3(powf(r + m, 2.2), powf(g + m, 2.2), powf(b + m, 2.2))
    }

    private func noteFreq(_ i: Int) -> Float {
        let degrees: [Int]
        switch scale {
        case "minor": degrees = [0, 3, 5, 7, 10]
        case "lydian": degrees = [0, 2, 4, 6, 7, 9, 11]
        case "drone": degrees = [0, 7, 12, 19, 24, 31, 36, 43, 48]
        default: degrees = [0, 2, 4, 7, 9]
        }
        let oct = scale == "drone" ? 0 : (i / degrees.count) * 12
        let semis = scale == "drone" ? degrees[i % degrees.count] : degrees[i % degrees.count] + oct
        let root: Float = scale == "drone" ? 65.41 : 130.81
        return root * powf(2, Float(semis) / 12)
    }

    private func rebuild() {
        guard size.width > 10 else { return }
        let W = Float(size.width)
        strings = (0..<count).map { i in
            let f = Float(i) / Float(max(1, count - 1))
            let top: SIMD3<Float>, bottom: SIMD3<Float>
            switch palette {
            case "ember": top = hsv(8 + f * 34, 0.9, 1.0); bottom = hsv(38 + f * 20, 0.85, 1.0)
            case "moon": top = hsv(215 + f * 25, 0.30, 1.0); bottom = hsv(235 + f * 20, 0.20, 1.0)
            default: top = hsv(300 - f * 190, 0.85, 1.0); bottom = hsv(340 - f * 190, 0.8, 1.0)
            }
            return Str(x: W * (0.12 + 0.76 * f), freq: noteFreq(i), color: (top, bottom))
        }
    }

    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); prev = nil }

    func pointer(_ e: PointerEvent) {
        switch e.phase {
        case .exited: prev = nil
        case .moved, .dragged, .down:
            if let p = prev, strings.count > 0 {
                let dx = e.location.x - p.x, dy = e.location.y - p.y
                if abs(dx) > 0.3 {
                    for i in strings.indices {
                        let sx = CGFloat(strings[i].x)
                        if (p.x - sx) * (e.location.x - sx) < 0 {
                            let f = (sx - p.x) / dx
                            pluck(i, y: Float(p.y + dy * f), vx: Float(e.velocity.dx), dir: dx > 0 ? 1 : -1)
                        }
                    }
                }
            }
            prev = e.location
        default: break
        }
    }

    private func pluck(_ i: Int, y: Float, vx: Float, dir: Float) {
        let now = CACurrentMediaTime()
        guard now - strings[i].lastPluck > 0.05 else { return }
        strings[i].lastPluck = now
        let sp = min(abs(vx), 3500)
        let amp = dir * min(26, 5 + sp * 0.0075)
        let NN = Self.NN, dxn = Float(size.height) / Float(NN - 1)
        let j = max(3, min(NN - 4, Int((y / dxn).rounded())))
        for k in -5...5 { let idx = j + k; if idx > 0 && idx < NN - 1 { strings[i].u[idx] += amp * expf(-Float(k * k) / 3.2) } }
        strings[i].en = min(1, strings[i].en + 0.6)
        flares.append(Flare(x: strings[i].x, y: y, age: 0, color: strings[i].color.0))

        // sound
        let gain = min(0.14, 0.04 + sp * 0.00004)
        let f = strings[i].freq
        let pan = (strings[i].x / Float(size.width) - 0.5) * 1.3
        let s = Synth.shared
        switch timbre {
        case "glass":
            s.partials(freq: f * 2, gain: gain * 0.55, decay: 3.4, send: 0.85, pan: pan, set: 0)
            s.partials(freq: f * 4.01, gain: gain * 0.12, decay: 2.0, send: 0.9, pan: pan, set: 0)
        case "piano":
            s.partials(freq: f, gain: gain * 0.7, decay: 2.2, send: 0.6, pan: pan, set: 2)
            s.pluck(freq: f, gain: gain * 0.35, tau: 1.6, bright: 0.12, send: 0.5, pan: pan)
            s.grain(freq: 180, q: 3, gain: gain * 0.25, dur: 0.05, send: 0.2, pan: pan, click: 0)
        default:
            s.pluck(freq: f * 2, gain: gain * 0.95, tau: 2.8, bright: 0.62, send: 0.55, pan: pan)
            s.grain(freq: 230 + f * 0.1, q: 4.5, gain: gain * 0.35, dur: 0.07, send: 0.25, pan: pan, click: 0.2)   // small body knock
        }
        Haptics.shared.play(.levelChange)
    }

    private func stepSim(_ dt: Float) {
        let NN = Self.NN
        let H = Float(size.height), dx = H / Float(NN - 1)
        let c: Float = 5.0 * H      // proportional to the string length so the sim stays stable at any panel size
        let sub: Float = 1.0 / 600
        simAccum += dt
        var steps = 0
        let a2 = powf(c * sub / dx, 2)
        while simAccum >= sub && steps < 16 {
            simAccum -= sub; steps += 1
            for si in strings.indices {
                strings[si].u.withUnsafeMutableBufferPointer { u in
                    strings[si].v.withUnsafeMutableBufferPointer { v in
                        for i in 1..<(NN - 1) {
                            let lap = u[i - 1] - 2 * u[i] + u[i + 1]
                            let visc = v[i - 1] - 2 * v[i] + v[i + 1]
                            v[i] += a2 * lap + 0.03 * visc - v[i] * 1.15 * sub * 1.0
                        }
                        for i in 1..<(NN - 1) { u[i] += v[i] }
                    }
                }
            }
        }
        if simAccum > 0.05 { simAccum = 0 }
        for si in strings.indices {
            var e: Float = 0
            for i in 0..<NN { e += strings[si].u[i] * strings[si].u[i] }
            let target = min(1, sqrtf(e / Float(NN)) / 6.5)
            strings[si].en += (target - strings[si].en) * 0.5
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard bloom.scene != nil, !strings.isEmpty, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = Float(dt)
        time += fdt
        stepSim(fdt)
        let W = Float(size.width), H = Float(size.height)
        let NN = Self.NN, dxn = H / Float(NN - 1)

        // ribbons
        vindex = (vindex + 1) % vbufs.count
        let vb = vbufs[vindex]
        let ptr = vb.contents().bindMemory(to: Float.self, capacity: strings.count * NN * 2 * 6)
        var o = 0
        for (si, s) in strings.enumerated() {
            for i in 0..<NN {
                let y = Float(i) * dxn, x = s.x + s.u[i]
                for sd in 0..<2 {
                    let across: Float = sd == 0 ? -1 : 1
                    ptr[o] = x + across * 24; ptr[o + 1] = y
                    ptr[o + 2] = across; ptr[o + 3] = Float(i) / Float(NN - 1); ptr[o + 4] = s.en; ptr[o + 5] = Float(si)
                    o += 6
                }
            }
        }
        // flares
        batch.reset()
        for i in flares.indices { flares[i].age += fdt * 1.8 }
        flares.removeAll { $0.age >= 1 }
        for f in flares {
            let l = 1 - f.age
            batch.add(GlowInst(pos: SIMD2(f.x, f.y), radius: 20 + f.age * 62, intensity: l * l * 0.9, color: SIMD4(f.color, 1), param: SIMD4(0, 1.8, 0, 0)))
            batch.add(GlowInst(pos: SIMD2(f.x, f.y), radius: 6 + f.age * 10, intensity: l * l * l * 1.5, color: SIMD4(1, 0.96, 0.9, 1), param: SIMD4(0, 2.5, 0, 0)))
        }

        var u = [SIMD4<Float>](repeating: .zero, count: 4 + 18)
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD4<Float> { SIMD4(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2), 1) }
        u[0] = SIMD4(W, H, time, 0)
        u[1] = lin(0.043, 0.027, 0.086); u[2] = lin(0.071, 0.039, 0.141); u[3] = lin(0.027, 0.075, 0.122)
        u[1] = u[1] * 1; 
        for (i, s) in strings.enumerated() where i < 9 { u[4 + i * 2] = SIMD4(s.color.0, 1); u[5 + i * 2] = SIMD4(s.color.1, 1) }
        // the haze colour follows the first string's tint
        u[2] = lin(0.071, 0.039, 0.141) * 1.0

        let enc = cb.makeRenderCommandEncoder(descriptor: bloom.scenePass())!
        enc.setRenderPipelineState(bgPSO)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.setRenderPipelineState(stringPSO)
        enc.setVertexBuffer(vb, offset: 0, index: 0)
        enc.setVertexBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        for si in 0..<strings.count { enc.drawPrimitives(type: .triangleStrip, vertexStart: si * NN * 2, vertexCount: NN * 2) }
        batch.encode(enc, view: SIMD2(W, H))
        enc.endEncoding()
        bloom.strength = SIMD4(0.65, 0.85, 1.0, 0.35)
        bloom.composite(cb, to: drawable, time: time)
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 0.7, down: false, path: { t in CGPoint(x: w * (0.04 + 0.92 * t), y: h * (0.42 + 0.03 * sin(t * 8))) }, handler: { [weak self] e in self?.pointer(e) })
    }
}

@MainActor
final class LightHarpWorld: World {
    static var id: WorldID { .harp }
    private var view: LightHarpView?
    func makeView(settings: WorldSettings) -> NSView { let v = LightHarpView(settings: settings); view = v; return v }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    func demo() { view?.demo() }
}
