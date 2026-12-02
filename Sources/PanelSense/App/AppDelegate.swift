import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let panel = PanelController()
    private var statusItem: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = AudioEngine.shared      // create the audio engine and its synth before any world touches Synth.shared
        panel.onOpenSettings = { SettingsWindowController.shared.show() }
        panel.start()
        updateStatusItem()
        Settings.shared.$showMenuBar.sink { [weak self] _ in DispatchQueue.main.async { self?.updateStatusItem() } }.store(in: &bag)
        Settings.shared.$hotkeyCode.merge(with: Settings.shared.$hotkeyModifiers).dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.panel.reloadHotKey() } }.store(in: &bag)
        Settings.shared.$masterVolume.dropFirst().sink { _ in DispatchQueue.main.async { AudioEngine.shared.refreshLevel() } }.store(in: &bag)

        // Test / automation hooks.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--dump-leaves"), i + 1 < args.count {
            LeafAtlas.contactSheet(LeafAtlas.loadOrGenerate(), to: args[i + 1]); exit(0)
        }
        _ = TrackpadActuator.shared            // resolve the private trackpad actuator now and log what loaded
        if args.contains("--show") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.panel.show(on: nil) } }
        if args.contains("--settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { SettingsWindowController.shared.show() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.panelsense.command"), object: nil, queue: .main) { [weak self] n in
            let cmd = n.userInfo?["cmd"] as? String ?? ""
            MainActor.assumeIsolated { self?.handle(cmd) }
        }
    }

    /// Debug/automation commands: `show`, `hide`, `settings`, `world:<id>`.
    private func handle(_ cmd: String) {
        switch cmd {
        case "show": panel.show(on: nil)
        case "hide": panel.hide()
        case "settings": SettingsWindowController.shared.show()
        case "state": try? (panel.model.debugDump() + "\ncontroller=\(panel.state) mouse=\(NSEvent.mouseLocation) buttons=\(NSEvent.pressedMouseButtons)").write(toFile: "/tmp/ps_state.txt", atomically: true, encoding: .utf8)
        case "thumbs": RenderService.shared.loadThumbnails()
        case "peak":
            let sy = Synth.shared
            let txt = "peak=\(sy.peak) blocks=\(sy.blocks) engineRunning=\(AudioEngine.shared.running)\n"
            sy.peak = 0
            try? txt.write(toFile: "/tmp/ps_peak.txt", atomically: true, encoding: .utf8)
        default:
            // opt:<world>:<key>:<value> sets an option exactly as the Settings UI does (used by the audit script)
            // gen:<name>:<value> sets a General setting (audit script)
            if cmd.hasPrefix("gen:") {
                let p = cmd.split(separator: ":").map(String.init)
                if p.count == 3 {
                    let st = Settings.shared
                    switch p[1] {
                    case "edge": st.edge = EdgeSide(rawValue: p[2]) ?? .right
                    case "delay": st.pushDelay = Double(p[2]) ?? 0.12
                    case "haptics": st.haptics = HapticsLevel(rawValue: p[2]) ?? .strong
                    case "volume": st.masterVolume = Double(p[2]) ?? 0.8
                    case "fullscreen": st.noFullScreen = p[2] == "1"
                    case "menubar": st.showMenuBar = p[2] == "1"
                    default: break
                    }
                }
                return
            }
            if cmd.hasPrefix("opt:") {
                let p = cmd.split(separator: ":").map(String.init)
                if p.count == 4, let w = WorldID(rawValue: p[1]) {
                    if let d = Double(p[3]) { Settings.shared.set(w, p[2], d) } else { Settings.shared.set(w, p[2], p[3]) }
                }
                return
            }
            if cmd.hasPrefix("world:"), let w = WorldID(rawValue: String(cmd.dropFirst(6))) { panel.model.select(w) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func updateStatusItem() {
        if Settings.shared.showMenuBar {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.button?.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "PanelSense")
                item.button?.image?.isTemplate = true
                let m = NSMenu()
                m.addItem(withTitle: "Show Panel", action: #selector(showPanel), keyEquivalent: "").target = self
                m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
                m.addItem(.separator())
                m.addItem(withTitle: "Quit PanelSense", action: #selector(quit), keyEquivalent: "q").target = self
                item.menu = m
                statusItem = item
            }
        } else if let s = statusItem {
            NSStatusBar.system.removeStatusItem(s)
            statusItem = nil
        }
    }

    @objc private func showPanel() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.panel.show(on: nil) } }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}
