import AppKit

enum PointerPhase { case moved, down, dragged, up, pressure, exited }

struct PointerEvent {
    /// Location in the world view's coordinates, origin top-left.
    var location: CGPoint
    /// Points per second.
    var velocity: CGVector
    /// 0...1 (Force Touch); 0 for plain moves, ~0.5 for a normal click.
    var pressure: Float
    var phase: PointerPhase
    var isDown: Bool
    var timestamp: TimeInterval
    var speed: CGFloat { hypot(velocity.dx, velocity.dy) }
}

struct ScrollEvent {
    var dx: CGFloat
    var dy: CGFloat
    var precise: Bool
}

@MainActor
protocol World: AnyObject {
    static var id: WorldID { get }
    var title: String { get }
    var hint: String { get }
    var symbol: String { get }
    func makeView(settings: WorldSettings) -> NSView
    func pointer(_ e: PointerEvent)
    func scroll(_ e: ScrollEvent)
    /// Start rendering and audio.
    func appear()
    /// Stop all rendering and audio and release GPU work.
    func disappear()
    /// Options changed in Settings.
    /// Options changed in Settings. Returns true when the world had to rebuild (so the preview can fade through it).
    func settingsChanged() -> Bool
    /// A short scripted gesture the Settings preview plays after an option changes, so the effect is seen and heard.
    func demo()
}

extension World {
    var title: String { Self.id.title }
    var hint: String { Self.id.hint }
    var symbol: String { Self.id.symbol }
    func scroll(_ e: ScrollEvent) {}
    func settingsChanged() -> Bool { false }
    func demo() {}
}
