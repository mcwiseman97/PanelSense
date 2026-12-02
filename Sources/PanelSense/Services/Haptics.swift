import AppKit

/// One haptics service. Rate-limited, coalesced, respects the Settings level,
/// and only fires while the cursor is inside the panel.
///
/// The public NSHapticFeedbackManager has three fixed, light patterns and no intensity control, so "Strong" gets its weight by
/// always using the firmest pattern and stacking pulses 12-18 ms apart. "Maximum" drives the trackpad actuator directly through the
/// private MultitouchSupport framework, loaded at run time; if it is missing the level quietly behaves like Strong.
@MainActor
final class Haptics {
    static let shared = Haptics()
    enum Kind { case alignment, levelChange, generic }

    /// Set by the panel while the pointer is over it.
    var pointerInPanel = false
    private var last: [Kind: TimeInterval] = [:]
    private var lastAny: TimeInterval = 0
    private let performer = NSHapticFeedbackManager.defaultPerformer
    private let actuator = TrackpadActuator.shared

    /// Whether the private actuator loaded (shown in Settings).
    var maximumAvailable: Bool { actuator.available }

    /// Worlds scale their continuous-texture spacing by this: stronger levels tick more densely.
    var cadence: CGFloat {
        switch Settings.shared.haptics { case .strong: return 0.65; case .maximum: return 0.55; default: return 1 }
    }

    /// Feedback for the app's own controls (sliders, reordering): ignores the pointer-in-panel rule but respects the Off setting.
    func playUI(_ kind: Kind = .alignment) {
        let level = Settings.shared.haptics
        guard level != .off else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastAny >= 0.025 else { return }
        lastAny = now
        fire(kind == .levelChange ? .levelChange : .alignment, kind: kind, level: level)
    }

    func play(_ kind: Kind) {
        let level = Settings.shared.haptics
        guard level != .off, pointerInPanel else { return }
        if level == .subtle && kind == .generic { return }
        let now = ProcessInfo.processInfo.systemUptime
        let minGap: TimeInterval
        switch level { case .subtle: minGap = 0.06; case .normal: minGap = 0.03; case .strong: minGap = 0.025; default: minGap = 0.022 }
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
        fire(pattern, kind: kind, level: level)
    }

    private func fire(_ pattern: NSHapticFeedbackManager.FeedbackPattern, kind: Kind, level: HapticsLevel) {
        switch level {
        case .off: break
        case .subtle, .normal:
            performer.perform(pattern, performanceTime: .now)
        case .strong:
            // everything uses the firmest built-in pattern; emphasis events land as a three-pulse thump
            performer.perform(.levelChange, performanceTime: .now)
            if kind == .levelChange {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.014) { [performer] in performer.perform(.levelChange, performanceTime: .now) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.030) { [performer] in performer.perform(.levelChange, performanceTime: .now) }
            }
        case .maximum:
            if actuator.available { actuator.pulse(emphasis: kind == .levelChange) }
            else { fire(pattern, kind: kind, level: .strong) }
        }
    }

    /// A short sequence of light, medium and heavy taps so the levels can be compared by feel.
    func test() {
        let level = Settings.shared.haptics
        guard level != .off else { return }
        let steps: [(Double, Kind)] = [(0, .generic), (0.45, .alignment), (0.9, .levelChange), (1.35, .levelChange)]
        for (t, k) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                fire(k == .generic ? .generic : (k == .alignment ? .alignment : .levelChange), kind: k, level: level)
            }
        }
    }
}

/// Direct access to the Force Touch trackpad actuator through the private MultitouchSupport framework.
/// Everything is resolved with dlopen/dlsym so the app still launches if a symbol is missing, and actuation runs on a background queue.
final class TrackpadActuator: @unchecked Sendable {
    static let shared = TrackpadActuator()
    private typealias CreateFromDeviceID = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias OpenFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias ActuateFn = @convention(c) (UnsafeMutableRawPointer?, Int32, UInt32, Float, Float) -> Int32
    private typealias CloseFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias DeviceListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias DeviceIDFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?) -> Int32

    private let queue = DispatchQueue(label: "panelsense.actuator", qos: .userInteractive)
    private var ref: UnsafeMutableRawPointer?
    private var actuate: ActuateFn?
    private var lastFire: TimeInterval = 0
    private(set) var available = false
    private(set) var report = "not loaded"

    private init() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW) else { report = "dlopen failed"; return }
        let c = dlsym(h, "MTActuatorCreateFromDeviceID"), o = dlsym(h, "MTActuatorOpen"), a = dlsym(h, "MTActuatorActuate"), cl = dlsym(h, "MTActuatorClose")
        let dl = dlsym(h, "MTDeviceCreateList"), di = dlsym(h, "MTDeviceGetDeviceID")
        var log = "dlsym: create=\(c != nil) open=\(o != nil) actuate=\(a != nil) close=\(cl != nil) deviceList=\(dl != nil) deviceID=\(di != nil)"
        guard let c, let o, let a, cl != nil, let dl, let di else { report = log; Self.write(log); return }
        let create = unsafeBitCast(c, to: CreateFromDeviceID.self), open = unsafeBitCast(o, to: OpenFn.self)
        let list = unsafeBitCast(dl, to: DeviceListFn.self), devID = unsafeBitCast(di, to: DeviceIDFn.self)
        guard let arr = list()?.takeRetainedValue(), CFArrayGetCount(arr) > 0 else { report = log + " no multitouch devices"; Self.write(report); return }
        for i in 0..<CFArrayGetCount(arr) {
            let dev = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(arr, i))
            var id: UInt64 = 0
            _ = devID(dev, &id)
            guard id != 0, let r = create(id) else { continue }
            let rc = open(r)
            log += " device \(id) open=\(rc)"
            if rc == 0 { ref = r; actuate = unsafeBitCast(a, to: ActuateFn.self); available = true; break }
        }
        report = log
        Self.write(log)
    }
    private static func write(_ s: String) { NSLog("PanelSense haptics: %@", s); try? s.write(toFile: NSTemporaryDirectory() + "panelsense_haptics.txt", atomically: true, encoding: .utf8) }

    /// Impacts use the strongest built-in actuation IDs; ticks use a crisp mid one. Emphasis stacks three.
    func pulse(emphasis: Bool) {
        guard available, let actuate, let ref else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFire > 0.02 else { return }
        lastFire = now
        queue.async {
            if emphasis {
                _ = actuate(ref, 6, 0, 0, 2.0)
                usleep(13_000); _ = actuate(ref, 15, 0, 0, 2.0)
                usleep(13_000); _ = actuate(ref, 6, 0, 0, 2.0)
            } else {
                _ = actuate(ref, 6, 0, 0, 2.0)
            }
        }
    }
}
