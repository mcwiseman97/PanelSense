import AppKit

/// One haptics service. Rate-limited, coalesced, respects the Settings level,
/// and only fires while the cursor is inside the panel.
@MainActor
final class Haptics {
    static let shared = Haptics()
    enum Kind { case alignment, levelChange, generic }

    /// Set by the panel while the pointer is over it.
    var pointerInPanel = false
    private var last: [Kind: TimeInterval] = [:]
    private var lastAny: TimeInterval = 0
    private let performer = NSHapticFeedbackManager.defaultPerformer

    func play(_ kind: Kind) {
        let level = Settings.shared.haptics
        guard level != .off, pointerInPanel else { return }
        if level == .subtle && kind == .generic { return }
        let now = ProcessInfo.processInfo.systemUptime
        let minGap: TimeInterval = level == .subtle ? 0.06 : 0.03
        guard now - lastAny >= minGap else { return }
        if let l = last[kind], now - l < minGap { return }
        lastAny = now
        last[kind] = now
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch kind {
        case .alignment: pattern = .alignment
        case .levelChange: pattern = .levelChange
        case .generic: pattern = .generic
        }
        performer.perform(pattern, performanceTime: .now)
    }
}
