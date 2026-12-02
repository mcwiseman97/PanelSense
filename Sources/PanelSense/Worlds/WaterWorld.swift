import AppKit
import Metal
import QuartzCore

struct WaterUniforms {
    var a = SIMD4<Float>(0, 0, 0, 0.5)
    var light = SIMD4<Float>(-0.45, -0.55, 0.7, 1)
    var sunCol = SIMD4<Float>(1, 0.9, 0.75, 1)
    var skyTop = SIMD4<Float>(0.38, 0.58, 0.86, 1)
    var skyHor = SIMD4<Float>(0.85, 0.88, 0.92, 1)
    var tint = SIMD4<Float>(0.03, 0.2, 0.22, 1)
    var grid = SIMD4<Float>(0, 0, 1, 1)
}
struct BedUniforms { var a = SIMD4<Float>(0, 0, 0, 0) }

/// Damped 2D wave equation on a ~2 pt grid, stepped at a fixed rate.
final class WaveSim {
    let w: Int, h: Int
    var a: UnsafeMutablePointer<Float>
    var b: UnsafeMutablePointer<Float>
    var damp: Float = 0.9935
    /// True when the surface is flat: stepping and uploading are skipped until something disturbs it.
    var calm = true
    private var checkCounter = 0
    init(w: Int, h: Int) {
        self.w = w; self.h = h
        a = .allocate(capacity: w * h); a.initialize(repeating: 0, count: w * h)
        b = .allocate(capacity: w * h); b.initialize(repeating: 0, count: w * h)
    }
    deinit { a.deallocate(); b.deallocate() }

    func poke(gx: Float, gy: Float, amp: Float, radius: Float) {
        calm = false
        let r2 = radius * radius
        let x0 = max(1, Int(gx - radius * 2)), x1 = min(w - 2, Int(gx + radius * 2))
        let y0 = max(1, Int(gy - radius * 2)), y1 = min(h - 2, Int(gy + radius * 2))
        if x0 > x1 || y0 > y1 { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = Float(x) - gx, dy = Float(y) - gy
                let d2 = dx * dx + dy * dy
                if d2 < r2 * 4 { a[y * w + x] += amp * expf(-d2 / r2) }
            }
        }
    }

    func step() {
        let w = self.w, h = self.h, d = damp
        checkCounter += 1
        if checkCounter >= 24 {
            checkCounter = 0
            var m: Float = 0
            for i in stride(from: 0, to: w * h, by: 7) { m = max(m, abs(a[i])) }
            if m < 0.004 { for i in 0..<(w * h) { a[i] = 0; b[i] = 0 }; calm = true; return }
        }
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let i = row + x
                b[i] = ((a[i - 1] + a[i + 1] + a[i - w] + a[i + w]) * 0.5 - b[i]) * d
            }
        }
        swap(&a, &b)
        // soft absorbing border so waves leave rather than slosh back
        let band = 7
        for k in 0..<band {
            let f = 0.80 + 0.2 * Float(k) / Float(band)
            for x in 0..<w { a[k * w + x] *= f; a[(h - 1 - k) * w + x] *= f }
            for y in 0..<h { a[y * w + k] *= f; a[y * w + (w - 1 - k)] *= f }
        }
    }

    func height(gx: Float, gy: Float) -> Float {
        let x = min(max(Int(gx), 1), w - 2), y = min(max(Int(gy), 1), h - 2)
        return a[y * w + x]
    }
}

@MainActor
class WaterView: MetalSurfaceView {
    let core = MetalCore.shared
    private var lib: MTLLibrary
    private var waterPSO: MTLRenderPipelineState
    private var bedPSO: MTLRenderPipelineState
    var sim: WaveSim?
    private var hTex: MTLTexture?
    private var bedTex: MTLTexture?
    private var uniforms = WaterUniforms()
    private var time: Float = 0
    private var stepAccum: Double = 0
    private let stepRate: Double = 200

    // options
    private var bedType = 0, lightPreset = 1, dropMode = 1, dropSound = 0
    private var clarity: Float = 0.5
    private var volume: Float = 1
    private var builtBed = -1
    private var builtSize = CGSize.zero

    // pointer
    private var last: CGPoint?
    private var accDist: CGFloat = 0
    private var inside = false
    private var cursor = CGPoint.zero
    private var pointerDown = false
    private var maxPressure: Float = 0
    private var hapticBucket = 0
    private var nextDrop: Double = 4
    private var running = false
    private var needsUpload = true
    private var bedSoundPhase: Float = 0
    private var ripple: Float = 0
    let options: WorldSettings
    /// A layer drawn over the bed under the water (used by subclasses, e.g. the rock pool's anemones).
    var dynTex: MTLTexture?
    private lazy var emptyDyn: MTLTexture = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 1, height: 1, mipmapped: false)
        let t = MetalCore.shared.device.makeTexture(descriptor: d)!
        var z: [UInt8] = [0, 0, 0, 0]; t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &z, bytesPerRow: 4)
        return t
    }()
    /// Subclasses may force a bed type (index into the bed shader).
    var bedOverride: Int? { nil }
    var defaultClarity: Double { 0.45 }
    /// Subclasses may adjust the lighting after a preset is applied.
    func tweakLight(_ u: inout WaterUniforms) {}
    /// Called every frame before the water is drawn.
    func prepareFrame(_ cb: MTLCommandBuffer, dt: Double) {}
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    required init(settings: WorldSettings) {
        options = settings
        lib = core.library("water", source: WaterShaders.source)
        waterPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "waterFrag")
        bedPSO = core.pipeline(lib, vertex: "fsVertex", fragment: "bedFrag", format: .rgba8Unorm_srgb)
        super.init(frame: .zero)
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Options

    @discardableResult
    func reloadOptions() -> Bool {
        let o = options
        let newBed = bedOverride ?? (["pebbles": 0, "sand": 1, "slate": 2][o.string("bed", "pebbles")] ?? 0)
        lightPreset = ["morning": 0, "midday": 1, "dusk": 2][o.string("light", bedOverride != nil ? "midday" : "morning")] ?? 0
        dropMode = ["off": 0, "rare": 1, "often": 2][o.string("drops", "rare")] ?? 1
        dropSound = ["glass": 0, "soft": 1, "off": 2][o.string("dropSound", "glass")] ?? 0
        clarity = Float(o.double("clarity", defaultClarity))
        volume = Float(o.double("volume", 1))
        Synth.shared.worldGain = volume
        var rebuilt = false
        if newBed != bedType { bedType = newBed; rebuildBed(); rebuilt = true }
        applyLight()
        return rebuilt
    }

    private func applyLight() {
        var u = uniforms
        switch lightPreset {
        case 0: // morning
            u.light = SIMD4(-0.52, -0.58, 0.62, 1.0); u.sunCol = SIMD4(1.0, 0.86, 0.66, 1.0)
            u.skyTop = SIMD4(0.22, 0.40, 0.70, 1); u.skyHor = SIMD4(0.58, 0.60, 0.64, 1)
            u.tint = SIMD4(0.035, 0.20, 0.21, 1.0)
        case 1: // midday
            u.light = SIMD4(-0.34, -0.44, 0.83, 1.0); u.sunCol = SIMD4(1.0, 0.98, 0.93, 1.15)
            u.skyTop = SIMD4(0.16, 0.38, 0.76, 1); u.skyHor = SIMD4(0.52, 0.70, 0.90, 1)
            u.tint = SIMD4(0.03, 0.22, 0.24, 1.1)
        default: // dusk
            u.light = SIMD4(-0.72, -0.30, 0.34, 0.95); u.sunCol = SIMD4(1.0, 0.52, 0.30, 0.65)
            u.skyTop = SIMD4(0.22, 0.20, 0.45, 1); u.skyHor = SIMD4(0.96, 0.55, 0.40, 1)
            u.tint = SIMD4(0.03, 0.10, 0.16, 0.62)
        }
        tweakLight(&u)
        uniforms = u
    }

    // MARK: Resources

    override func sizeChanged(_ size: CGSize) {
        let gw = max(32, Int(size.width / 2)), gh = max(32, Int(size.height / 2))
        sim = WaveSim(w: gw, h: gh)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: gw, height: gh, mipmapped: false)
        d.usage = .shaderRead
        hTex = core.device.makeTexture(descriptor: d)
        builtSize = size
        rebuildBed()
        uniforms.grid = SIMD4(Float(gw), Float(gh), Float(size.width / size.height), 1)
        uniforms.a.x = Float(size.width); uniforms.a.y = Float(size.height)
    }

    /// Renders the lit river bed into a texture once; it is only regenerated when the bed or size changes.
    private func rebuildBed() {
        guard builtSize.width > 10 else { return }
        let scale = min(pixelScale, 2)
        let w = Int(builtSize.width * scale), h = Int(builtSize.height * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let tex = core.device.makeTexture(descriptor: d), let cb = core.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(bedPSO)
        var u = BedUniforms(a: SIMD4(Float(builtSize.width), Float(builtSize.height), Float(bedType), 0))
        enc.setFragmentBytes(&u, length: MemoryLayout<BedUniforms>.size, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cb.commit()
        bedTex = tex
        builtBed = bedType
    }

    // MARK: Lifecycle

    func appear() {
        running = true
        nextDrop = Double.random(in: 1.0...2.5)
        reloadOptions()
        startRendering()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.running, let s = self.sim else { return }
            s.poke(gx: Float(s.w) * 0.55, gy: Float(s.h) * 0.4, amp: -3.4, radius: 4.0)
            self.dropSoundPlay(scale: 0.7)
        }
    }
    func disappear() {
        running = false
        stopRendering()
        Synth.shared.silenceBeds()
        last = nil; inside = false
    }

    // MARK: Interaction

    private func gridPoint(_ p: CGPoint) -> (Float, Float) {
        guard let s = sim else { return (0, 0) }
        return (Float(p.x / bounds.width) * Float(s.w), Float(p.y / bounds.height) * Float(s.h))
    }

    func pointer(_ e: PointerEvent) {
        guard let sim else { return }
        switch e.phase {
        case .exited:
            inside = false; last = nil; return
        case .down:
            pointerDown = true; maxPressure = e.pressure
            let (gx, gy) = gridPoint(e.location)
            let p = max(0.35, min(e.pressure, 1.4))
            let k = Float(0.75 + 0.9 * p)
            sim.poke(gx: gx, gy: gy, amp: -5.0 * k, radius: 4.4)
            sim.poke(gx: gx, gy: gy, amp: 1.6 * k, radius: 9.0)     // the displaced ring
            stonePlop(scale: k)
            Haptics.shared.play(.levelChange)
            last = e.location
        case .up:
            pointerDown = false
        case .pressure:
            if e.pressure > maxPressure + 0.28, pointerDown {
                maxPressure = e.pressure
                let (gx, gy) = gridPoint(e.location)
                sim.poke(gx: gx, gy: gy, amp: -2.2 * Float(e.pressure), radius: 5.2)
                dropSoundPlay(scale: 0.9)
                Haptics.shared.play(.levelChange)
            }
        case .moved, .dragged:
            inside = true; cursor = e.location
            if let l = last {
                let dx = e.location.x - l.x, dy = e.location.y - l.y
                let d = hypot(dx, dy)
                if d > 0.4 {
                    let speed = Float(min(e.speed, 2400))
                    let perPt = 0.058 * (1 + min(speed / 900, 1) * 0.9)
                    let steps = max(1, Int(d / 3))
                    for s in 0..<steps {
                        let f = CGFloat(s + 1) / CGFloat(steps)
                        let (gx, gy) = gridPoint(CGPoint(x: l.x + dx * f, y: l.y + dy * f))
                        sim.poke(gx: gx, gy: gy, amp: -min(Float(d) / Float(steps) * perPt * 3, 1.15), radius: 3.3)
                    }
                    accDist += d
                    ripple = min(1, ripple + Float(d) * 0.01)
                    if accDist > 44 {
                        accDist = 0
                        trailPlink(speed: speed)
                    }
                }
            }
            last = e.location
        }
    }

    // MARK: Sound

    private func trailPlink(speed: Float) {
        guard dropSound != 2 else { return }
        let g = 0.035 + 0.045 * min(1, speed / 900)
        let f = Float.random(in: dropSound == 0 ? 880...1500 : 420...820)
        Synth.shared.bubble(freq: f, gain: g, decay: dropSound == 0 ? 0.06 : 0.09, sweep: 0.5, send: 0.7, pan: Float.random(in: -0.4...0.4))
    }

    private func dropSoundPlay(scale: Float) {
        guard dropSound != 2 else { return }
        let glass = dropSound == 0
        let f = Float.random(in: glass ? 640...1250 : 360...700)
        let s = Synth.shared
        s.bubble(freq: f, gain: 0.11 * scale, decay: glass ? 0.15 : 0.2, sweep: glass ? 0.45 : 0.7, send: 0.7, pan: Float.random(in: -0.5...0.5))
        s.grain(freq: 2400, q: 0.8, gain: 0.05 * scale, dur: 0.02, send: 0.4, pan: 0, click: 0.5)
        if glass { s.partials(freq: f * 1.5, gain: 0.015 * scale, decay: 0.5, send: 0.8, pan: 0, set: 0) }
    }

    private func stonePlop(scale: Float) {
        guard dropSound != 2 else { return }
        let s = Synth.shared
        s.bubble(freq: Float.random(in: 130...200), gain: 0.19 * scale, decay: 0.26, sweep: 0.9, send: 0.6, pan: 0)
        s.grain(freq: 700, q: 0.7, gain: 0.11 * scale, dur: 0.11, send: 0.5, pan: 0, click: 1.0)
        s.grain(freq: 3200, q: 0.9, gain: 0.07 * scale, dur: 0.03, send: 0.3, pan: 0, click: 1.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            s.bubble(freq: Float.random(in: 420...640), gain: 0.10 * scale, decay: 0.14, sweep: 0.6, send: 0.7, pan: Float.random(in: -0.5...0.5))
        }
    }

    // MARK: Frame

    override func render(dt: Double, drawable: CAMetalDrawable) {
        guard let sim, let hTex, let bedTex, let cb = core.queue.makeCommandBuffer() else { return }
        time += Float(dt)
        prepareFrame(cb, dt: dt)

        // ambient drops
        if dropMode > 0 {
            nextDrop -= dt
            if nextDrop <= 0 {
                nextDrop = dropMode == 1 ? Double.random(in: 4...9) : Double.random(in: 1.5...4)
                let gx = Float.random(in: 0.12...0.88) * Float(sim.w), gy = Float.random(in: 0.08...0.86) * Float(sim.h)
                sim.poke(gx: gx, gy: gy, amp: Float.random(in: -3.6 ... -2.4), radius: 4.0)
                dropSoundPlay(scale: Float.random(in: 0.5...0.9))
            }
        }

        // fixed-rate wave steps (skipped entirely while the surface is calm)
        if !sim.calm || needsUpload {
            stepAccum += dt * stepRate
            var n = 0
            while stepAccum >= 1 && n < 4 && !sim.calm { sim.step(); stepAccum -= 1; n += 1 }
            if stepAccum > 4 { stepAccum = 0 }
            hTex.replace(region: MTLRegionMake2D(0, 0, sim.w, sim.h), mipmapLevel: 0, withBytes: sim.a, bytesPerRow: sim.w * 4)
            needsUpload = !sim.calm
        }

        // haptic: ripples passing under a resting cursor
        if inside, !pointerDown {
            let (gx, gy) = gridPoint(cursor)
            let hh = sim.height(gx: gx, gy: gy)
            let bucket = Int((hh / 0.45).rounded())
            if bucket != hapticBucket && abs(hh) > 0.22 { Haptics.shared.play(.alignment) }
            hapticBucket = bucket
        }

        // ambient water bed
        ripple *= 0.96
        let s = Synth.shared
        bedSoundPhase += Float(dt)
        let g = 0.011 * (0.85 + 0.15 * sinf(bedSoundPhase * 0.31)) + 0.012 * ripple
        s.bed(0, gain: g, cutoff: 380 + 700 * ripple, q: 0.6, type: 1, send: 0.2)
        s.bed(1, gain: 0.0025 * (0.6 + 0.4 * sinf(bedSoundPhase * 0.9 + 1)), cutoff: 2600, q: 0.7, type: 0, send: 0.4)

        uniforms.a.z = time
        uniforms.a.w = clarity
        uniforms.grid.w = reduceMotion ? 0.35 : 1
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setRenderPipelineState(waterPSO)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<WaterUniforms>.size, index: 0)
        enc.setFragmentTexture(hTex, index: 0)
        enc.setFragmentTexture(bedTex, index: 1)
        enc.setFragmentTexture(dynTex ?? emptyDyn, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        finish(cb, drawable)
    }

    func demo() {
        let w = bounds.width, h = bounds.height
        runGesture(duration: 0.9, down: true, path: { t in CGPoint(x: w * (0.5 + 0.12 * sin(t * 5)), y: h * (0.42 + 0.1 * t)) }, handler: { [weak self] e in self?.pointer(e) })
    }
}

@MainActor
final class WaterWorld: World {
    static var id: WorldID { .water }
    private var view: WaterView?
    func makeView(settings: WorldSettings) -> NSView {
        let v = WaterView(settings: settings)
        view = v
        return v
    }
    func pointer(_ e: PointerEvent) { view?.noteInput(); view?.pointer(e) }
    func appear() { view?.appear() }
    func disappear() { view?.disappear() }
    func settingsChanged() -> Bool { view?.reloadOptions() ?? false }
    func demo() { view?.demo() }
}
