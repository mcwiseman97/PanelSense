import AppKit
import Metal
import simd
import QuartzCore

enum ClayTool: String, CaseIterable, Identifiable {
    case thumb, palm, wire
    var id: String { rawValue }
    var title: String { switch self { case .thumb: "Thumb"; case .palm: "Palm"; case .wire: "Wire" } }
    var symbol: String { switch self { case .thumb: "hand.point.up.left.fill"; case .palm: "hand.raised.fill"; case .wire: "scissors" } }
    var hint: String {
        switch self {
        case .thumb: "Press to dent. Drag to draw a groove."
        case .palm: "Drag to smooth the clay."
        case .wire: "Drag to cut a clean line."
        }
    }
}

private let claySrc = MetalCore.common + """
struct ClayU { float4 view; float4 col; float4 mat; float4 dims; };   // col: clay rgb ; mat: wetness, texture, 0, time ; dims: grid w,h

fragment float4 clayFrag(VOut in [[stage_in]], constant ClayU& U [[buffer(0)]], texture2d<float> hTex [[texture(0)]]) {
    constexpr sampler lin(address::clamp_to_edge, filter::linear);
    float2 size = U.view.xy;
    float2 uv = in.uv, p = uv * size;
    float2 e = 1.0 / U.dims.xy;
    float h0 = hTex.sample(lin, uv).r;
    float hx = max(hTex.sample(lin, uv + float2(e.x, 0)).r, -3.0) - max(hTex.sample(lin, uv - float2(e.x, 0)).r, -3.0);
    float hy = max(hTex.sample(lin, uv + float2(0, e.y)).r, -3.0) - max(hTex.sample(lin, uv - float2(0, e.y)).r, -3.0);
    h0 = max(h0, -3.0) * step(-50.0, h0) + h0 * (1.0 - step(-50.0, h0));
    float onClay = smoothstep(-60.0, -30.0, h0);
    if (onClay < .5) {
        // the plaster bat under the clay: a pale, slightly gritty surface lit from the window, with the clay's soft shadow on it
        float2 L2 = normalize(float2(-.46, -.56));
        float cover = 0.0;
        for (int i = 1; i <= 14; i++) { float2 q = uv - L2 * float(i) * 3.2 / size; cover += smoothstep(-60.0, -30.0, hTex.sample(lin, q).r) * (1.0 - float(i) / 15.0); }
        float3 bat = float3(.62, .58, .52) * (.85 + .3 * fbm(p * .05)) * (.9 + .12 * (vnoise(p * 1.3) - .5));
        bat *= .50 + .75 * smoothstep(1.1, .0, length((uv - float2(.3, .2)) * float2(1.1, .8)));
        bat *= 1.0 - .55 * clamp(cover / 6.0, 0.0, 1.0);
        bat *= .65 + .35 * smoothstep(1.2, .3, length((uv - .5) * float2(1.5, 1.0)));
        return float4(bat / (1.0 + bat * .12), 1.0);
    }
    // fine surface texture: tiny pits and grain in the clay body
    float grain = (fbm(p * .55) - .5) * .35 + (vnoise(p * 1.7) - .5) * .12;
    float pit = smoothstep(.93, 1.0, vnoise(p * .21 + 4.0)) * .5;
    float2 g = float2(hx, hy) * .5 * 2.2 + float2(dfdx(grain), dfdy(grain)) * .35 * U.mat.y;
    float3 N = normalize(float3(-g * 3.0, 1.0));
    float3 L = normalize(float3(-.46, -.56, .69));
    float wrap = dot(N, L) * .5 + .5;
    // soft ambient occlusion: hollows are darker, ridges brighter
    float avg = (hTex.sample(lin, uv + float2(e.x * 5, 0)).r + hTex.sample(lin, uv - float2(e.x * 5, 0)).r + hTex.sample(lin, uv + float2(0, e.y * 5)).r + hTex.sample(lin, uv - float2(0, e.y * 5)).r) * .25;
    float ao = 1.0 - clamp((avg - h0) * .20, -.15, .5);
    float3 base = U.col.rgb * (.85 + .3 * fbm(p * .04)) * (1.0 - .25 * pit);
    float3 col = base * (.30 + .85 * pow(wrap, 1.3)) * ao;
    // subsurface warmth in the thin ridges
    col += base * float3(.12, .04, .0) * smoothstep(.0, 1.0, wrap) * .3;
    // wet sheen: a sharp window reflection and a broad soft glow
    float3 H = normalize(L + float3(0, 0, 1));
    float nh = max(dot(N, H), 0.0);
    float wet = U.mat.x;
    col += float3(1.0, .97, .92) * (pow(nh, 220.0) * 2.6 + pow(nh, 38.0) * .35) * wet;
    float fres = pow(1.0 - max(N.z, 0.0), 3.0);
    col += float3(.5, .55, .6) * fres * .18 * wet;
    col *= .70 + .30 * smoothstep(1.2, .3, length((uv - .5) * float2(1.5, 1.0)));
    col += (hash21(in.pos.xy) - .5) / 255.0;
    return float4(col / (1.0 + col * .12), 1.0);
}
"""

@MainActor
final class ClayView: MetalSurfaceView, WorldView {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let pso: MTLRenderPipelineState
    private let options: WorldSettings
    private var h: [Float] = []
    private var tex: MTLTexture?
    private var gw = 0, gh = 0
    private var size = CGSize.zero
    private var dirty: (x0: Int, y0: Int, x1: Int, y1: Int)?

    private var tool: ClayTool = .thumb
    private var clay = "terracotta", wetness = "glossy", prints = true
    private var volume: Float = 1

    private var down = false
    private var last: CGPoint?
    private var lastEvent: TimeInterval = 0
    private var energy: Float = 0
    private var speed: Float = 0
    private var hapticAccum: CGFloat = 0
    private var squelchAccum: CGFloat = 0
    private var seedAngle: Float = 0
    private var time: Float = 0

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("clay", source: claySrc)
        pso = core.pipeline(lib, vertex: "fsVertex", fragment: "clayFrag")
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        tool = ClayTool(rawValue: o.string("tool", "thumb")) ?? .thumb
        clay = o.string("clay", "terracotta"); wetness = o.string("wetness", "glossy"); prints = o.string("prints", "on") == "on"
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        return false
    }
    override func sizeChanged(_ s: CGSize) {
        size = s
        gw = Int(s.width); gh = Int(s.height)
        h = [Float](repeating: 0, count: gw * gh)
        // a rounded lump of clay on a plaster bat: a superellipse dome, so it is lovely before it is ever touched
        let ax = Float(gw) * 0.42, ay = Float(gh) * 0.29, cx = Float(gw) / 2, cy = Float(gh) * 0.46
        for y in 0..<gh { for x in 0..<gw {
            let nx = (Float(x) - cx) / ax, ny = (Float(y) - cy) / ay
            let sr = powf(powf(abs(nx), 3.2) + powf(abs(ny), 3.2), 1.0 / 3.2)
            let detail = (SandField.vnoise(Float(x) / 60, Float(y) / 60) - 0.5) * 1.6 + (SandField.vnoise(Float(x) / 19, Float(y) / 19) - 0.5) * 0.35
            h[y * gw + x] = sr < 1 ? 15 * sqrtf(max(1 - sr * sr, 0)) + detail * min(1, (1 - sr) * 6) : -100
        } }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: gw, height: gh, mipmapped: false)
        d.usage = .shaderRead
        let t = core.device.makeTexture(descriptor: d)!
        h.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, gw, gh), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: gw * 4) }
        tex = t
    }
    func appear() { reloadOptions(); startRendering() }
    func disappear() { stopRendering(); Synth.shared.silenceBeds(); down = false; last = nil }

    private func markDirty(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        let r = (max(0, x0), max(0, y0), min(gw - 1, x1), min(gh - 1, y1))
        if var d = dirty { d.x0 = min(d.x0, r.0); d.y0 = min(d.y0, r.1); d.x1 = max(d.x1, r.2); d.y1 = max(d.y1, r.3); dirty = d } else { dirty = r }
    }

    // MARK: Tools

    /// Press a thumb into the clay: the clay under it is pushed out into a raised rim, and the dent keeps fingerprint ridges.
    private func dent(at p: CGPoint, depth: Float, radius: Float, fingerprint: Bool) {
        let cx = Float(p.x), cy = Float(p.y)
        let reach = radius * 1.9
        let x0 = Int(cx - reach), x1 = Int(cx + reach), y0 = Int(cy - reach), y1 = Int(cy + reach)
        for y in max(0, y0)...min(gh - 1, y1) { for x in max(0, x0)...min(gw - 1, x1) {
            let dx = Float(x) - cx, dy = Float(y) - cy
            let d = hypotf(dx, dy) / radius
            let k = y * gw + x
            if d < 1 {
                let fall = (1 - d * d)
                var target = -depth * fall * (0.55 + 0.45 * fall)
                if fingerprint && prints {
                    let ang = atan2f(dy, dx)
                    target += 0.20 * sinf(d * radius * 1.9 + 1.4 * sinf(ang * 2 + seedAngle)) * fall
                }
                h[k] += (min(h[k], h[k] + target) - h[k]) * 0.9 + (target - min(0, target)) * 0.0
                h[k] = min(h[k], h[k]) ; h[k] += target * 0.0
                h[k] = h[k] * 0.0 + h[k]
                h[k] += 0     // (dent applied below)
            }
        } }
        // apply dent and conserve volume into the rim
        for y in max(0, y0)...min(gh - 1, y1) { for x in max(0, x0)...min(gw - 1, x1) {
            let dx = Float(x) - cx, dy = Float(y) - cy
            let d = hypotf(dx, dy) / radius
            let k = y * gw + x
            if d < 1 {
                let fall = (1 - d * d)
                var dd = -depth * fall * (0.55 + 0.45 * fall)
                if fingerprint && prints { dd += 0.20 * sinf(d * radius * 1.9 + 1.4 * sinf(atan2f(dy, dx) * 2 + seedAngle)) * fall }
                h[k] += dd * 0.7
            } else if d < 1.9 {
                let t = (d - 1.25) / 0.38
                h[k] += depth * 0.55 * expf(-t * t) * 0.8
            }
        } }
        markDirty(x0, y0, x1, y1)
    }

    private func smooth(at p: CGPoint, radius: Float) {
        let cx = Int(p.x), cy = Int(p.y), R = Int(radius)
        let x0 = max(1, cx - R), x1 = min(gw - 2, cx + R), y0 = max(1, cy - R), y1 = min(gh - 2, cy + R)
        guard x0 <= x1, y0 <= y1 else { return }
        var out = [Float](repeating: 0, count: (x1 - x0 + 1) * (y1 - y0 + 1))
        for y in y0...y1 { for x in x0...x1 {
            let k = y * gw + x
            var s: Float = 0
            for dy in -2...2 { for dx in -2...2 { s += h[min(max(y + dy, 0), gh - 1) * gw + min(max(x + dx, 0), gw - 1)] } }
            let d = hypotf(Float(x - cx), Float(y - cy)) / radius
            let w = d < 1 ? (1 - d * d) * 0.55 : 0
            out[(y - y0) * (x1 - x0 + 1) + (x - x0)] = h[k] + (s / 25 - h[k]) * w
        } }
        for y in y0...y1 { for x in x0...x1 { h[y * gw + x] = out[(y - y0) * (x1 - x0 + 1) + (x - x0)] } }
        markDirty(x0, y0, x1, y1)
    }

    private func cut(at p: CGPoint) {
        let cx = Float(p.x), cy = Float(p.y)
        let x0 = Int(cx - 5), x1 = Int(cx + 5), y0 = Int(cy - 5), y1 = Int(cy + 5)
        for y in max(0, y0)...min(gh - 1, y1) { for x in max(0, x0)...min(gw - 1, x1) {
            let d = hypotf(Float(x) - cx, Float(y) - cy)
            let k = y * gw + x
            if d < 1.6 { h[k] += (-3.2 - h[k]) * 0.6 }
            else if d < 4 { h[k] += (0.35 * (1 - (d - 1.6) / 2.4)) * 0.3 }
        } }
        markDirty(x0, y0, x1, y1)
    }

    // MARK: Pointer

    func pointer(_ e: PointerEvent) {
        guard gw > 0 else { return }
        lastEvent = e.timestamp
        let s = Synth.shared
        switch e.phase {
        case .down:
            down = true; last = e.location
            seedAngle = Float.random(in: 0..<6.28)
            if tool == .thumb {
                dent(at: e.location, depth: 2.6, radius: 16, fingerprint: true)
                s.bubble(freq: Float.random(in: 110...220), gain: 0.14, decay: 0.16, sweep: 0.8, send: 0.4, pan: Float(e.location.x / bounds.width - 0.5))
                s.grain(freq: 520, q: 1.0, gain: 0.07, dur: 0.1, send: 0.2, pan: 0, click: 0.4)
                Haptics.shared.play(.levelChange)
            } else if tool == .wire {
                s.grain(freq: 3800, q: 0.8, gain: 0.03, dur: 0.05, send: 0.1, pan: 0, click: 0.3)
            }
        case .up, .exited: down = false; last = nil
        case .dragged:
            guard down, let l = last else { return }
            let dx = e.location.x - l.x, dy = e.location.y - l.y, d = hypot(dx, dy)
            if d < 1.2 { return }
            speed = Float(min(e.speed, 2500))
            let spacing: CGFloat = tool == .thumb ? 2.4 : (tool == .wire ? 1.0 : 3.0)
            let n = max(1, Int(d / spacing))
            for i in 1...n {
                let f = CGFloat(i) / CGFloat(n)
                let pt = CGPoint(x: l.x + dx * f, y: l.y + dy * f)
                switch tool {
                case .thumb: dent(at: pt, depth: 0.55, radius: 13, fingerprint: false)
                case .palm: smooth(at: pt, radius: 26)
                case .wire: cut(at: pt)
                }
            }
            last = e.location
            hapticAccum += d; squelchAccum += d
            if hapticAccum > 30 { hapticAccum = 0; Haptics.shared.play(.alignment) }
            if tool == .thumb && squelchAccum > 55 { squelchAccum = 0; s.bubble(freq: Float.random(in: 220...520), gain: 0.04, decay: 0.05, sweep: 0.6, send: 0.3, pan: 0) }
        default: break
        }
    }

    func demo() {
        let w = bounds.width, hh = bounds.height
        switch tool {
        case .thumb:
            runGesture(duration: 0.05, down: true, path: { _ in CGPoint(x: w * 0.4, y: hh * 0.4) }, handler: { [weak self] e in self?.pointer(e) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.runGesture(duration: 0.9, down: true, path: { t in CGPoint(x: w * (0.25 + 0.5 * t), y: hh * (0.55 + 0.06 * sin(t * 7))) }, handler: { e in self?.pointer(e) })
            }
        default:
            runGesture(duration: 1.0, down: true, path: { t in CGPoint(x: w * (0.2 + 0.6 * t), y: hh * (0.5 + 0.08 * sin(t * 6))) }, handler: { [weak self] e in self?.pointer(e) })
        }
    }

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let tex, gw > 0, let cb = core.queue.makeCommandBuffer() else { return }
        let fdt = Float(dt)
        time += fdt
        if let d = dirty {
            let x0 = max(0, d.x0), y0 = max(0, d.y0), x1 = min(gw - 1, d.x1), y1 = min(gh - 1, d.y1)
            if x1 >= x0 && y1 >= y0 {
                h.withUnsafeBytes { raw in
                    tex.replace(region: MTLRegionMake2D(x0, y0, x1 - x0 + 1, y1 - y0 + 1), mipmapLevel: 0, withBytes: raw.baseAddress! + (y0 * gw + x0) * 4, bytesPerRow: gw * 4)
                }
            }
            dirty = nil
        }
        // sound: a wet, sticky slide while pressing and dragging; a soft swoosh for the palm; a thin hiss for the wire
        let moving = down && CACurrentMediaTime() - lastEvent < 0.12
        energy += ((moving ? min(1, speed / 600) : 0) - energy) * 0.2
        speed *= 0.92
        let s = Synth.shared
        switch tool {
        case .thumb:
            s.bed(0, gain: energy * 0.07, cutoff: 500 + 600 * energy, q: 0.8, type: 0, send: 0.1)
            s.bed(1, gain: energy * 0.03, cutoff: 260, q: 0.5, type: 1, send: 0.05)
        case .palm:
            s.bed(0, gain: energy * 0.10, cutoff: 700 + 900 * energy, q: 0.4, type: 0, send: 0.12)
            s.bed(1, gain: energy * 0.04, cutoff: 300, q: 0.5, type: 1, send: 0.05)
        case .wire:
            s.bed(0, gain: energy * 0.05, cutoff: 4200 + 1500 * energy, q: 1.2, type: 0, send: 0.1)
            s.bed(1, gain: 0, cutoff: 300, q: 0.5, type: 1, send: 0)
        }
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD4<Float> { SIMD4(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2), 1) }
        let col: SIMD4<Float>
        switch clay { case "stoneware": col = lin(0.50, 0.50, 0.52); case "porcelain": col = lin(0.90, 0.88, 0.84); case "dark": col = lin(0.20, 0.13, 0.10); default: col = lin(0.72, 0.36, 0.22) }
        let wet: Float = ["matte": 0.15, "damp": 0.55, "glossy": 1.0][wetness] ?? 1.0
        var u = [SIMD4<Float>](repeating: .zero, count: 4)
        u[0] = SIMD4(Float(size.width), Float(size.height), 0, 0)
        u[1] = col
        u[2] = SIMD4(wet, 1, 0, time)
        u[3] = SIMD4(Float(gw), Float(gh), 0, 0)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: 64, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }
}
