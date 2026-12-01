import AppKit
import Metal
import QuartzCore

final class MetalCore {
    static let shared = MetalCore()
    let device: MTLDevice
    let queue: MTLCommandQueue
    private var libs: [String: MTLLibrary] = [:]

    private init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
    }

    func library(_ name: String, source: String) -> MTLLibrary {
        if let l = libs[name] { return l }
        do {
            let l = try device.makeLibrary(source: source, options: nil)
            libs[name] = l
            return l
        } catch {
            fatalError("Metal compile failed (\(name)): \(error)")
        }
    }

    func pipeline(_ lib: MTLLibrary, vertex: String, fragment: String, format: MTLPixelFormat = .bgra8Unorm_srgb, blend: Bool = false, premultiplied: Bool = false) -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: vertex)
        d.fragmentFunction = lib.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = format
        if blend {
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
        }
        if premultiplied {
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try! device.makeRenderPipelineState(descriptor: d)
    }

    /// Shared full-screen-triangle vertex shader + helpers prepended to every world's source.
    static let common = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 pos [[position]]; float2 uv; };
    vertex VOut fsVertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VOut o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0); o.uv = float2(p.x, 1.0 - p.y); return o;
    }
    inline float hash11(float p) { p = fract(p * .1031); p *= p + 33.33; p *= p + p; return fract(p); }
    inline float hash21(float2 p) { float3 p3 = fract(float3(p.xyx) * .1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
    inline float2 hash22(float2 p) { float3 p3 = fract(float3(p.xyx) * float3(.1031, .1030, .0973)); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.xx + p3.yz) * p3.zy); }
    inline float vnoise(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash21(i), hash21(i + float2(1, 0)), f.x), mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), f.x), f.y);
    }
    inline float fbm(float2 p) { float a = .5, s = 0; for (int i = 0; i < 5; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= .5; } return s; }
    inline float3 srgb2lin(float3 c) { return pow(c, float3(2.2)); }
    inline float3 aces(float3 x) { return clamp((x * (2.51 * x + .03)) / (x * (2.43 * x + .59) + .14), 0.0, 1.0); }
    """
}

/// An NSView backed by a CAMetalLayer, driven by a display link that runs only while the panel is visible.
@MainActor
class MetalSurfaceView: NSView {
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    private var link: CADisplayLink?
    private var wantsRunning = false
    private var lastSize = CGSize.zero
    private var lastTime: CFTimeInterval = 0
    private(set) var pixelScale: CGFloat = 2
    var preferredFPS: Float = 120
    private var lastInput: CFTimeInterval = 0
    private var currentFPS: Float = 120
    /// Called on pointer input: snaps the frame rate back up to the display's maximum.
    func noteInput() {
        lastInput = CACurrentMediaTime()
        if currentFPS != preferredFPS { setFPS(preferredFPS) }
    }
    private func setFPS(_ f: Float) {
        currentFPS = f
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(f, 30), maximum: f, preferred: f)
    }

    override var isFlipped: Bool { true }
    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = MetalCore.shared.device
        l.pixelFormat = .bgra8Unorm_srgb
        l.framebufferOnly = true
        l.isOpaque = true
        l.maximumDrawableCount = 3
        return l
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError() }

    private var occlusionObserver: NSObjectProtocol?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = occlusionObserver { NotificationCenter.default.removeObserver(o); occlusionObserver = nil }
        guard let w = window else { return }
        if wantsRunning, link == nil { makeLink() }
        // A display link made before the window is on screen can end up bound to nothing: remake it once visible.
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.remakeLinkIfNeeded() }
        }
    }
    private func remakeLinkIfNeeded() {
        guard wantsRunning, window?.occlusionState.contains(.visible) == true else { return }
        link?.invalidate(); link = nil
        makeLink()
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        pixelScale = scale
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if size != metalLayer.drawableSize { metalLayer.drawableSize = size }
        if bounds.size != lastSize, bounds.width > 10, bounds.height > 10 {
            lastSize = bounds.size
            sizeChanged(bounds.size)
        }
    }

    // MARK: Scripted gestures (Settings preview demos)

    private var gestureTimer: Timer?
    /// Plays a pointer path through `handler`. `path` maps 0...1 to a point in view coordinates.
    func runGesture(duration: Double, down: Bool, path: @escaping (Double) -> CGPoint, handler: @escaping (PointerEvent) -> Void) {
        gestureTimer?.invalidate()
        noteInput()
        let dt = 1.0 / 60
        var t = 0.0
        var last = path(0)
        func ev(_ p: CGPoint, _ v: CGVector, _ phase: PointerPhase) -> PointerEvent {
            PointerEvent(location: p, velocity: v, pressure: phase == .moved ? 0 : 0.6, phase: phase, isDown: down && phase != .up, timestamp: ProcessInfo.processInfo.systemUptime)
        }
        handler(ev(last, .zero, down ? .down : .moved))
        gestureTimer = Timer.scheduledTimer(withTimeInterval: dt, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                t += dt
                let p = path(min(t / duration, 1))
                let v = CGVector(dx: (p.x - last.x) / dt, dy: (p.y - last.y) / dt)
                last = p
                self?.noteInput()
                handler(ev(p, v, down ? .dragged : .moved))
                if t >= duration {
                    timer.invalidate()
                    handler(ev(p, .zero, down ? .up : .exited))
                }
            }
        }
    }
    func cancelGesture() { gestureTimer?.invalidate(); gestureTimer = nil }

    /// Override: (re)build size-dependent resources.
    func sizeChanged(_ size: CGSize) {}
    /// Submit a frame. In capture mode the frame is rendered and kept instead of presented (used for thumbnails).
    func finish(_ cb: MTLCommandBuffer, _ d: CAMetalDrawable) {
        if captureMode { cb.commit(); cb.waitUntilCompleted(); captured = d.texture }
        else { cb.present(d); cb.commit() }
    }
    var captureMode = false { didSet { metalLayer.framebufferOnly = !captureMode } }
    private(set) var captured: MTLTexture?
    /// False while a world is still preparing its resources.
    var isReady: Bool { true }
    /// Renders one frame without a window or display link and returns the texture (capture mode only).
    func renderOffscreen(dt: Double) -> MTLTexture? {
        guard let d = metalLayer.nextDrawable() else { return nil }
        captured = nil
        render(dt: dt, drawable: d)
        return captured
    }
    /// Override: advance and draw one frame.
    func render(dt: Double, drawable: CAMetalDrawable) {}

    func startRendering() {
        wantsRunning = true
        lastTime = 0
        if window != nil, link == nil { makeLink() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.remakeLinkIfNeeded() }
    }
    func stopRendering() {
        cancelGesture()
        wantsRunning = false
        link?.invalidate(); link = nil
        watchdog?.invalidate(); watchdog = nil
    }
    private var watchdog: Timer?
    private var watchFrames = -1
    private func makeLink() {
        link?.invalidate()
        // Bound to the screen, not the view's window, so a window being rebuilt or re-ordered can't strand it.
        let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        currentFPS = preferredFPS
        lastInput = CACurrentMediaTime()
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: preferredFPS)
        l.add(to: .main, forMode: .common)
        link = l
        watchFrames = framesRendered
        if watchdog == nil {
            watchdog = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkAlive() }
            }
        }
    }
    /// If the link stopped delivering frames while we're meant to be rendering, rebuild it.
    private func checkAlive() {
        guard wantsRunning, window != nil else { return }
        if framesRendered == watchFrames { makeLink() }
        watchFrames = framesRendered
    }
    /// Force a fresh display link (used by the panel's health check).
    func restartRendering() { if wantsRunning { makeLink() } }

    private(set) var framesRendered = 0
    var debugState: String {
        "running=\(wantsRunning) link=\(link != nil) window=\(window != nil) super=\(superview != nil) alpha=\(alphaValue) drawable=\(metalLayer.drawableSize) frames=\(framesRendered)"
    }
    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        // idle for a few seconds: ease down to 30 fps (ambient motion is slow); any input restores full rate
        if currentFPS > 30, CACurrentMediaTime() - lastInput > 2.5 { setFPS(30) }
        let dt = lastTime == 0 ? 1.0 / 60 : min(0.05, now - lastTime)
        lastTime = now
        guard let d = metalLayer.nextDrawable() else { return }
        framesRendered += 1
        render(dt: dt, drawable: d)
    }
    deinit { link?.invalidate() }
}
