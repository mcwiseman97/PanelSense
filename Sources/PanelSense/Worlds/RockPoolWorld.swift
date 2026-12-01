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
    override var defaultClarity: Double { 0.2 }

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
        if c != countKey || builtLayout.isEmpty { countKey = c; layoutAnemones(); rebuilt = true }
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
