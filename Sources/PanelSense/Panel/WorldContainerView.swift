import SwiftUI
import AppKit

/// AppKit view that owns pointer + scroll input for the whole panel surface,
/// forwards it to the current world, and cross-fades between world views.
final class WorldContainerView: NSView {
    weak var model: PanelModel?
    private var shown: NSView?
    private var shownID: WorldID?
    private var lastPoint: CGPoint?
    private var lastTime: TimeInterval = 0
    private var velocity = CGVector.zero
    private var isDown = false
    private var swipeAccum: CGFloat = 0
    private var swipeVertical: CGFloat = 0
    private var swipeFired = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
                                       owner: self, userInfo: nil))
    }

    // MARK: World swapping

    @MainActor func display(_ id: WorldID, view: NSView, direction: Int) {
        guard shownID != id else { return }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(id.title). \(id.hint)")
        setAccessibilityHelp("An interactive surface. Use the pointer to touch it. Use the switcher to change worlds.")
        let old = shown
        shown = view
        shownID = id
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view, positioned: .below, relativeTo: nil)
        if let old, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                view.animator().alphaValue = 1
                old.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if self?.shown !== old { old.removeFromSuperview() }
                old.alphaValue = 1
            })
        } else {
            old?.removeFromSuperview()
        }
    }

    /// Fades through black: used when an option forces a world to rebuild, so the change settles instead of popping.
    @MainActor func dip() {
        let v = NSView(frame: bounds)
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.autoresizingMask = [.width, .height]
        v.alphaValue = 0.6
        addSubview(v)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.5
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            v.animator().alphaValue = 0
        }, completionHandler: { v.removeFromSuperview() })
    }

    // MARK: Context menu

    private var longPress: Timer?
    private var pressOrigin: CGPoint = .zero

    @objc private func menuSettings() { MainActor.assumeIsolated { model?.onOpenSettings?() } }
    @objc private func menuHide() { MainActor.assumeIsolated { model?.onHide?() } }

    @MainActor private func showMenu(at p: CGPoint) {
        let menu = NSMenu()
        let a = menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ","); a.target = self
        a.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        let b = menu.addItem(withTitle: "Hide Panel", action: #selector(menuHide), keyEquivalent: ""); b.target = self
        b.image = NSImage(systemSymbolName: "chevron.right.to.line", accessibilityDescription: nil)
        menu.popUp(positioning: nil, at: p, in: self)
    }
    override func rightMouseDown(with e: NSEvent) { MainActor.assumeIsolated { showMenu(at: convert(e.locationInWindow, from: nil)) } }

    // MARK: Events

    @MainActor private func deliver(_ e: NSEvent, phase: PointerPhase) {
        guard let model else { return }
        let p = convert(e.locationInWindow, from: nil)
        let t = e.timestamp
        if phase == .moved || phase == .dragged, let lp = lastPoint, t > lastTime {
            let dt = max(t - lastTime, 0.004)
            let v = CGVector(dx: (p.x - lp.x) / dt, dy: (p.y - lp.y) / dt)
            velocity = CGVector(dx: velocity.dx * 0.5 + v.dx * 0.5, dy: velocity.dy * 0.5 + v.dy * 0.5)
        } else if phase == .exited || phase == .down {
            if phase == .exited { velocity = .zero }
        }
        lastPoint = p; lastTime = t
        let ev = PointerEvent(location: p, velocity: velocity, pressure: phase == .moved ? 0 : max(e.pressure, 0.001),
                              phase: phase, isDown: isDown, timestamp: t)
        model.currentWorld.pointer(ev)
    }

    override func mouseEntered(with e: NSEvent) { MainActor.assumeIsolated { Haptics.shared.pointerInPanel = true } }
    override func mouseExited(with e: NSEvent) {
        MainActor.assumeIsolated {
            Haptics.shared.pointerInPanel = false
            lastPoint = nil
            deliver(e, phase: .exited)
        }
    }
    override func mouseMoved(with e: NSEvent) { MainActor.assumeIsolated { Haptics.shared.pointerInPanel = true; deliver(e, phase: .moved) } }
    override func mouseDown(with e: NSEvent) {
        MainActor.assumeIsolated {
            isDown = true; deliver(e, phase: .down)
            // a long, still press opens the menu (not on Sand, where holding still before raking is normal)
            longPress?.invalidate()
            pressOrigin = convert(e.locationInWindow, from: nil)
            if model?.current != .sand {
                longPress = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.isDown else { return }
                        self.isDown = false
                        Haptics.shared.play(.levelChange)
                        self.showMenu(at: self.pressOrigin)
                    }
                }
            }
        }
    }
    override func mouseDragged(with e: NSEvent) {
        MainActor.assumeIsolated {
            let p = convert(e.locationInWindow, from: nil)
            if hypot(p.x - pressOrigin.x, p.y - pressOrigin.y) > 5 { longPress?.invalidate() }
            deliver(e, phase: .dragged)
        }
    }
    override func mouseUp(with e: NSEvent) { MainActor.assumeIsolated { longPress?.invalidate(); isDown = false; deliver(e, phase: .up) } }
    override func pressureChange(with e: NSEvent) { MainActor.assumeIsolated { deliver(e, phase: .pressure) } }

    override func scrollWheel(with e: NSEvent) {
        MainActor.assumeIsolated {
            guard let model else { return }
            model.currentWorld.scroll(ScrollEvent(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas))
            // Horizontal two-finger swipe switches worlds.
            guard e.hasPreciseScrollingDeltas else { return }
            if e.phase.contains(.began) { swipeAccum = 0; swipeVertical = 0; swipeFired = false }
            swipeAccum += e.scrollingDeltaX
            swipeVertical += e.scrollingDeltaY
            if !swipeFired, abs(swipeAccum) > 110, abs(swipeAccum) > abs(swipeVertical) * 1.6 {
                swipeFired = true
                if model.step(swipeAccum < 0 ? 1 : -1) { Haptics.shared.play(.alignment) }
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) { swipeFired = false; swipeAccum = 0; swipeVertical = 0 }
        }
    }
}

struct WorldContainer: NSViewRepresentable {
    @ObservedObject var model: PanelModel

    func makeNSView(context: Context) -> WorldContainerView {
        let v = WorldContainerView(frame: .zero)
        v.model = model
        model.container = v
        v.display(model.current, view: model.view(for: model.current), direction: 1)
        return v
    }
    func updateNSView(_ v: WorldContainerView, context: Context) {
        v.model = model
        v.display(model.current, view: model.view(for: model.current), direction: model.direction)
    }
}
