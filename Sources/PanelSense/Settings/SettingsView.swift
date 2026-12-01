import SwiftUI

enum SettingsSection: String { case worlds = "Worlds", general = "General" }

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @State private var section: SettingsSection = .worlds
    @State private var selected: WorldID = .water

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch section {
                case .worlds: WorldsSection(settings: settings, selected: $selected)
                case .general: GeneralSection(settings: settings)
                }
            }
            .padding(.top, 56)
            .transition(.opacity)
            .id(section)

            // Titlebar-area control
            CapsuleSegmented(options: [("Worlds", SettingsSection.worlds), ("General", .general)],
                             selection: $section, minSegmentWidth: 74)
                .padding(.top, 14)
        }
        .frame(width: 760, height: 540)
        .animation(.easeInOut(duration: 0.2), value: section)
    }
}

// MARK: - Worlds (skeleton: shelf + membership; live preview and options arrive in Milestone 5)

struct WorldsSection: View {
    @ObservedObject var settings: Settings
    @Binding var selected: WorldID

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(Text("Live preview").font(.system(size: 13)).foregroundStyle(.tertiary))
                .frame(width: 240, height: 420)
            VStack(alignment: .leading, spacing: 24) {
                GroupLabel("In the switcher")
                HStack(spacing: 8) {
                    ForEach(WorldID.allCases) { w in
                        Tile(world: w, selected: selected == w, enabled: settings.isEnabled(w),
                             onSelect: { selected = w },
                             onToggle: { settings.setEnabled(w, !settings.isEnabled(w)) })
                    }
                }
                Text(selected.title).font(.system(size: 20, weight: .semibold))
                Text("Options for this world arrive in a later milestone.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 32)
        .padding(.top, 16)
    }
}

struct Tile: View {
    let world: WorldID
    let selected: Bool
    let enabled: Bool
    var onSelect: () -> Void
    var onToggle: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(selected ? 0.14 : 0.07))
                    .overlay(Image(systemName: world.symbol).font(.system(size: 22)).foregroundStyle(.primary.opacity(enabled ? 0.9 : 0.4)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
                    .frame(width: 64, height: 64)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(world.title)
            Button(action: onToggle) {
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                    .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(2))
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
            .accessibilityLabel("\(world.title) in switcher")
            .accessibilityValue(enabled ? "On" : "Off")
        }
    }
}

// MARK: - General (skeleton)

struct GeneralSection: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                GroupLabel("Edge")
                CapsuleSegmented(options: [("Right", EdgeSide.right), ("Left", .left)], selection: $settings.edge, minSegmentWidth: 70)
            }
            VStack(alignment: .leading, spacing: 12) {
                GroupLabel("Feel")
                CapsuleSegmented(options: HapticsLevel.allCases.map { ($0.label, $0) }, selection: $settings.haptics, minSegmentWidth: 70)
            }
            Spacer()
            Text("PanelSense 1.0").font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(32)
    }
}

struct GroupLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(.secondary)
    }
}
