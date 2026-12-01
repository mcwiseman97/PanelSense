import AppKit
import Metal
import QuartzCore
import simd

/// Real renders for the Settings window: a thumbnail of each world (the actual world, driven offscreen
/// with a scripted gesture) and tiny swatches of beds, grounds and leaves, drawn with the same shaders.
@MainActor
final class RenderService: ObservableObject {
    static let shared = RenderService()
    @Published private(set) var thumbs: [WorldID: NSImage] = [:]
    @Published private(set) var swatches: [String: NSImage] = [:]
    private var generating = Set<WorldID>()
    private var pending: [WorldID] = []
    private var debounce: [WorldID: Timer] = [:]
    private let version = 2
    private let core = MetalCore.shared

    private var cacheDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PanelSense/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func file(_ w: WorldID) -> URL { cacheDir.appendingPathComponent("\(w.rawValue)-v\(version).png") }

    // MARK: World thumbnails

    func loadThumbnails() {
        for w in WorldID.allCases where thumbs[w] == nil {
            if let img = NSImage(contentsOf: file(w)) { thumbs[w] = img } else { queue(w) }
        }
    }

    /// Re-render one world's thumbnail shortly after its options change.
    func invalidate(_ w: WorldID) {
        debounce[w]?.invalidate()
        debounce[w] = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.queue(w) }
        }
    }

    private func queue(_ w: WorldID) {
        guard !generating.contains(w), !pending.contains(w) else { return }
        pending.append(w)
        if generating.isEmpty { drain() }
    }

    private func drain() {
        guard generating.isEmpty, !pending.isEmpty else { return }
        let w = pending.removeFirst()
        generating.insert(w)
        Task { @MainActor in
            await self.generate(w)
            self.generating.remove(w)
            self.drain()
        }
    }

    private func generate(_ id: WorldID) async {
        let side: CGFloat = 260
        let wasSuppressed = Synth.shared.suppressed
        Synth.shared.suppressed = true
        defer { Synth.shared.suppressed = wasSuppressed }
        let world = WorldRegistry.make(id)
        let v = world.makeView(settings: WorldSettings(world: id, store: Settings.shared))
        guard let view = v as? MetalSurfaceView else { return }
        view.frame = CGRect(x: 0, y: 0, width: side, height: side)
        view.captureMode = true
        view.layoutSubtreeIfNeeded()
        view.layout()
        world.appear()
        view.stopRendering()
        var waited = 0
        while !view.isReady && waited < 80 { try? await Task.sleep(nanoseconds: 25_000_000); waited += 1 }

        var t: TimeInterval = 0
        func ptr(_ x: CGFloat, _ y: CGFloat, _ vx: CGFloat, _ vy: CGFloat, _ phase: PointerPhase, down: Bool = false) {
            t += 1.0 / 60
            world.pointer(PointerEvent(location: CGPoint(x: x, y: y), velocity: CGVector(dx: vx, dy: vy), pressure: phase == .moved ? 0 : 0.6, phase: phase, isDown: down, timestamp: t))
        }
        var tex: MTLTexture?
        func frame() { tex = view.renderOffscreen(dt: 1.0 / 60) ?? tex }
        func idle(_ n: Int) { for _ in 0..<n { frame() } }

        switch id {
        case .leaves:
            idle(6)
            for i in 0..<46 { let f = CGFloat(i) / 45; ptr(20 + 220 * f, 70 + 120 * f + 36 * sin(f * 8), 1500, 400, .moved); frame() }
            for i in 0..<26 { let f = CGFloat(i) / 25; ptr(240 - 200 * f, 150 + 50 * sin(f * 6), -1300, 100, .moved); frame() }
            ptr(0, 0, 0, 0, .exited); idle(22)
        case .water:
            idle(4)
            ptr(150, 90, 0, 0, .down, down: true); idle(2); ptr(150, 90, 0, 0, .up)
            ptr(70, 170, 0, 0, .down, down: true); idle(3); ptr(70, 170, 0, 0, .up)
            for i in 0..<36 { let f = CGFloat(i) / 35; ptr(40 + 190 * f, 215 - 70 * sin(f * 3), 800, -200, .moved); frame() }
            ptr(0, 0, 0, 0, .exited); idle(50)
        case .sand:
            idle(3)
            for row in 0..<3 {
                let y0 = 70 + CGFloat(row) * 62
                ptr(14, y0, 0, 0, .down, down: true)
                for i in 0..<40 { let f = CGFloat(i) / 39; ptr(14 + 232 * f, y0 + 30 * sin(f * 5 + CGFloat(row)), 700, 100, .dragged, down: true); frame() }
                ptr(246, y0, 0, 0, .up)
            }
            ptr(0, 0, 0, 0, .exited); idle(4)
        case .tide:
            idle(10)
            for i in 0..<44 { let f = CGFloat(i) / 43; ptr(30 + 200 * f, 200 - 140 * f + 24 * sin(f * 9), 1700, -900, .moved); frame() }
            idle(14)
        case .harp:
            idle(4)
            for (i, y) in [60.0, 120, 180, 100].enumerated() {
                for k in 0..<12 { let f = CGFloat(k) / 11; let x = i % 2 == 0 ? 8 + 244 * f : 252 - 244 * f; ptr(x, y, i % 2 == 0 ? 1600 : -1600, 0, .moved); frame() }
                idle(3)
            }
            ptr(0, 0, 0, 0, .exited); idle(5)
        case .candle, .frost, .snow, .smoke, .mercury, .pendulum, .moss, .rockpool, .clay, .origami:
            idle(8)
            for i in 0..<40 { let f = CGFloat(i) / 39; ptr(30 + 200 * f, 70 + 120 * f + 30 * sin(f * 7), 1200, 300, .moved); frame() }
            idle(10)
        case .dots:
            idle(4)
            for i in 0..<22 { ptr(130 + CGFloat(i) * 0.4, 128, 60, 0, .moved); frame() }
            ptr(130, 128, 0, 0, .down, down: true); idle(1); ptr(130, 128, 0, 0, .up)
            for i in 0..<36 { ptr(130 + CGFloat(i) * 0.3, 128, 20, 0, .moved); frame() }
        }
        world.disappear()
        if let tex, let img = image(from: tex, scale: view.pixelScale) {
            thumbs[id] = img
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: file(id), options: .atomic)
            }
        }
    }

    private func image(from tex: MTLTexture, scale: CGFloat) -> NSImage? {
        let w = tex.width, h = tex.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: CGFloat(w) / scale, height: CGFloat(h) / scale))
    }

    // MARK: Swatches

    /// Key format: "bed.pebbles", "ground.forest", "leaf.peak"
    func swatch(_ key: String) -> NSImage? {
        if let s = swatches[key] { return s }
        let img: NSImage?
        if key.hasPrefix("bed.") { img = renderShader(lib: "water", source: WaterShaders.source, fragment: "bedFrag", type: ["pebbles": 0, "sand": 1, "slate": 2][String(key.dropFirst(4))] ?? 0, kind: .bed) }
        else if key.hasPrefix("ground.") { img = renderShader(lib: "leaves", source: LeafShaders.source, fragment: "floorFrag", type: ["forest": 0, "stone": 1, "moss": 2][String(key.dropFirst(7))] ?? 0, kind: .floor) }
        else if key.hasPrefix("leaf.") { img = renderLeaf(String(key.dropFirst(5))) }
        else { img = nil }
        if let img { DispatchQueue.main.async { self.swatches[key] = img } }
        return img
    }

    private enum ShaderKind { case bed, floor }
    private func renderShader(lib name: String, source: String, fragment: String, type: Int, kind: ShaderKind) -> NSImage? {
        let lib = core.library(name, source: source)
        let pso = core.pipeline(lib, vertex: "fsVertex", fragment: fragment, format: .rgba8Unorm_srgb)
        let n = 144
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: n, height: n, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        guard let tex = core.device.makeTexture(descriptor: d), let cb = core.queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex; pass.colorAttachments[0].loadAction = .dontCare; pass.colorAttachments[0].storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor: pass)!
        e.setRenderPipelineState(pso)
        var u = SIMD4<Float>(170, 170, Float(type), kind == .bed ? 0 : 3)
        e.setFragmentBytes(&u, length: 16, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        tex.getBytes(&bytes, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &bytes, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 72, height: 72))
    }

    /// A tiny leaf painted from the real leaf atlas, in a season's colours.
    private func renderLeaf(_ season: String) -> NSImage? {
        let N = LeafAtlas.size
        let data = LeafAtlas.loadOrGenerate()
        let (slice, base, tip): (Int, SIMD3<Float>, SIMD3<Float>)
        switch season {
        case "early": (slice, base, tip) = (4, SIMD3(0.34, 0.46, 0.10), SIMD3(0.86, 0.68, 0.14))
        case "peak": (slice, base, tip) = (0, SIMD3(0.58, 0.12, 0.05), SIMD3(0.95, 0.46, 0.08))
        case "late": (slice, base, tip) = (5, SIMD3(0.30, 0.17, 0.08), SIMD3(0.55, 0.36, 0.16))
        case "spring": (slice, base, tip) = (9, SIMD3(0.12, 0.34, 0.07), SIMD3(0.46, 0.72, 0.18))
        default: (slice, base, tip) = (12, SIMD3(0.70, 0.22, 0.07), SIMD3(0.90, 0.66, 0.14))
        }
        let out = 128
        var px = [UInt8](repeating: 0, count: out * out * 4)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            let L = SIMD3<Float>(-0.46, -0.56, 0.69)
            for y in 0..<out { for x in 0..<out {
                let sx = x * N / out, sy = y * N / out
                func at(_ cx: Int, _ cy: Int) -> SIMD4<Float> {
                    let i = ((slice * N + min(max(cy, 0), N - 1)) * N + min(max(cx, 0), N - 1)) * 4
                    return SIMD4(Float(p[i]), Float(p[i + 1]), Float(p[i + 2]), Float(p[i + 3])) / 255
                }
                let s = at(sx, sy)
                if s.x < 0.02 { continue }
                let hx = at(sx + 2, sy).w - at(sx - 2, sy).w, hy = at(sx, sy + 2).w - at(sx, sy - 2).w
                var n = SIMD3<Float>(-hx * 9, -hy * 9, 1); n /= (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
                let lit = 0.35 + 0.8 * max(0, n.x * L.x + n.y * L.y + n.z * L.z)
                let t = max(0, min(1, 1 - Float(sy) / Float(N)))
                var c = base + (tip - base) * t
                c *= 0.7 + 0.6 * s.z
                c = c + (c * 0.25 + SIMD3(0.05, 0.04, 0)) * s.y * 0.85
                c *= lit
                let o = (y * out + x) * 4
                px[o] = UInt8(min(255, max(0, c.x * 255))); px[o + 1] = UInt8(min(255, max(0, c.y * 255))); px[o + 2] = UInt8(min(255, max(0, c.z * 255)))
                px[o + 3] = UInt8(min(255, s.x * 255))
                // premultiply
                let a = Float(px[o + 3]) / 255
                px[o] = UInt8(Float(px[o]) * a); px[o + 1] = UInt8(Float(px[o + 1]) * a); px[o + 2] = UInt8(Float(px[o + 2]) * a)
            } }
        }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &px, width: out, height: out, bitsPerComponent: 8, bytesPerRow: out * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 44, height: 44))
    }
}
