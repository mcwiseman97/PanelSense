import AppKit
import QuartzCore

/// Milestone 1 stand-in that proves pointer, velocity and appear/disappear plumbing.
/// Replaced world by world in later milestones.
@MainActor
final class PlaceholderWorld: World {
    static var id: WorldID { .water }   // unused; identity comes from `worldID`
    let worldID: WorldID
    private var glow: CAGradientLayer?
    private var root: NSView?

    var title: String { worldID.title }
    var hint: String { worldID.hint }
    var symbol: String { worldID.symbol }

    init(_ id: WorldID) { worldID = id }

    func makeView(settings: WorldSettings) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let colors: [CGColor]
        switch worldID {
        case .leaves: colors = [NSColor(red: 0.20, green: 0.12, blue: 0.07, alpha: 1).cgColor, NSColor(red: 0.05, green: 0.03, blue: 0.02, alpha: 1).cgColor]
        case .water: colors = [NSColor(red: 0.08, green: 0.38, blue: 0.42, alpha: 1).cgColor, NSColor(red: 0.01, green: 0.12, blue: 0.16, alpha: 1).cgColor]
        case .sand: colors = [NSColor(red: 0.87, green: 0.80, blue: 0.65, alpha: 1).cgColor, NSColor(red: 0.62, green: 0.54, blue: 0.40, alpha: 1).cgColor]
        case .tide: colors = [NSColor(red: 0.02, green: 0.16, blue: 0.24, alpha: 1).cgColor, NSColor(red: 0.0, green: 0.03, blue: 0.08, alpha: 1).cgColor]
        case .harp: colors = [NSColor(red: 0.07, green: 0.04, blue: 0.14, alpha: 1).cgColor, NSColor(red: 0.03, green: 0.07, blue: 0.12, alpha: 1).cgColor]
        case .dots: colors = [NSColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1).cgColor, NSColor(red: 0.02, green: 0.03, blue: 0.04, alpha: 1).cgColor]
        }
        let bg = CAGradientLayer()
        bg.colors = colors
        bg.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = bg
        let g = CAGradientLayer()
        g.type = .radial
        g.colors = [NSColor.white.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 1)
        g.bounds = CGRect(x: 0, y: 0, width: 120, height: 120)
        g.opacity = 0
        bg.addSublayer(g)
        glow = g
        root = v
        return v
    }

    func pointer(_ e: PointerEvent) {
        guard let glow, let root else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.position = CGPoint(x: e.location.x, y: root.bounds.height - e.location.y)
        let s = 1 + min(e.speed / 1500, 1.2) + (e.isDown ? 0.5 : 0)
        glow.transform = CATransform3DMakeScale(s, s, 1)
        glow.opacity = e.phase == .exited ? 0 : 1
        CATransaction.commit()
    }
    func appear() {}
    func disappear() {}
}
