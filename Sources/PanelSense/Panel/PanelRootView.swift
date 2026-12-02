import SwiftUI

struct PanelRootView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var settings: Settings
    @Namespace private var ns
    var onOpenSettings: () -> Void = {}

    private var hint: String {
        if model.current == .sand { return (SandTool(rawValue: settings.string(.sand, "tool", default: "rake")) ?? .rake).hint }
        if model.current == .clay { return (ClayTool(rawValue: settings.string(.clay, "tool", default: "auto")) ?? .auto).hint }
        return model.current.hint
    }

    var body: some View {
        ZStack {
            WorldContainer(model: model)

            // Legibility scrims
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom).frame(height: 120)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.current.title)
                            .font(.system(size: 20, weight: .semibold, design: .default))
                            .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
                        Text(hint)
                            .font(.system(size: 13))
                            .opacity(0.78)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                    }
                    .foregroundStyle(.white)
                    .opacity(model.chromeVisible ? 1 : 0)
                    .allowsHitTesting(false)
                    .id(model.current)
                    .transition(.opacity)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 10) {
                        SoundButton(on: settings.soundOn) { settings.soundOn.toggle(); AudioEngine.shared.refreshLevel() }
                        if model.current == .clay { ClayToolPicker(settings: settings, onChange: { model.flashChrome() }) }
                        if model.current == .sand {
                            SandToolPicker(settings: settings, onChange: { model.flashChrome() })
                            Button { (model.world(.sand) as? SandWorld)?.smooth() } label: {
                                Text("Smooth")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .padding(.horizontal, 14).frame(height: 28)
                                    .background(Glass().clipShape(Capsule()))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel("Smooth the sand")
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                Spacer()
                if model.switcherWorlds.count > 1 {
                    Switcher(model: model, ns: ns)
                        .padding(.bottom, 16)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

struct SoundButton: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 0.95 : 0.6))
                .frame(width: 30, height: 30)
                .background(Glass().clipShape(Circle()))
                .overlay(Circle().strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.22), lineWidth: contrast == .increased ? 1 : 0.5))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(on ? "Sound on" : "Sound off")
        .accessibilityHint("Toggles sound for all worlds")
    }
}

struct Switcher: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var model: PanelModel
    @ObservedObject private var settings = Settings.shared
    var ns: Namespace.ID
    private func item(_ id: WorldID) -> some View {
        let selected = id == model.current
        return Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { model.select(id) }
        } label: {
            Image(systemName: id.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(selected ? 1 : (contrast == .increased ? 0.9 : 0.66)))
                .frame(width: 42, height: 36)
                .background {
                    if selected {
                        Capsule().fill(.white.opacity(0.24))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                            .matchedGeometryEffect(id: "sel", in: ns)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(id.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(id)
    }

    private let visible = 7
    var body: some View {
        let list = model.switcherWorlds
        let row = HStack(spacing: 2) { ForEach(list) { item($0) } }
        Group {
            if list.count > visible {
                // more than seven: a scrolling pill with soft edge fades, selection kept in view
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { row }
                        .frame(width: CGFloat(visible) * 44 - 2)
                        .mask(HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                            Rectangle().fill(.black)
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                        })
                        .onChange(of: model.current) { _, c in withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(c, anchor: .center) } }
                        .onAppear { proxy.scrollTo(model.current, anchor: .center) }
                }
            } else { row }
        }
        .padding(5)
        .background(Glass().clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.25), lineWidth: contrast == .increased ? 1 : 0.5))
        .overlay(Capsule().inset(by: 0.5).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("World switcher")
    }
}


/// Compact glass tool picker for the Sand world.
struct SandToolPicker: View {
    @ObservedObject var settings: Settings
    var onChange: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var ns
    private var current: SandTool { SandTool(rawValue: settings.string(.sand, "tool", default: "rake")) ?? .rake }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(SandTool.allCases) { t in
                let on = t == current
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { settings.set(.sand, "tool", t.rawValue) }
                    Haptics.shared.playUI(.alignment)
                    onChange()
                } label: {
                    Group {
                        if t == .finger { Image(systemName: "hand.point.up.left.fill").font(.system(size: 12, weight: .medium)) }
                        else { SandToolIcon(tool: t.rawValue).frame(width: 15, height: 15) }
                    }
                    .foregroundStyle(.white.opacity(on ? 1 : 0.62))
                    .frame(width: 30, height: 28)
                    .background {
                        if on { Capsule().fill(.white.opacity(0.24)).matchedGeometryEffect(id: "sel", in: ns) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Rectangle().fill(.white.opacity(0.22)).frame(width: 0.5, height: 16).padding(.horizontal, 3)
            let wheelOn = settings.string(.clay, "wheel", default: "off") == "on"
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { settings.set(.clay, "wheel", wheelOn ? "off" : "on") }
                Haptics.shared.playUI(.levelChange); onChange()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(wheelOn ? 1 : 0.62))
                    .frame(width: 34, height: 28)
                    .background { if wheelOn { Capsule().fill(.white.opacity(0.24)) } }
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Potter's wheel")
            .accessibilityAddTraits(wheelOn ? .isSelected : [])
        }
        .padding(3)
        .background(Glass().clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.22), lineWidth: contrast == .increased ? 1 : 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sand tools")
    }
}


/// Compact glass tool picker for Wet Clay.
struct ClayToolPicker: View {
    @ObservedObject var settings: Settings
    var onChange: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var ns
    private var current: ClayTool { ClayTool(rawValue: settings.string(.clay, "tool", default: "auto")) ?? .auto }
    var body: some View {
        HStack(spacing: 1) {
            ForEach(ClayTool.allCases) { t in
                let on = t == current
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { settings.set(.clay, "tool", t.rawValue) }
                    Haptics.shared.playUI(.alignment); onChange()
                } label: {
                    Image(systemName: t.symbol).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(on ? 1 : 0.62))
                        .frame(width: 34, height: 28)
                        .background { if on { Capsule().fill(.white.opacity(0.24)).matchedGeometryEffect(id: "sel", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Rectangle().fill(.white.opacity(0.22)).frame(width: 0.5, height: 16).padding(.horizontal, 3)
            let wheelOn = settings.string(.clay, "wheel", default: "off") == "on"
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { settings.set(.clay, "wheel", wheelOn ? "off" : "on") }
                Haptics.shared.playUI(.levelChange); onChange()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(wheelOn ? 1 : 0.62))
                    .frame(width: 34, height: 28)
                    .background { if wheelOn { Capsule().fill(.white.opacity(0.24)) } }
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Potter's wheel")
            .accessibilityAddTraits(wheelOn ? .isSelected : [])
        }
        .padding(3)
        .background(Glass().clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.22), lineWidth: contrast == .increased ? 1 : 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clay tools")
    }
}
