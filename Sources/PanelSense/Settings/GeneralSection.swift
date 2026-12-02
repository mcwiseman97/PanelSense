import SwiftUI
import ServiceManagement

struct GeneralSection: View {
    @ObservedObject var settings: Settings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        GroupLabel("Edge")
                        DisplayDiagram(settings: settings)
                            .frame(width: 348, height: 150)
                        SettingRow(title: "Any display under the cursor") {
                            PillToggle(isOn: Binding(get: { settings.displayID == nil }, set: { on in
                                settings.displayID = on ? nil : (NSScreen.screens.first(where: { ScreenGeometry.edgeIsExposed(settings.edge, of: $0) })?.displayID ?? NSScreen.main?.displayID)
                            }), label: "Any display under the cursor")
                        }
                        .frame(width: 348)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        GroupLabel("System")
                        SettingRow(title: "Launch at login", caption: loginError) {
                            PillToggle(isOn: Binding(get: { launchAtLogin }, set: { setLogin($0) }), label: "Launch at login")
                        }
                        SettingRow(title: "Show in menu bar") { PillToggle(isOn: $settings.showMenuBar, label: "Show in menu bar") }
                    }
                    .frame(width: 348)
                }
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        GroupLabel("Opening")
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text("Push delay").font(.system(size: 13)); Spacer(); Text(settings.pushDelay < 0.005 ? "Instant" : "\(Int((settings.pushDelay * 1000).rounded())) ms").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit() }
                            SlimSlider(value: $settings.pushDelay, range: 0...0.4, detents: [0, 0.12], left: "Instant", right: "Deliberate", label: "Push delay")
                        }
                        SettingRow(title: "Shortcut") { HotkeyRecorder(settings: settings) }
                        SettingRow(title: "Don't open over full-screen apps") { PillToggle(isOn: $settings.noFullScreen, label: "Don't open over full-screen apps") }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        GroupLabel("Feel")
                        SettingRow(title: "Haptics") {
                            HStack(spacing: 10) {
                                CapsuleSegmented(options: HapticsLevel.allCases.map { ($0.label, $0) }, selection: Binding(get: { settings.haptics }, set: { settings.haptics = $0; Haptics.shared.test() }))
                                Button("Test") { Haptics.shared.test() }
                                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Capsule().fill(.white.opacity(0.10)))
                                    .accessibilityLabel("Test haptics")
                            }
                        }
                        if settings.haptics == .maximum {
                            Text(Haptics.shared.maximumAvailable ? "Maximum is experimental: it uses a private macOS API to drive the trackpad directly." : "Maximum is unavailable on this Mac, so Strong is used instead.")
                                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Master volume").font(.system(size: 13))
                            SlimSlider(value: $settings.masterVolume, detents: [0.8], label: "Master volume")
                        }
                        SettingRow(title: "Quiet when I'm on a call", caption: "While any app is using the mic") {
                            PillToggle(isOn: $settings.quietOnCall, label: "Quiet when I'm on a call")
                        }
                    }
                }
                .frame(width: 320)
            }
            Spacer(minLength: 0)
            Text("PanelSense \(version)").font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, 18)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change: move PanelSense to Applications first"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Display arrangement

struct DisplayDiagram: View {
    @ObservedObject var settings: Settings
    @State private var screens: [NSScreen] = NSScreen.screens

    var body: some View {
        GeometryReader { g in
            let union = screens.reduce(CGRect.null) { $0.union($1.frame) }
            let pad: CGFloat = 14
            let sc = min((g.size.width - pad * 2) / max(union.width, 1), (g.size.height - pad * 2) / max(union.height, 1))
            let ox = (g.size.width - union.width * sc) / 2, oy = (g.size.height - union.height * sc) / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04))
                ForEach(Array(screens.enumerated()), id: \.offset) { _, s in
                    let r = CGRect(x: ox + (s.frame.minX - union.minX) * sc, y: oy + (union.maxY - s.frame.maxY) * sc, width: s.frame.width * sc, height: s.frame.height * sc)
                    DisplayTile(settings: settings, screen: s, rect: r)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Display arrangement. Choose which display edge opens the panel.")
    }
}

struct DisplayTile: View {
    @ObservedObject var settings: Settings
    let screen: NSScreen
    let rect: CGRect

    private func chosen(_ side: EdgeSide) -> Bool { settings.edge == side && (settings.displayID == nil || settings.displayID == screen.displayID) }
    private func ghost(_ side: EdgeSide) -> Bool { settings.displayID == nil && settings.edge == side }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            VStack(spacing: 2) {
                Text(screen.localizedName).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
                if screen == NSScreen.screens.first { Text("Main").font(.system(size: 9)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 14)
            .foregroundStyle(.secondary)
            edge(.left); edge(.right)
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    @ViewBuilder private func edge(_ side: EdgeSide) -> some View {
        let exposed = ScreenGeometry.edgeIsExposed(side, of: screen)
        let on = chosen(side) && exposed
        HStack {
            if side == .right { Spacer(minLength: 0) }
            Button {
                guard exposed else { return }
                withAnimation(.easeOut(duration: 0.2)) { settings.edge = side; if settings.displayID != nil { settings.displayID = screen.displayID } }
                Haptics.shared.playUI(.alignment)
            } label: {
                ZStack {
                    Color.clear.frame(width: 16)
                    Capsule()
                        .fill(on ? Color.accentColor : (ghost(side) && exposed ? Color.accentColor.opacity(0.45) : Color.primary.opacity(exposed ? 0.14 : 0.05)))
                        .frame(width: 3, height: max(14, rect.height - 18))
                        .shadow(color: on ? Color.accentColor.opacity(0.9) : .clear, radius: 5)
                        .shadow(color: on ? Color.accentColor.opacity(0.5) : .clear, radius: 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!exposed)
            .accessibilityLabel("\(screen.localizedName), \(side == .left ? "left" : "right") edge")
            .accessibilityValue(on ? "Selected" : (exposed ? "Not selected" : "Unavailable, touches another display"))
            if side == .left { Spacer(minLength: 0) }
        }
        .padding(side == .left ? .leading : .trailing, 1)
    }
}
