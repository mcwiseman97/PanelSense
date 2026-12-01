import SwiftUI

enum SettingsSection: String { case worlds = "Worlds", general = "General" }

extension Notification.Name {
    static let settingsWindowVisibility = Notification.Name("PanelSense.settingsWindowVisibility")
}

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @State private var section: SettingsSection = .worlds
    @State private var selected: WorldID = Settings.shared.lastWorld

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch section {
                case .worlds: WorldsSection(settings: settings, selected: $selected)
                case .general: GeneralSection(settings: settings)
                }
            }
            .padding(.top, 52)
            .transition(.opacity)
            .id(section)

            CapsuleSegmented(options: [("Worlds", SettingsSection.worlds), ("General", .general)],
                             selection: $section, minSegmentWidth: 78)
                .padding(.top, 12)
        }
        .frame(width: 760, height: 540)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.22), value: section)
        .onAppear { RenderService.shared.loadThumbnails() }
    }
}

// MARK: - Worlds

struct WorldsSection: View {
    @ObservedObject var settings: Settings
    @Binding var selected: WorldID

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            WorldPreview(selected: selected)
                .frame(width: 248, height: 452)
            VStack(alignment: .leading, spacing: 0) {
                Shelf(settings: settings, selected: $selected)
                    .frame(height: 84)
                OptionsPanel(settings: settings, world: selected)
                    .padding(.top, 18)
            }
            .frame(width: 432, alignment: .topLeading)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 28)
        .padding(.top, 8)
    }
}

// MARK: Live preview

struct WorldPreview: View {
    let selected: WorldID
    @StateObject private var model = PanelModel(preview: true)
    @State private var visible = false

    var body: some View {
        PanelRootView(model: model, settings: Settings.shared)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
            .onAppear { model.select(selected, animated: false); start() }
            .onDisappear { stop() }
            .onChange(of: selected) { _, w in model.select(w) }
            .onReceive(NotificationCenter.default.publisher(for: .settingsWindowVisibility)) { n in
                if (n.object as? Bool) == true { start() } else { stop() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Live preview of \(selected.title)")
    }

    private func start() {
        guard !visible else { return }
        visible = true
        model.panelWillShow()
        AudioEngine.shared.start()
    }
    private func stop() {
        guard visible else { return }
        visible = false
        model.panelDidHide()
        AudioEngine.shared.stop()
    }
}

// MARK: Shelf

struct Shelf: View {
    @ObservedObject var settings: Settings
    @Binding var selected: WorldID
    @ObservedObject private var render = RenderService.shared
    @State private var dragging: WorldID?
    @State private var dragOffset: CGFloat = 0
    @State private var target = 0

    private let tile: CGFloat = 64, gap: CGFloat = 6, divider: CGFloat = 12

    private var base: [WorldID] { settings.enabledWorlds + WorldID.allCases.filter { !settings.enabledWorlds.contains($0) } }
    private var order: [WorldID] {
        guard let d = dragging, let from = base.firstIndex(of: d) else { return base }
        var o = base; o.remove(at: from); o.insert(d, at: min(target, o.count)); return o
    }
    private var enabledCount: Int {
        let e = settings.enabledWorlds.count
        guard let d = dragging, !settings.enabledWorlds.contains(d) else { return e }
        return target < e ? e + 1 : e
    }
    private func slotX(_ i: Int, _ ec: Int) -> CGFloat { CGFloat(i) * (tile + gap) + ((i >= ec && ec > 0 && ec < WorldID.allCases.count) ? divider : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                GroupLabel("In the switcher")
                Spacer()
                Text("Hold and drag to reorder").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                let o = order, ec = enabledCount
                ForEach(WorldID.allCases) { w in
                    let idx = o.firstIndex(of: w) ?? 0
                    let isDrag = dragging == w
                    let baseIdx = base.firstIndex(of: w) ?? 0
                    let x = isDrag ? slotX(baseIdx, settings.enabledWorlds.count) + dragOffset : slotX(idx, ec)
                    ShelfTile(world: w, selected: selected == w, enabled: dragging == w ? (idx < ec) : settings.isEnabled(w),
                              image: render.thumbs[w], onToggle: { toggle(w) })
                        .frame(width: tile)
                        .offset(x: x)
                        .zIndex(isDrag ? 2 : 0)
                        .scaleEffect(isDrag ? 1.06 : 1)
                        .shadow(color: .black.opacity(isDrag ? 0.3 : 0), radius: 8, y: 4)
                        .animation(isDrag ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: x)
                        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selected = w } }
                        .gesture(LongPressGesture(minimumDuration: 0.18).sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { v in if case .second(true, let d?) = v { drag(w, d.translation.width) } }
                            .onEnded { _ in drop() })
                }
            }
            .frame(width: slotX(WorldID.allCases.count - 1, enabledCount) + tile + 8, height: tile + 22, alignment: .topLeading)
            .padding(.top, 5)
            }
            .frame(height: tile + 28)
        }
    }

    private func drag(_ w: WorldID, _ dx: CGFloat) {
        if dragging == nil {
            dragging = w
            target = base.firstIndex(of: w) ?? 0
            selected = w
        }
        guard let from = base.firstIndex(of: w) else { return }
        dragOffset = dx
        let centre = slotX(from, settings.enabledWorlds.count) + tile / 2 + dx
        var idx = Int((centre - tile / 2) / (tile + gap) + 0.5)
        let e = settings.enabledWorlds.count
        idx = settings.isEnabled(w) ? min(max(idx, 0), e - 1) : min(max(idx, 0), WorldID.allCases.count - 1)
        if idx != target { target = idx; Haptics.shared.playUI(.alignment) }
    }

    private func drop() {
        guard dragging != nil else { return }
        let o = order, ec = enabledCount
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.enabledWorlds = Array(o.prefix(ec))
            dragging = nil; dragOffset = 0
        }
    }

    private func toggle(_ w: WorldID) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { settings.setEnabled(w, !settings.isEnabled(w)) }
        Haptics.shared.playUI(.alignment)
    }
}

struct ShelfTile: View {
    let world: WorldID
    let selected: Bool
    let enabled: Bool
    let image: NSImage?
    var onToggle: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.08))
                    if let image {
                        Image(nsImage: image).resizable().scaledToFill()
                            .saturation(enabled ? 1 : 0.15)
                            .opacity(enabled ? 1 : 0.55)
                    } else {
                        Image(systemName: world.symbol).font(.system(size: 20)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).inset(by: -2).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
                Button(action: onToggle) {
                    ZStack {
                        Circle().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 20, height: 20)
                        Circle().fill(enabled ? Color.accentColor : Color.primary.opacity(0.18)).frame(width: 16, height: 16)
                        Image(systemName: enabled ? "checkmark" : "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(enabled ? Color.white : Color.primary.opacity(0.6))
                    }
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -5)
                .accessibilityLabel("\(world.title) in switcher")
                .accessibilityValue(enabled ? "On" : "Off")
            }
            Text(world.title).font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(enabled ? (selected ? Color.primary : Color.secondary) : Color.secondary.opacity(0.6))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(world.title)
    }
}

// MARK: Options

struct OptionsPanel: View {
    @ObservedObject var settings: Settings
    let world: WorldID

    private var rows: [[OptionSpec]] {
        var out: [[OptionSpec]] = []
        var i = 0
        let s = WorldOptions.specs(world)
        while i < s.count {
            if s[i].half, i + 1 < s.count, s[i + 1].half { out.append([s[i], s[i + 1]]); i += 2 } else { out.append([s[i]]); i += 1 }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(world.title).font(.system(size: 20, weight: .semibold))
                Text(WorldOptions.blurb(world)).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(rows.indices, id: \.self) { r in
                        HStack(alignment: .top, spacing: 24) {
                            ForEach(rows[r]) { spec in
                                OptionGroup(settings: settings, world: world, spec: spec)
                                    .frame(maxWidth: rows[r].count > 1 ? .infinity : nil, alignment: .leading)
                            }
                        }
                    }
                    Color.clear.frame(height: 4)
                }
                .padding(.top, 18)
                .padding(.bottom, 8)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            HStack {
                Spacer()
                Button("Reset to defaults") {
                    settings.resetOptions(world); RenderService.shared.invalidate(world)
                    Haptics.shared.playUI(.levelChange)
                }
                .buttonStyle(.plain)
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .accessibilityLabel("Reset \(world.title) to defaults")
            }
            .padding(.top, 6)
        }
        .id(world)
        .transition(.opacity)
    }
}

struct OptionGroup: View {
    @ObservedObject var settings: Settings
    let world: WorldID
    let spec: OptionSpec

    private func sBinding() -> Binding<String> {
        Binding(get: { settings.string(world, spec.key, default: spec.defaultString) },
                set: { settings.set(world, spec.key, $0); RenderService.shared.invalidate(world) })
    }
    private func dBinding() -> Binding<Double> {
        Binding(get: { settings.double(world, spec.key, default: spec.defaultDouble) },
                set: { settings.set(world, spec.key, $0); RenderService.shared.invalidate(world) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupLabel(spec.title)
            switch spec.control {
            case .segmented(let c): CapsuleSegmented(options: c.map { ($0.label, $0.value) }, selection: sBinding())
            case .numeric(let c): CapsuleSegmented(options: c.map { ($0.1, $0.0) }, selection: dBinding())
            case .swatches(let c): SwatchChoice(choices: c, selection: sBinding())
            case .chips(let c): ChoiceChips(choices: c, selection: sBinding())
            case .slider(let detents, let l, let r):
                SlimSlider(value: dBinding(), detents: detents, left: l, right: r, label: spec.title).frame(maxWidth: 360)
            case .button(let label, let token):
                Button {
                    settings.set(world, token, Date().timeIntervalSince1970)
                    Haptics.shared.playUI(.levelChange)
                } label: {
                    Text(label).font(.system(size: 13)).padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
            }
        }
    }
}
