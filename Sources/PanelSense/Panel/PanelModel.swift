import SwiftUI
import Combine

/// Worlds registry. Real worlds replace placeholders as milestones land.
@MainActor
enum WorldRegistry {
    static func make(_ id: WorldID) -> any World {
        switch id {
        case .water: return WaterWorld()
        case .sand: return SandWorld()
        case .leaves: return LeafWorld()
        case .tide: return NightTideWorld()
        case .harp: return LightHarpWorld()
        case .dots: return DotFieldWorld()
        }
    }
}

@MainActor
final class PanelModel: ObservableObject {
    let settings = Settings.shared
    @Published private(set) var current: WorldID
    @Published var chromeVisible = true
    @Published private(set) var isVisible = false
    /// Direction of the last switch, for transitions (+1 = to the right).
    @Published private(set) var direction = 1

    weak var container: WorldContainerView?
    var onOpenSettings: (() -> Void)?
    var onHide: (() -> Void)?
    private var worlds: [WorldID: any World] = [:]
    private var views: [WorldID: NSView] = [:]
    private var chromeTimer: Timer?
    private var bag = Set<AnyCancellable>()

    var switcherWorlds: [WorldID] { settings.enabledWorlds }

    /// A preview model (Settings window) never changes the remembered world and may show worlds that aren't in the switcher.
    let isPreview: Bool

    init(preview: Bool = false) {
        isPreview = preview
        let s = Settings.shared
        current = s.enabledWorlds.contains(s.lastWorld) ? s.lastWorld : (s.enabledWorlds.first ?? .water)
        settings.$enabledWorlds.sink { [weak self] list in
            guard let self, !self.isPreview else { return }
            if !list.contains(self.current), let f = list.first { self.select(f, animated: false) }
        }.store(in: &bag)
        settings.$optionsRevision.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isVisible else { return }
                let rebuilt = self.currentWorld.settingsChanged()
                if rebuilt && self.isPreview { self.container?.dip() }
            }
        }.store(in: &bag)
    }

    func world(_ id: WorldID) -> any World {
        if let w = worlds[id] { return w }
        let w = WorldRegistry.make(id)
        worlds[id] = w
        return w
    }
    var currentWorld: any World { world(current) }

    func view(for id: WorldID) -> NSView {
        if let v = views[id] { return v }
        let v = world(id).makeView(settings: WorldSettings(world: id, store: settings))
        views[id] = v
        return v
    }

    func select(_ id: WorldID, animated: Bool = true) {
        guard id != current else { return }
        let list = switcherWorlds
        if let a = list.firstIndex(of: current), let b = list.firstIndex(of: id) { direction = b > a ? 1 : -1 }
        if isVisible { currentWorld.disappear() }
        current = id
        if !isPreview { settings.lastWorld = id }
        if isVisible { _ = view(for: id); currentWorld.appear() }
        flashChrome()
    }

    /// Move to the neighbouring world in the switcher. Returns false at the ends.
    @discardableResult
    func step(_ delta: Int) -> Bool {
        let list = switcherWorlds
        guard list.count > 1, let i = list.firstIndex(of: current) else { return false }
        let j = (i + delta + list.count) % list.count
        select(list[j])
        return true
    }

    func panelWillShow() {
        isVisible = true
        _ = view(for: current)
        currentWorld.appear()
        flashChrome()
    }

    func panelDidHide() {
        isVisible = false
        for w in worlds.values { w.disappear() }
        chromeTimer?.invalidate()
    }

    func flashChrome() {
        chromeTimer?.invalidate()
        withAnimation(.easeOut(duration: 0.35)) { chromeVisible = true }
        chromeTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { withAnimation(.easeInOut(duration: 0.8)) { self?.chromeVisible = false } }
        }
    }
}
