import AppKit

/// Opens the panel when the cursor pushes against the chosen edge.
/// Global mouse-moved monitor + a slow poll as a fallback. Needs no Accessibility permission.
@MainActor
final class EdgeTrigger {
    var isPanelHidden: () -> Bool = { true }
    var onTrigger: ((NSScreen) -> Void)?

    private var monitor: Any?
    private var poll: Timer?
    private var dwell: Timer?
    private var enteredAt: TimeInterval?
    private var pushes = 0
    /// After the panel hides we wait for the cursor to leave the edge before re-arming.
    private var needsExit = false
    private let hotCorner: CGFloat = 60

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in
            let dx = e.deltaX
            MainActor.assumeIsolated { self?.evaluate(deltaX: dx, fromEvent: true) }
        }
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate(deltaX: 0, fromEvent: false) }
        }
        poll?.tolerance = 0.05
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        poll?.invalidate(); dwell?.invalidate()
    }

    /// Called when a retract begins. If the cursor is parked on the edge (Esc / hotkey), wait for it to leave before re-arming;
    /// if it has already moved away, a quick return to the edge must still open the panel.
    func panelWillHide() { needsExit = atEdge(NSEvent.mouseLocation) != nil }

    private func targetScreen(for p: CGPoint) -> NSScreen? {
        let s = Settings.shared
        if let id = s.displayID { return NSScreen.screens.first { $0.displayID == id } }
        return ScreenGeometry.screen(withCursor: p)
    }

    private func atEdge(_ p: CGPoint) -> NSScreen? {
        let s = Settings.shared
        guard let screen = targetScreen(for: p) else { return nil }
        let f = screen.frame
        guard ScreenGeometry.edgeIsExposed(s.edge, of: screen) else { return nil }
        guard p.y > f.minY + hotCorner, p.y < f.maxY - hotCorner else { return nil }
        switch s.edge {
        case .right: return p.x >= f.maxX - 2 && p.x <= f.maxX + 2 ? screen : nil
        case .left: return p.x <= f.minX + 2 && p.x >= f.minX - 2 ? screen : nil
        }
    }

    private func evaluate(deltaX: CGFloat, fromEvent: Bool) {
        let p = NSEvent.mouseLocation
        guard isPanelHidden() else { reset(); return }
        guard NSEvent.pressedMouseButtons == 0 else { reset(); return }
        guard let screen = atEdge(p) else { reset(); needsExit = false; return }
        if needsExit { return }
        let now = ProcessInfo.processInfo.systemUptime
        if enteredAt == nil {
            enteredAt = now
            let delay = Settings.shared.pushDelay
            dwell?.invalidate()
            dwell = Timer.scheduledTimer(withTimeInterval: max(delay, 0.001), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireIfStillAtEdge() }
            }
        }
        // Pushing into the edge opens it immediately.
        let toward = Settings.shared.edge == .right ? deltaX > 0 : deltaX < 0
        if fromEvent, toward { pushes += 1 }
        if pushes >= 4 { fire(screen) }
    }

    private func fireIfStillAtEdge() {
        guard isPanelHidden(), NSEvent.pressedMouseButtons == 0, !needsExit, let screen = atEdge(NSEvent.mouseLocation) else { return }
        fire(screen)
    }

    private func fire(_ screen: NSScreen) {
        if Settings.shared.noFullScreen && ScreenGeometry.hasFullScreenApp(on: screen) { reset(); return }
        reset()
        onTrigger?(screen)
    }

    private func reset() {
        enteredAt = nil; pushes = 0
        dwell?.invalidate(); dwell = nil
    }
}
