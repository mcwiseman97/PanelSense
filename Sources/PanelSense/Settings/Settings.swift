import SwiftUI
import Combine

enum EdgeSide: String, CaseIterable, Identifiable {
    case right, left
    var id: String { rawValue }
}

enum HapticsLevel: String, CaseIterable, Identifiable {
    case off, subtle, normal, strong, maximum
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum WorldID: String, CaseIterable, Identifiable, Codable {
    // the original six
    case leaves, water, sand, tide, harp, dots
    // added later (start disabled in the switcher, visible on the Settings shelf)
    case candle, frost, snow, smoke, mercury, pendulum, moss, rockpool, clay, origami
    var id: String { rawValue }

    /// Worlds enabled in the switcher on a fresh install.
    static let defaultEnabled: [WorldID] = [.leaves, .water, .sand, .tide, .harp, .dots]

    var title: String {
        switch self {
        case .leaves: "Leaf Pile"; case .water: "Still Water"; case .sand: "Raked Sand"
        case .tide: "Night Tide"; case .harp: "Light Harp"; case .dots: "Dot Field"
        case .candle: "Candle Flame"; case .frost: "Window Frost"; case .snow: "Snow Globe"
        case .smoke: "Smoke"; case .mercury: "Mercury"; case .pendulum: "Pendulum Waves"
        case .moss: "Moss & Fur"; case .rockpool: "Rock Pool"; case .clay: "Wet Clay"; case .origami: "Origami"
        }
    }
    var hint: String {
        switch self {
        case .leaves: "Push your cursor through the leaves."
        case .water: "Drag to ripple. Click to drop a stone in."
        case .sand: "Hold and drag to rake."
        case .tide: "Sweep through the dark to wake the plankton."
        case .harp: "Sweep across the strings."
        case .dots: "Move through it. Click to send a wave."
        case .candle: "Blow on the flame, or click it to snuff. Strike the match to relight."
        case .frost: "Breathe on the glass. Drag to wipe."
        case .snow: "Drag to shake the globe."
        case .smoke: "Move through the smoke."
        case .mercury: "Push the beads together. Click to split them."
        case .pendulum: "Nudge a pendulum."
        case .moss: "Stroke the surface. Hold to press."
        case .rockpool: "Touch the anemones. Drag to ripple."
        case .clay: "Press and smooth the clay."
        case .origami: "Drag a corner to fold. Click to unfold."
        }
    }
    var symbol: String {
        switch self {
        case .leaves: "leaf.fill"; case .water: "drop.fill"; case .sand: "water.waves"
        case .tide: "moon.stars.fill"; case .harp: "waveform.path"; case .dots: "circle.grid.3x3.fill"
        case .candle: "flame.fill"; case .frost: "wind.snow"; case .snow: "snowflake.circle.fill"
        case .smoke: "cloud.fill"; case .mercury: "circle.hexagongrid.fill"; case .pendulum: "metronome.fill"
        case .moss: "pawprint.fill"; case .rockpool: "fish.fill"; case .clay: "hand.raised.fill"; case .origami: "paperplane.fill"
        }
    }
}

/// The one persisted settings model. Everything lives in UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var edge: EdgeSide { didSet { d.set(edge.rawValue, forKey: "edge") } }
    /// nil = the display that has the cursor.
    @Published var displayID: UInt32? {
        didSet { if let v = displayID { d.set(Int(v), forKey: "displayID") } else { d.removeObject(forKey: "displayID") } }
    }
    /// Seconds. 0 ... 0.4
    @Published var pushDelay: Double { didSet { d.set(pushDelay, forKey: "pushDelay") } }
    @Published var hotkeyCode: Int { didSet { d.set(hotkeyCode, forKey: "hotkeyCode") } }
    @Published var hotkeyLabel: String { didSet { d.set(hotkeyLabel, forKey: "hotkeyLabel") } }
    @Published var hotkeyModifiers: Int { didSet { d.set(hotkeyModifiers, forKey: "hotkeyMods") } }
    @Published var noFullScreen: Bool { didSet { d.set(noFullScreen, forKey: "noFullScreen") } }
    @Published var haptics: HapticsLevel { didSet { d.set(haptics.rawValue, forKey: "haptics") } }
    @Published var masterVolume: Double { didSet { d.set(masterVolume, forKey: "masterVolume") } }
    @Published var quietOnCall: Bool { didSet { d.set(quietOnCall, forKey: "quietOnCall") } }
    @Published var showMenuBar: Bool { didSet { d.set(showMenuBar, forKey: "showMenuBar") } }
    @Published var soundOn: Bool { didSet { d.set(soundOn, forKey: "soundOn") } }
    @Published var lastWorld: WorldID { didSet { d.set(lastWorld.rawValue, forKey: "lastWorld") } }
    /// Ordered list of worlds shown in the switcher.
    @Published var enabledWorlds: [WorldID] {
        didSet { d.set(enabledWorlds.map(\.rawValue), forKey: "enabledWorlds") }
    }
    /// Bumped whenever a per-world option changes so observers can refresh.
    @Published private(set) var optionsRevision = 0

    private init() {
        edge = EdgeSide(rawValue: d.string(forKey: "edge") ?? "") ?? .right
        displayID = d.object(forKey: "displayID") != nil ? UInt32(d.integer(forKey: "displayID")) : nil
        pushDelay = d.object(forKey: "pushDelay") as? Double ?? 0.12
        hotkeyCode = d.object(forKey: "hotkeyCode") as? Int ?? 49   // space
        hotkeyLabel = d.string(forKey: "hotkeyLabel") ?? "Space"
        hotkeyModifiers = d.object(forKey: "hotkeyMods") as? Int ?? (4096 | 2048) // control + option (Carbon)
        noFullScreen = d.bool(forKey: "noFullScreen")
        // "full" was the old default; it now means Strong, since Normal felt too gentle
        let storedHaptics = d.string(forKey: "haptics") ?? ""
        haptics = HapticsLevel(rawValue: storedHaptics == "full" ? "strong" : storedHaptics) ?? .strong
        masterVolume = d.object(forKey: "masterVolume") as? Double ?? 0.8
        quietOnCall = d.object(forKey: "quietOnCall") as? Bool ?? true
        showMenuBar = d.object(forKey: "showMenuBar") as? Bool ?? true
        soundOn = d.object(forKey: "soundOn") as? Bool ?? true
        lastWorld = WorldID(rawValue: d.string(forKey: "lastWorld") ?? "") ?? .water
        let stored = (d.stringArray(forKey: "enabledWorlds") ?? WorldID.defaultEnabled.map(\.rawValue)).compactMap(WorldID.init(rawValue:))
        enabledWorlds = stored.isEmpty ? WorldID.defaultEnabled : stored
    }

    // MARK: Per-world options (stored as "opt.<world>.<key>")

    func string(_ w: WorldID, _ key: String, default def: String) -> String {
        d.string(forKey: "opt.\(w.rawValue).\(key)") ?? def
    }
    func double(_ w: WorldID, _ key: String, default def: Double) -> Double {
        d.object(forKey: "opt.\(w.rawValue).\(key)") as? Double ?? def
    }
    func set(_ w: WorldID, _ key: String, _ value: Any) {
        d.set(value, forKey: "opt.\(w.rawValue).\(key)")
        optionsRevision += 1
    }
    func resetOptions(_ w: WorldID) {
        let prefix = "opt.\(w.rawValue)."
        for k in d.dictionaryRepresentation().keys where k.hasPrefix(prefix) { d.removeObject(forKey: k) }
        optionsRevision += 1
    }

    // MARK: Switcher membership

    func isEnabled(_ w: WorldID) -> Bool { enabledWorlds.contains(w) }
    func setEnabled(_ w: WorldID, _ on: Bool) {
        if on, !enabledWorlds.contains(w) { enabledWorlds.append(w) }
        if !on, enabledWorlds.count > 1 { enabledWorlds.removeAll { $0 == w } }
    }
}

/// Read-only view of the options for one world, handed to the world on creation.
struct WorldSettings {
    let world: WorldID
    let store: Settings
    func string(_ key: String, _ def: String) -> String { store.string(world, key, default: def) }
    func double(_ key: String, _ def: Double) -> Double { store.double(world, key, default: def) }
}
