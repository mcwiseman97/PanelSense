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
        case .candle: return ViewWorld<CandleView>(.candle)
        case .frost: return ViewWorld<FrostView>(.frost)
        case .snow: return ViewWorld<SnowGlobeView>(.snow)
        case .smoke: return ViewWorld<SmokeView>(.smoke)
        case .mercury: return ViewWorld<MercuryView>(.mercury)
        case .pendulum: return ViewWorld<PendulumView>(.pendulum)
        case .moss: return ViewWorld<MossFurView>(.moss)
        case .clay: return ViewWorld<ClayView>(.clay)
        case .origami: return ViewWorld<OrigamiView>(.origami)
        case .rockpool: return ViewWorld<RockPoolView>(.rockpool)
        default: return WaterWorld()      // replaced world by world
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
                if self.isPreview { self.scheduleDemo() }
                self.verifyRendering(after: 0.45)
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

    func debugDump() -> String {
        views.map { "\($0.key.rawValue): " + (($0.value as? MetalSurfaceView)?.debugState ?? "?") }.sorted().joined(separator: "\n") + "\ncurrent=\(current) visible=\(isVisible)"
    }

    private var framesAtShow = 0
    private var demoWork: DispatchWorkItem?
    /// After an option changes in Settings, play a short gesture in the preview so the change is seen and heard.
    func scheduleDemo() {
        demoWork?.cancel()
        let w = DispatchWorkItem { [weak self] in guard let self, self.isVisible else { return }; self.currentWorld.demo() }
        demoWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: w)
    }

    func panelWillShow() {
        isVisible = true
        _ = view(for: current)
        framesAtShow = (views[current] as? MetalSurfaceView)?.framesRendered ?? 0
        currentWorld.appear()
        flashChrome()
    }

    /// Stage 1 (≈250 ms after reveal): if the current world presented no frames, rebuild its display link.
    /// Stage 2 (≈600 ms): if it is still silent, throw the world away and build a fresh one.
    func healthCheck(stage: Int) {
        guard isVisible, let v = views[current] as? MetalSurfaceView else { return }
        if v.framesRendered > framesAtShow + 2 { return }
        if stage == 1 {
            NSLog("PanelSense: \(current.rawValue) not rendering after reveal, restarting display link")
            v.restartRendering()
        } else {
            NSLog("PanelSense: \(current.rawValue) still not rendering, rebuilding the world")
            let id = current
            worlds[id]?.disappear()
            worlds[id] = nil; views[id] = nil
            container?.reset()
            container?.display(id, view: view(for: id), direction: 1)
            framesAtShow = 0
            world(id).appear()
        }
    }

    /// After an option change the world may have rebuilt buffers or pipelines; if it stops presenting frames, restart it, then rebuild it.
    func verifyRendering(after delay: TimeInterval, escalate: Bool = false) {
        guard isVisible, let v = views[current] as? MetalSurfaceView else { return }
        let id = current, before = v.framesRendered
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isVisible, self.current == id, let v = self.views[id] as? MetalSurfaceView else { return }
            if v.framesRendered > before + 1 { return }
            if !escalate {
                NSLog("PanelSense: \(id.rawValue) stopped presenting after an option change, restarting display link")
                v.restartRendering()
                self.verifyRendering(after: 0.5, escalate: true)
            } else {
                NSLog("PanelSense: \(id.rawValue) still silent after an option change, rebuilding the world")
                self.worlds[id]?.disappear(); self.worlds[id] = nil; self.views[id] = nil
                self.container?.reset()
                self.container?.display(id, view: self.view(for: id), direction: 1)
                self.world(id).appear()
            }
        }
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
