import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let panel = PanelController()
    private var statusItem: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        case "state": try? panel.model.debugDump().write(toFile: "/tmp/ps_state.txt", atomically: true, encoding: .utf8)
        case "thumbs": RenderService.shared.loadThumbnails()
        case "peak":
            let sy = Synth.shared
            let txt = "peak=\(sy.peak) blocks=\(sy.blocks) engineRunning=\(AudioEngine.shared.running)\n"
            sy.peak = 0
            try? txt.write(toFile: "/tmp/ps_peak.txt", atomically: true, encoding: .utf8)
        default:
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
