import SwiftUI
import AppKit

final class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false           // we draw our own
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        isFloatingPanel = true
    }
}

/// Hosting view that accepts the first click even though the app is inactive.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Window content: transparent padding (for the shadow) around the visible surface.
/// Clicks in the padding fall through to the surface only if inside it.
final class PanelRootContainer: NSView {
    let slider = NSView()
    let shadowView = NSView()
    let clip = NSView()
    let border = NSView()
    var surfaceRect: CGRect { shadowView.frame }

    static let radius: CGFloat = 28

    init(pad: CGFloat, size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: CGSize(width: size.width + pad * 2, height: size.height + pad * 2)))
        wantsLayer = true
        slider.frame = bounds
        slider.autoresizingMask = [.width, .height]
        slider.wantsLayer = true
        addSubview(slider)
        let r = CGRect(x: pad, y: pad, width: size.width, height: size.height)

        shadowView.frame = r
        shadowView.wantsLayer = true
        let sl = shadowView.layer!
        sl.backgroundColor = NSColor.black.cgColor
        sl.cornerRadius = Self.radius
        sl.cornerCurve = .continuous
        sl.shadowColor = NSColor.black.cgColor
        sl.shadowOpacity = 0.55
        sl.shadowRadius = 26
        sl.shadowOffset = CGSize(width: 0, height: -10)
        slider.addSubview(shadowView)

        clip.frame = r
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Self.radius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        slider.addSubview(clip)

        border.frame = r
        border.wantsLayer = true
        let bl = border.layer!
        bl.cornerRadius = Self.radius
        bl.cornerCurve = .continuous
        bl.borderWidth = 0.5
        bl.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        slider.addSubview(border)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard surfaceRect.contains(p) else { return nil }
        return super.hitTest(point)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
