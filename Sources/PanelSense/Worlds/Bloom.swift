import Metal
import QuartzCore

/// HDR scene + small bloom chain for the luminous worlds.
/// Worlds draw additively into `scene` (rgba16Float); `composite` blurs, adds the bloom and tone maps to the drawable.
@MainActor
final class BloomChain {
    private let core = MetalCore.shared
    private let lib: MTLLibrary
    private let downPSO: MTLRenderPipelineState
    private let blurPSO: MTLRenderPipelineState
    private let compPSO: MTLRenderPipelineState
    private(set) var scene: MTLTexture?
    private var b1: MTLTexture?, b2: MTLTexture?, t2: MTLTexture?, b3: MTLTexture?, t3: MTLTexture?
    var strength = SIMD4<Float>(0.5, 0.7, 1.0, 0)     // b2 weight, b3 weight, exposure, vignette

    private static let source = MetalCore.common + """
    struct BU { float4 a; };
    fragment float4 downFrag(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 e = 1.0 / float2(t.get_width(), t.get_height());
        float3 c = t.sample(s, in.uv + e * float2(-.5, -.5)).rgb + t.sample(s, in.uv + e * float2(.5, -.5)).rgb
                 + t.sample(s, in.uv + e * float2(-.5, .5)).rgb + t.sample(s, in.uv + e * float2(.5, .5)).rgb;
        return float4(c * .25, 1);
    }
    fragment float4 blurFrag(VOut in [[stage_in]], constant BU& U [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float2 d = U.a.xy / float2(t.get_width(), t.get_height());
        const float w[5] = {0.2270270, 0.1945946, 0.1216216, 0.0540541, 0.0162162};
        float3 c = t.sample(s, in.uv).rgb * w[0];
        for (int i = 1; i < 5; i++) {
            c += t.sample(s, in.uv + d * float(i) * 1.35).rgb * w[i];
            c += t.sample(s, in.uv - d * float(i) * 1.35).rgb * w[i];
        }
        return float4(c, 1);
    }
    fragment float4 compFrag(VOut in [[stage_in]], constant BU& U [[buffer(0)]], constant float4& K [[buffer(1)]],
                             texture2d<float> scene [[texture(0)]], texture2d<float> b2 [[texture(1)]], texture2d<float> b3 [[texture(2)]]) {
        constexpr sampler s(address::clamp_to_edge, filter::linear);
        float3 c = scene.sample(s, in.uv).rgb + b2.sample(s, in.uv).rgb * K.x + b3.sample(s, in.uv).rgb * K.y;
        c = 1.0 - exp(-c * K.z);
        float2 v = in.uv - .5;
        c *= 1.0 - K.w * smoothstep(.25, .9, length(v * float2(1.5, 1.0)));
        c += (hash21(in.pos.xy + U.a.z) - .5) / 255.0;
        return float4(c, 1);
    }
    """

    init() {
        lib = core.library("bloom", source: Self.source)
        downPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "downFrag", format: .rgba16Float)
        blurPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "blurFrag", format: .rgba16Float)
        compPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "compFrag")
    }

    private func tex(_ w: Int, _ h: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        return core.device.makeTexture(descriptor: d)!
    }

    func resize(pixelWidth w: Int, height h: Int) {
        scene = tex(w, h)
        b1 = tex(w / 2, h / 2)
        b2 = tex(w / 4, h / 4); t2 = tex(w / 4, h / 4)
        b3 = tex(w / 8, h / 8); t3 = tex(w / 8, h / 8)
    }

    func scenePass(clear: Bool = true) -> MTLRenderPassDescriptor {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = scene
        p.colorAttachments[0].loadAction = clear ? .clear : .load
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        p.colorAttachments[0].storeAction = .store
        return p
    }

    private func pass(_ cb: MTLCommandBuffer, _ target: MTLTexture, _ pso: MTLRenderPipelineState, input: MTLTexture, dir: SIMD2<Float>? = nil) {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = target
        p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor: p)!
        e.setRenderPipelineState(pso)
        if var d = dir { var u = SIMD4<Float>(d.x, d.y, 0, 0); _ = d; d = .zero; e.setFragmentBytes(&u, length: 16, index: 0) }
        e.setFragmentTexture(input, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    func composite(_ cb: MTLCommandBuffer, to drawable: CAMetalDrawable, time: Float) {
        guard let scene, let b1, let b2, let t2, let b3, let t3 else { return }
        pass(cb, b1, downPSO, input: scene)
        pass(cb, b2, downPSO, input: b1)
        pass(cb, t2, blurPSO, input: b2, dir: SIMD2(1, 0)); pass(cb, b2, blurPSO, input: t2, dir: SIMD2(0, 1))
        pass(cb, b3, downPSO, input: b2)
        pass(cb, t3, blurPSO, input: b3, dir: SIMD2(1, 0)); pass(cb, b3, blurPSO, input: t3, dir: SIMD2(0, 1))
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = drawable.texture
        p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor: p)!
        e.setRenderPipelineState(compPSO)
        var u = SIMD4<Float>(0, 0, time, 0); var k = strength
        e.setFragmentBytes(&u, length: 16, index: 0)
        e.setFragmentBytes(&k, length: 16, index: 1)
        e.setFragmentTexture(scene, index: 0); e.setFragmentTexture(b2, index: 1); e.setFragmentTexture(b3, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }
}

/// Shared soft-sprite shaders for glow halos, discs and rings (additive into the HDR scene).
enum GlowShaders {
    static let source = """
    struct GlowInst {
        float2 pos; float radius; float intensity;
        float4 color;
        float4 param;      // x: kind (0 halo, 1 disc, 2 ring), y: softness / ring width
    };
    struct GlowU { float4 view; };
    struct GV { float4 pos [[position]]; float2 c; float4 color; float intensity; float4 param; };
    constant float2 GQ[6] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,-1), float2(1,1), float2(-1,1) };
    vertex GV glowVert(uint vid [[vertex_id]], uint iid [[instance_id]], constant GlowInst* inst [[buffer(0)]], constant GlowU& U [[buffer(1)]]) {
        GlowInst g = inst[iid];
        float2 c = GQ[vid];
        float2 p = g.pos + c * g.radius;
        GV o;
        o.pos = float4(p.x / U.view.x * 2.0 - 1.0, 1.0 - p.y / U.view.y * 2.0, 0, 1);
        o.c = c; o.color = g.color; o.intensity = g.intensity; o.param = g.param;
        return o;
    }
    fragment float4 glowFrag(GV in [[stage_in]]) {
        float r = length(in.c);
        if (r >= 1.0) discard_fragment();
        float f;
        int kind = int(in.param.x + .5);
        if (kind == 0) { f = pow(1.0 - r, in.param.y); f *= f; }
        else if (kind == 1) { f = smoothstep(1.0, 1.0 - max(in.param.y, .05), r); }
        else { float w = max(in.param.y, .02); f = exp(-pow((r - (1.0 - w * 2.0)) / w, 2.0)); }
        return float4(in.color.rgb * (f * in.intensity), 1.0);
    }
    """
}

struct GlowInst {
    var pos = SIMD2<Float>(0, 0)
    var radius: Float = 10
    var intensity: Float = 1
    var color = SIMD4<Float>(1, 1, 1, 1)
    var param = SIMD4<Float>(0, 2, 0, 0)
}

/// Builds a ring of instance buffers and draws glow sprites.
@MainActor
final class GlowBatch {
    private var buffers: [MTLBuffer] = []
    private var index = 0
    private let capacity: Int
    var items: [GlowInst] = []
    private let pso: MTLRenderPipelineState

    init(capacity: Int, library: MTLLibrary) {
        self.capacity = capacity
        for _ in 0..<3 { buffers.append(MetalCore.shared.device.makeBuffer(length: capacity * MemoryLayout<GlowInst>.stride, options: .storageModeShared)!) }
        pso = MetalCore.shared.pipeline(library, vertex: "glowVert", fragment: "glowFrag", format: .rgba16Float, blend: true)
        items.reserveCapacity(capacity)
    }
    func reset() { items.removeAll(keepingCapacity: true) }
    func add(_ g: GlowInst) { if items.count < capacity { items.append(g) } }

    func encode(_ enc: MTLRenderCommandEncoder, view: SIMD2<Float>) {
        guard !items.isEmpty else { return }
        index = (index + 1) % buffers.count
        let b = buffers[index]
        items.withUnsafeBytes { b.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        enc.setRenderPipelineState(pso)
        enc.setVertexBuffer(b, offset: 0, index: 0)
        var u = SIMD4<Float>(view.x, view.y, 0, 0)
        enc.setVertexBytes(&u, length: 16, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: items.count)
    }
}
