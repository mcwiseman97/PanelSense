import AppKit
import Metal
import simd
import QuartzCore

private let anemoneSrc = """
#include <metal_stdlib>
using namespace metal;
struct AI { float2 pos; float radius; float alpha; float4 color; };
struct AV { float4 pos [[position]]; float2 c; float4 color; float alpha; };
constant float2 AQ[6] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,-1), float2(1,1), float2(-1,1) };
vertex AV aVert(uint vid [[vertex_id]], uint iid [[instance_id]], constant AI* inst [[buffer(0)]], constant float2& view [[buffer(1)]]) {
    AI a = inst[iid]; float2 c = AQ[vid]; float2 p = a.pos + c * a.radius;
    AV o; o.pos = float4(p.x / view.x * 2.0 - 1.0, 1.0 - p.y / view.y * 2.0, 0, 1); o.c = c; o.color = a.color; o.alpha = a.alpha; return o;
}
fragment float4 aFrag(AV in [[stage_in]]) {
    float r = length(in.c); if (r >= 1.0) discard_fragment();
    float a = in.alpha * smoothstep(1.0, .55, r);
    return float4(in.color.rgb * a, a);
}
"""

private struct AInst { var pos: SIMD2<Float>; var radius: Float; var alpha: Float; var color: SIMD4<Float> }

@MainActor
final class RockPoolView: WaterView, WorldView {
    override var bedOverride: Int? { 3 }
    override var defaultClarity: Double { 0.04 }
    override func tweakLight(_ u: inout WaterUniforms) {
        u.sunCol.w *= 1.0          // bright, crisp caustic net across the rock
        u.skyTop.w = 8; u.tint.w *= 1.1           // a brighter, more saturated bed
    }

    private struct Fish { var x: Float, y: Float, heading: Float, speed: Float, size: Float, kind: Int, phase: Float, turn: Float, startle: Float }
    private struct Blade { var x: Float, y: Float, ang: Float, len: Float, phase: Float, hue: Float }
    private struct Crab { var x: Float, y: Float, heading: Float, hide: Float, hidden: Bool, pause: Float, walk: Float, phase: Float }
    private var fish: [Fish] = []
    private var blades: [Blade] = []
    private var crab = Crab(x: 0, y: 0, heading: 0, hide: 0, hidden: false, pause: 1, walk: 0, phase: 0)
    private var fishKey = "few", kelpKey = "some", crabOn = true
    private var lastPoke: Float = 0
    private var lastSquirt: Float = 0

    private struct Anemone { var x: Float, y: Float, r: Float, open: Float = 1, target: Float = 1, phase: Float, wasOpen = true, hue: Float }
    private var anemones: [Anemone] = []
    private var apso: MTLRenderPipelineState?
    private var abuf: MTLBuffer?
    private var dynSize = (0, 0)
    private var tint = "pink", countKey = "some"
    private var builtLayout = ""
    private var ptime: Float = 0
    private var touch: CGPoint?

    @discardableResult
    override func reloadOptions() -> Bool {
        var rebuilt = super.reloadOptions()
        tint = options.string("tint", "pink")
        let c = options.string("anemones", "some")
        let f = options.string("fish", "few"), k = options.string("kelp", "some"), cr = options.string("crab", "on") == "on"
        if c != countKey || f != fishKey || k != kelpKey || builtLayout.isEmpty { countKey = c; fishKey = f; kelpKey = k; layoutAnemones(); rebuilt = true }
        crabOn = cr
        return rebuilt
    }

    override func sizeChanged(_ s: CGSize) { super.sizeChanged(s); layoutAnemones() }

    private func layoutAnemones() {
        guard bounds.width > 10 else { return }
        builtLayout = countKey
        let n = ["few": 4, "some": 7, "many": 11][countKey] ?? 7
        let W = Float(bounds.width), H = Float(bounds.height)
        var rng = SystemRandomNumberGenerator()
        var list: [Anemone] = []
        var tries = 0
        while list.count < n && tries < 400 {
            tries += 1
            let r = Float.random(in: 24...40, using: &rng)
            let x = Float.random(in: (r + 14)...(W - r - 14), using: &rng), y = Float.random(in: 110...(H - 150), using: &rng)
            if list.contains(where: { hypotf($0.x - x, $0.y - y) < ($0.r + r) * 1.6 }) { continue }
            list.append(Anemone(x: x, y: y, r: r, phase: Float.random(in: 0..<6.28), hue: Float.random(in: -0.08...0.08)))
        }
        anemones = list
        // seaweed grows between the anemones; fish and the crab start somewhere open
        let nb = 0                                  // no seaweed
        blades = []
        for _ in 0..<nb {
            var cx = Float.random(in: 20...(W - 20)), cy = Float.random(in: 100...(H - 140))
            for _ in 0..<12 where list.contains(where: { hypotf($0.x - cx, $0.y - cy) < $0.r * 1.7 }) { cx = Float.random(in: 20...(W - 20)); cy = Float.random(in: 100...(H - 140)) }
            for _ in 0..<Int.random(in: 3...5) {
                blades.append(Blade(x: cx + Float.random(in: -9...9), y: cy + Float.random(in: -6...6), ang: Float.random(in: 0..<6.28), len: Float.random(in: 62...120), phase: Float.random(in: 0..<6.28), hue: Float.random(in: 0...1)))
            }
        }
        let nf = ["none": 0, "few": 4, "shoal": 9][fishKey] ?? 4
        fish = (0..<nf).map { i in Fish(x: Float.random(in: 40...(W - 40)), y: Float.random(in: 120...(H - 160)), heading: Float.random(in: 0..<6.28), speed: 38, size: Float.random(in: 17...27), kind: i % 3, phase: Float.random(in: 0..<6.28), turn: 0, startle: 0) }
        crab = Crab(x: W * 0.3, y: H * 0.62, heading: 0.4, hide: 0, hidden: false, pause: 1, walk: 0, phase: 0)
    }

    override func pointer(_ e: PointerEvent) {
        super.pointer(e)
        switch e.phase {
        case .exited: touch = nil
        default: touch = e.location
        }
    }

    override func demo() {
        let w = bounds.width, h = bounds.height
        let target = anemones.first.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) } ?? CGPoint(x: w / 2, y: h / 2)
        runGesture(duration: 1.1, down: false, path: { t in CGPoint(x: target.x - 90 + 180 * CGFloat(t), y: target.y + 8 * CGFloat(sin(t * 6))) }, handler: { [weak self] e in self?.pointer(e) })
    }

    private func colors() -> (SIMD3<Float>, SIMD3<Float>) {
        func lin(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3(powf(r, 2.2), powf(g, 2.2), powf(b, 2.2)) }
        switch tint {
        case "green": return (lin(0.10, 0.50, 0.28), lin(0.75, 1.0, 0.60))
        case "orange": return (lin(0.90, 0.36, 0.10), lin(1.0, 0.88, 0.50))
        case "violet": return (lin(0.45, 0.22, 0.75), lin(0.88, 0.74, 1.0))
        default: return (lin(0.82, 0.20, 0.42), lin(1.0, 0.74, 0.86))
        }
    }

    override func prepareFrame(_ cb: MTLCommandBuffer, dt: Double) {
        guard bounds.width > 10 else { return }
        let fdt = min(Float(dt), 0.033)
        ptime += fdt
        let scale = Int(min(pixelScale, 2))
        let w = Int(bounds.width) * scale, h = Int(bounds.height) * scale
        if dynTex == nil || dynSize != (w, h) {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
            dynTex = core.device.makeTexture(descriptor: d); dynSize = (w, h)
        }
        if apso == nil {
            let lib = core.library("anemone", source: anemoneSrc)
            apso = core.pipeline(lib, vertex: "aVert", fragment: "aFrag", format: .rgba8Unorm_srgb, premultiplied: true)
            abuf = core.device.makeBuffer(length: 4000 * MemoryLayout<AInst>.stride, options: .storageModeShared)
        }
        guard let dynTex, let apso, let abuf else { return }
        let (base, tip) = colors()
        var inst: [AInst] = []
        let N = 22, M = 6
        for i in anemones.indices {
            var a = anemones[i]
            // a touch makes it close; it opens again slowly
            var near = false
            if let t = touch { near = hypotf(Float(t.x) - a.x, Float(t.y) - a.y) < a.r * 1.5 }
            // ripples from the pool shake it a little: sample the wave height under it
            var wave: Float = 0
            if let sim { wave = sim.height(gx: a.x / Float(bounds.width) * Float(sim.w), gy: a.y / Float(bounds.height) * Float(sim.h)) }
            if near { a.target = 0 } else if abs(wave) > 1.2 { a.target = min(a.target, 0.45) } else { a.target = 1 }
            let rate: Float = a.target < a.open ? 9 : 0.45
            a.open += (a.target - a.open) * min(1, fdt * rate)
            if a.wasOpen && a.open < 0.35 {
                a.wasOpen = false
                Synth.shared.bubble(freq: Float.random(in: 160...300), gain: 0.10, decay: 0.12, sweep: 0.5, send: 0.5, pan: (a.x / Float(bounds.width) - 0.5))
                Synth.shared.grain(freq: 900, q: 1.5, gain: 0.03, dur: 0.05, send: 0.3, pan: 0, click: 0.5)
                Haptics.shared.play(.levelChange)
            } else if !a.wasOpen && a.open > 0.75 { a.wasOpen = true; Synth.shared.bubble(freq: Float.random(in: 420...600), gain: 0.04, decay: 0.07, sweep: 0.4, send: 0.5, pan: (a.x / Float(bounds.width) - 0.5)) }
            anemones[i] = a

            let o = a.open
            let breathe = 1 + 0.04 * sinf(ptime * 1.1 + a.phase)
            let reach = a.r * (0.30 + 0.80 * o) * breathe
            // contact shadow and the pale column the animal sits on
            inst.append(AInst(pos: SIMD2(a.x + 3, a.y + 4), radius: a.r * 1.25, alpha: 0.45, color: SIMD4(0.01, 0.01, 0.01, 1)))
            inst.append(AInst(pos: SIMD2(a.x, a.y), radius: a.r * 0.62, alpha: 0.95, color: SIMD4(base * 0.45, 1)))
            for k in 0..<N {
                let ang = Float(k) / Float(N) * 2 * .pi + a.phase * 0.2 + (Float(k % 2) * 0.07)
                let dx = cosf(ang), dy = sinf(ang)
                for j in 0..<M {
                    let f = Float(j + 1) / Float(M)
                    // tentacles sway with a slow current and with the ripples passing through
                    let sway = (sinf(ptime * 1.4 + a.phase + Float(k) * 0.8 + f * 2.2) * 0.22 + wave * 0.12) * f * a.r * 0.5
                    let rad = a.r * 0.18 + reach * f * (0.9 + 0.2 * sinf(Float(k) * 2.3 + a.phase))
                    let px = a.x + dx * rad - dy * sway, py = a.y + dy * rad + dx * sway
                    let col = base * (1 - f) + tip * f
                    let r = a.r * (0.15 - 0.075 * f) * (0.75 + 0.25 * o)
                    inst.append(AInst(pos: SIMD2(px, py), radius: r + 1.4, alpha: 0.92, color: SIMD4(col * (0.6 + 0.5 * f), 1)))
                    if j == M - 1 { inst.append(AInst(pos: SIMD2(px, py), radius: r * 0.7, alpha: 0.9, color: SIMD4(tip * 1.1, 1))) }
                }
            }
            // the mouth
            inst.append(AInst(pos: SIMD2(a.x, a.y), radius: a.r * (0.17 + 0.07 * o), alpha: 0.95, color: SIMD4(0.03, 0.01, 0.02, 1)))
        }
        // ---- seaweed: soft blades that sway with the current, the ripples and the cursor ----
        let Wf = Float(bounds.width), Hf = Float(bounds.height)
        for b in blades {
            var x = b.x, y = b.y
            var ang = b.ang
            var wave: Float = 0
            if let sim { wave = sim.height(gx: x / Wf * Float(sim.w), gy: y / Hf * Float(sim.h)) }
            let push: Float = { guard let t = touch else { return 0 }; let d = hypotf(Float(t.x) - x, Float(t.y) - y); return d < 120 ? (1 - d / 120) : 0 }()
            let segs = 22
            let seg = b.len / Float(segs)
            for j in 0..<segs {
                let f = Float(j) / Float(segs - 1)
                ang += (sinf(ptime * 0.9 + b.phase + f * 2.4) * 0.16 + wave * 0.05 + push * 0.4 * sinf(ptime * 7 + f * 3)) * (0.4 + f)
                x += cosf(ang) * seg * 0.95; y += sinf(ang) * seg * 0.95
                let col = SIMD3<Float>(0.05, 0.26, 0.07) * (1 - f) + (b.hue > 0.5 ? SIMD3<Float>(0.62, 0.52, 0.10) : SIMD3<Float>(0.30, 0.55, 0.12)) * f
                let r = (6.2 - 4.0 * f)
                inst.append(AInst(pos: SIMD2(x + 6, y + 9), radius: r + 1.5, alpha: 0.22, color: SIMD4(0.01, 0.01, 0.01, 1)))
                inst.append(AInst(pos: SIMD2(x, y), radius: r, alpha: 0.95, color: SIMD4(col, 1)))
                if j % 3 == 0 { inst.append(AInst(pos: SIMD2(x - r * 0.3, y - r * 0.3), radius: r * 0.45, alpha: 0.5, color: SIMD4(col * 1.7, 1))) }
            }
        }
        // ---- the hermit crab: wanders over the rock, tucks into its shell when something comes close ----
        if crabOn, bounds.width > 10 {
            var c = crab
            c.phase += fdt
            var danger = false
            if let t = touch, hypotf(Float(t.x) - c.x, Float(t.y) - c.y) < 90 { danger = true }
            if let sim, abs(sim.height(gx: c.x / Wf * Float(sim.w), gy: c.y / Hf * Float(sim.h))) > 1.4 { danger = true }
            if danger { c.hide = min(1, c.hide + fdt * 7); c.pause = 2.2; if !c.hidden { c.hidden = true; Synth.shared.grain(freq: 1400, q: 2.0, gain: 0.05, dur: 0.03, send: 0.3, pan: 0, click: 1.0); Haptics.shared.play(.generic) } }
            else if c.pause > 0 { c.pause -= fdt; if c.pause <= 0 { c.hidden = false } }
            if !c.hidden { c.hide = max(0, c.hide - fdt * 1.2) }
            if !c.hidden && c.hide < 0.3 {
                c.walk -= fdt
                if c.walk <= 0 { c.heading += Float.random(in: -1.2...1.2); c.walk = Float.random(in: 1.2...3.5); c.pause = Float.random(in: 0.2...1.4) }
                if c.pause > 0 { c.pause -= fdt } else {
                    c.x += cosf(c.heading) * 16 * fdt; c.y += sinf(c.heading) * 16 * fdt
                    if c.x < 40 || c.x > Wf - 40 || c.y < 120 || c.y > Hf - 160 { c.heading = atan2f(Hf * 0.5 - c.y, Wf * 0.5 - c.x) }
                }
            }
            crab = c
            let o = 1 - c.hide
            let dir = SIMD2<Float>(cosf(c.heading), sinf(c.heading)), per = SIMD2<Float>(-dir.y, dir.x)
            let pos = SIMD2<Float>(c.x, c.y)
            inst.append(AInst(pos: pos + SIMD2(7, 10), radius: 17, alpha: 0.35, color: SIMD4(0.01, 0.01, 0.01, 1)))
            if o > 0.05 {
                let walking: Float = (c.pause <= 0 && !c.hidden) ? 1 : 0
                for side in [-1, 1] as [Float] { for k in 0..<3 {
                    let step = sinf(c.phase * 9 + Float(k) * 2.1 + side) * 3 * walking
                    let lp = pos - dir * (Float(k) * 5 - 6) + per * side * (10 + 3 * o) + dir * step
                    inst.append(AInst(pos: lp, radius: 2.4 * o, alpha: 0.95, color: SIMD4(0.85, 0.35, 0.12, 1)))
                } }
                let head = pos + dir * 13 * o
                inst.append(AInst(pos: head, radius: 5.5 * o, alpha: 0.95, color: SIMD4(0.9, 0.38, 0.14, 1)))
                for side in [-1, 1] as [Float] { inst.append(AInst(pos: head + dir * 6 * o + per * side * 7 * o, radius: 4 * o, alpha: 0.95, color: SIMD4(0.95, 0.5, 0.2, 1))) }
            }
            // the shell: a cream spiral with rosy bands
            inst.append(AInst(pos: pos - dir * 3, radius: 14, alpha: 0.98, color: SIMD4(0.72, 0.60, 0.46, 1)))
            inst.append(AInst(pos: pos - dir * 5, radius: 9.5, alpha: 0.9, color: SIMD4(0.62, 0.30, 0.32, 1)))
            inst.append(AInst(pos: pos - dir * 6 + per * 2, radius: 5, alpha: 0.9, color: SIMD4(0.85, 0.72, 0.58, 1)))
            inst.append(AInst(pos: pos - dir * 9 - per * 3, radius: 3.2, alpha: 0.8, color: SIMD4(0.5, 0.22, 0.26, 1)))
        }
        // ---- fish: wander in slow arcs, scatter from the cursor and from ripples ----
        for i in fish.indices {
            var f = fish[i]
            f.phase += fdt * (4 + f.speed * 0.05)
            var flee = false
            if let t = touch {
                let dx = f.x - Float(t.x), dy = f.y - Float(t.y), d = hypotf(dx, dy)
                if d < 150 {
                    flee = true
                    let want = atan2f(dy, dx); var diff = want - f.heading
                    while diff > .pi { diff -= 2 * .pi }; while diff < -.pi { diff += 2 * .pi }
                    f.heading += diff * min(1, fdt * 8)
                    f.speed += (240 - f.speed) * min(1, fdt * 6)
                    if f.startle <= 0 && f.speed > 120 {
                        f.startle = 1.2
                        if ptime - lastSquirt > 0.12 { lastSquirt = ptime; Synth.shared.bubble(freq: Float.random(in: 500...900), gain: 0.04, decay: 0.05, sweep: 0.5, send: 0.5, pan: f.x / Wf - 0.5); Haptics.shared.play(.generic) }
                        if let sim { sim.poke(gx: f.x / Wf * Float(sim.w), gy: f.y / Hf * Float(sim.h), amp: 0.5, radius: 2.5) }
                    }
                }
            }
            f.startle = max(0, f.startle - fdt)
            if !flee {
                f.turn += (Float.random(in: -1...1) - f.turn) * min(1, fdt * 1.2)
                f.heading += f.turn * fdt * 1.1
                f.speed += (36 + 8 * sinf(f.phase * 0.2) - f.speed) * min(1, fdt * 1.5)
            }
            if f.x < 30 || f.x > Wf - 30 || f.y < 100 || f.y > Hf - 150 {
                let want = atan2f(Hf * 0.5 - f.y, Wf * 0.5 - f.x); var diff = want - f.heading
                while diff > .pi { diff -= 2 * .pi }; while diff < -.pi { diff += 2 * .pi }
                f.heading += diff * min(1, fdt * 2.5)
            }
            f.x += cosf(f.heading) * f.speed * fdt; f.y += sinf(f.heading) * f.speed * fdt
            fish[i] = f
            let dir = SIMD2<Float>(cosf(f.heading), sinf(f.heading)), per = SIMD2<Float>(-dir.y, dir.x)
            let back: SIMD3<Float>, belly: SIMD3<Float>
            switch f.kind { case 0: back = SIMD3(0.10, 0.20, 0.34); belly = SIMD3(0.82, 0.88, 0.92)
            case 1: back = SIMD3(0.85, 0.30, 0.06); belly = SIMD3(1.0, 0.72, 0.3)
            default: back = SIMD3(0.55, 0.42, 0.10); belly = SIMD3(0.95, 0.85, 0.5) }
            let n = 18
            let wag: Float = 0.25 + 0.5 * min(1, f.speed / 200)
            for pass in 0..<2 {
                for k in 0..<n {
                    let t = Float(k) / Float(n - 1)
                    let sway = sinf(f.phase - t * 3.2) * f.size * wag * t * t * 1.4
                    var pos = SIMD2<Float>(f.x, f.y) - dir * t * f.size * 2.6 + per * sway
                    let r = f.size * (0.52 * sinf(.pi * min(1, 0.22 + 0.78 * (1 - t) * 1.05)) + 0.10)
                    if pass == 0 { pos += SIMD2(12, 17); inst.append(AInst(pos: pos, radius: r + 1.5, alpha: 0.30, color: SIMD4(0.01, 0.01, 0.01, 1))) }
                    else {
                        let col = back * (1 - 0.3 * t) 
                        inst.append(AInst(pos: pos, radius: r, alpha: 0.98, color: SIMD4(col, 1)))
                        inst.append(AInst(pos: pos - per * r * 0.35, radius: r * 0.55, alpha: 0.75, color: SIMD4(belly, 1)))
                    }
                }
            }
            // forked tail and the eye
            let tailBase = SIMD2<Float>(f.x, f.y) - dir * f.size * 2.6 + per * sinf(f.phase - 3.2) * f.size * wag * 1.4
            for side in [-1, 1] as [Float] { inst.append(AInst(pos: tailBase - dir * f.size * 0.5 + per * side * f.size * 0.35, radius: f.size * 0.3, alpha: 0.9, color: SIMD4(back * 1.2, 1))) }
            inst.append(AInst(pos: SIMD2(f.x, f.y) + dir * f.size * 0.12 + per * f.size * 0.22, radius: f.size * 0.11, alpha: 1, color: SIMD4(0.02, 0.02, 0.03, 1)))
        }
        if inst.count > 4000 { inst.removeLast(inst.count - 4000) }
        inst.withUnsafeBytes { abuf.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dynTex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(apso)
        enc.setVertexBuffer(abuf, offset: 0, index: 0)
        var view = SIMD2<Float>(Float(bounds.width), Float(bounds.height))
        enc.setVertexBytes(&view, length: 8, index: 1)
        if !inst.isEmpty { enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: inst.count) }
        enc.endEncoding()
    }
}
