import SwiftUI
import AppKit
import QuartzCore

@MainActor
final class PanelController {
    enum State { case hidden, showing, shown, hiding }

    static let width: CGFloat = 344
    static let inset: CGFloat = 12
    static let pad: CGFloat = 44

    let model = PanelModel()
    let settings = Settings.shared
    let trigger = EdgeTrigger()
    var onOpenSettings: () -> Void = {}

    private(set) var state: State = .hidden
    private var window: PanelWindow?
    private var container: PanelRootContainer?
    private var watch: Timer?
    private var outsideSince: TimeInterval?
    private var keyMonitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var currentScreen: NSScreen?
    private var builtSurface = CGRect.zero

    var isShown: Bool { state == .showing || state == .shown }

    func start() {
        model.onOpenSettings = { [weak self] in self?.onOpenSettings() }
        model.onHide = { [weak self] in self?.hide() }
        trigger.isPanelHidden = { [weak self] in self?.state == .hidden || self?.state == .hiding }
        trigger.onTrigger = { [weak self] screen in self?.show(on: screen) }
        trigger.start()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        // Esc retracts. A global key monitor only receives keys when Input Monitoring is granted,
        // so this is best-effort; the cursor leaving always works.
        let escape: (NSEvent) -> Void = { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.hide() } }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escape) { keyMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in escape(e); return e }) { keyMonitors.append(l) }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { if self?.isShown == true { self?.updateClickThrough() } }
        }) { keyMonitors.append(m) }
        HotKey.shared.onPress = { [weak self] in self?.toggle() }
        HotKey.shared.register(code: settings.hotkeyCode, modifiers: settings.hotkeyModifiers)
    }

    func reloadHotKey() { HotKey.shared.register(code: settings.hotkeyCode, modifiers: settings.hotkeyModifiers) }

    func toggle() {
        if isShown { hide() } else { show(on: nil) }
    }

    // MARK: Geometry

    private func pickScreen(_ preferred: NSScreen?) -> NSScreen? {
        if let id = settings.displayID, let s = NSScreen.screens.first(where: { $0.displayID == id }) { return s }
        return preferred ?? ScreenGeometry.screen()
    }

    /// The visible surface in screen coordinates.
    private func surfaceRect(on screen: NSScreen) -> CGRect {
        let vf = screen.visibleFrame
        let h = vf.height - Self.inset * 2
        let x = settings.edge == .right ? screen.frame.maxX - Self.inset - Self.width : screen.frame.minX + Self.inset
        return CGRect(x: x, y: vf.minY + Self.inset, width: Self.width, height: h)
    }

    private func buildWindow(for screen: NSScreen) {
        window?.orderOut(nil)
        window = nil
        let surface = surfaceRect(on: screen)
        let pad = Self.pad
        let frame = surface.insetBy(dx: -pad, dy: -pad)
        let w = PanelWindow(contentRect: frame)
        let c = PanelRootContainer(pad: pad, size: surface.size)
        w.contentView = c
        let root = PanelRootView(model: model, settings: settings, onOpenSettings: onOpenSettings)
        let host = FirstMouseHostingView(rootView: root)
        host.frame = c.clip.bounds
        host.autoresizingMask = [.width, .height]
        if #available(macOS 14, *) { host.sizingOptions = [] }
        c.clip.addSubview(host)
        window = w
        container = c
        currentScreen = screen
        builtSurface = surface
    }

    private func screensChanged() {
        guard let s = currentScreen else { return }
        if isShown {
            hide(animated: false)
        }
        if !NSScreen.screens.contains(s) { currentScreen = nil }
        window = nil; container = nil
    }

    // MARK: Show / hide

    func show(on preferred: NSScreen?) {
        guard state == .hidden || state == .hiding else { return }
        guard let screen = pickScreen(preferred) else { return }
        if state == .hiding { container?.slider.layer?.removeAllAnimations() }
        // Reuse the window (and the world views inside it) unless the target screen or geometry changed.
        if window == nil || currentScreen !== screen || builtSurface != surfaceRect(on: screen) { buildWindow(for: screen) }
        guard let window, let container, let layer = container.slider.layer else { return }
        state = .showing
        model.panelWillShow()
        AudioEngine.shared.start()

        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.alphaValue = 1
        let offX: CGFloat = (settings.edge == .right ? 1 : -1) * (Self.width + Self.inset + Self.pad + 20)
        let from = Self.transform(dx: reduce ? 0 : offX, scale: reduce ? 1 : 0.98, around: container.surfaceRect)
        layer.transform = from
        layer.opacity = reduce ? 0 : 1
        window.orderFrontRegardless()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.state == .showing { self?.state = .shown } }
        }
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        if reduce {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0; f.toValue = 1; f.duration = 0.2
            layer.add(f, forKey: "reveal")
        } else {
            let a = Self.spring(from: from, to: CATransform3DIdentity)
            layer.add(a, forKey: "reveal")
            let sh = CABasicAnimation(keyPath: "shadowOpacity")
            sh.fromValue = 0; sh.toValue = 0.55; sh.duration = 0.35
            container.shadowView.layer?.add(sh, forKey: "shadowIn")
        }
        CATransaction.commit()
        window.ignoresMouseEvents = true
        updateClickThrough()
        // Health check: a world that hasn't presented a frame shortly after reveal gets its display link rebuilt, then itself.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.model.healthCheck(stage: 1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.model.healthCheck(stage: 2) }
        startWatching()
        HotKey.settings.onPress = { [weak self] in self?.onOpenSettings() }
        HotKey.settings.register(code: 43, modifiers: 256)     // ⌘, while the panel is open
    }

    func hide(animated: Bool = true) {
        guard isShown else { return }
        state = .hiding
        trigger.panelWillHide()
        stopWatching()
        HotKey.settings.unregister()
        Haptics.shared.pointerInPanel = false
        AudioEngine.shared.stop()
        guard let container, let layer = container.slider.layer, animated else {
            finishHide(); return
        }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let offX: CGFloat = (settings.edge == .right ? 1 : -1) * (Self.width + Self.inset + Self.pad + 20)
        let current = layer.presentation()?.transform ?? CATransform3DIdentity
        let to = Self.transform(dx: reduce ? 0 : offX, scale: reduce ? 1 : 0.98, around: container.surfaceRect)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.state == .hiding { self?.finishHide() } }
        }
        if reduce {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 1; f.toValue = 0; f.duration = 0.2
            layer.opacity = 0
            layer.add(f, forKey: "reveal")
        } else {
            layer.transform = to
            layer.add(Self.spring(from: current, to: to, settleFast: true), forKey: "reveal")
        }
        CATransaction.commit()
    }

    private func finishHide() {
        state = .hidden
        window?.orderOut(nil)
        container?.slider.layer?.removeAllAnimations()
        model.panelDidHide()
    }

    // MARK: Animation helpers

    /// Spring with response 0.42 s and damping ratio 0.86.
    static func spring(from: CATransform3D, to: CATransform3D, settleFast: Bool = false) -> CASpringAnimation {
        let response = 0.42, ratio = 0.86
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = 1
        a.stiffness = pow(2 * .pi / response, 2)
        a.damping = 4 * .pi * ratio / response
        a.fromValue = NSValue(caTransform3D: from)
        a.toValue = NSValue(caTransform3D: to)
        a.duration = settleFast ? min(a.settlingDuration, 0.5) : a.settlingDuration
        a.isRemovedOnCompletion = true
        return a
    }

    static func transform(dx: CGFloat, scale: CGFloat, around r: CGRect) -> CATransform3D {
        let cx = r.midX, cy = r.midY
        var t = CATransform3DMakeTranslation(dx, 0, 0)
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    // MARK: Retract watch

    private func startWatching() {
        outsideSince = nil
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }
    /// The transparent shadow padding must never block the app underneath: only the rounded surface takes mouse events.
    func updateClickThrough(_ p: CGPoint = NSEvent.mouseLocation) {
        guard let window, let container else { return }
        let surface = container.surfaceRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY)
        let r = PanelRootContainer.radius
        let inside = surface.contains(p) && RoundedShape.contains(p, in: surface, radius: r)
        let want = !inside
        if window.ignoresMouseEvents != want { window.ignoresMouseEvents = want }
    }

    private func stopWatching() { watch?.invalidate(); watch = nil; outsideSince = nil }

    private func tick() {
        guard let window, isShown, let container else { return }
        let p = NSEvent.mouseLocation
        let surface = container.surfaceRect.offsetBy(dx: window.frame.minX, dy: window.frame.minY)
        let near = surface.insetBy(dx: -60, dy: -60)
        let now = ProcessInfo.processInfo.systemUptime
        Haptics.shared.pointerInPanel = surface.contains(p)
        updateClickThrough(p)
        if near.contains(p) || NSEvent.pressedMouseButtons != 0 { outsideSince = nil; return }
        if outsideSince == nil { outsideSince = now }
        if now - (outsideSince ?? now) >= 0.45 { hide() }
    }
}

enum RoundedShape {
    static func contains(_ p: CGPoint, in r: CGRect, radius: CGFloat) -> Bool {
        let cx = min(max(p.x, r.minX + radius), r.maxX - radius)
        let cy = min(max(p.y, r.minY + radius), r.maxY - radius)
        return hypot(p.x - cx, p.y - cy) <= radius
    }
}
