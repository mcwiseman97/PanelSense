import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Labels and rows

struct GroupLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A labelled row: title on the left, control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var caption: String? = nil
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let caption { Text(caption).font(.system(size: 11)).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 8)
            control
        }
        .frame(minHeight: 28)
    }
}

// MARK: - Slim slider with detent haptics

struct SlimSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var detents: [Double] = []
    var left: String? = nil
    var right: String? = nil
    var label = "Slider"
    @State private var dragging = false
    @State private var lastDetent: Double? = nil
    private let knob: CGFloat = 18

    private func frac(_ v: Double) -> Double { (v - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                let w = g.size.width, mid = g.size.height / 2
                let x = knob / 2 + (w - knob) * frac(value)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10)).frame(height: 4).offset(y: 0)
                    Capsule().fill(Color.accentColor.opacity(0.92)).frame(width: max(x, 4), height: 4)
                    ForEach(detents, id: \.self) { d in
                        Circle().fill(frac(value) >= frac(d) ? Color.white.opacity(0.7) : Color.primary.opacity(0.28))
                            .frame(width: 3, height: 3)
                            .position(x: knob / 2 + (w - knob) * frac(d), y: mid)
                    }
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.22), radius: dragging ? 5 : 3, y: 1)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                        .frame(width: knob, height: knob)
                        .scaleEffect(dragging ? 1.08 : 1)
                        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
                        .position(x: x, y: mid)
                }
                .frame(height: g.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        dragging = true
                        let f = min(1, max(0, (v.location.x - knob / 2) / (w - knob)))
                        var nv = range.lowerBound + f * (range.upperBound - range.lowerBound)
                        let span = range.upperBound - range.lowerBound
                        var snapped: Double? = nil
                        for d in detents where abs(nv - d) < span * 0.028 { nv = d; snapped = d }
                        if snapped != lastDetent, let s = snapped { _ = s; Haptics.shared.playUI(.alignment) }
                        lastDetent = snapped
                        value = nv
                    }
                    .onEnded { _ in dragging = false; lastDetent = nil })
            }
            .frame(height: 22)
            if left != nil || right != nil {
                HStack {
                    Text(left ?? ""); Spacer(); Text(right ?? "")
                }
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(frac(value) * 100)) percent")
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) * 0.05
            switch dir { case .increment: value = min(range.upperBound, value + step); case .decrement: value = max(range.lowerBound, value - step); @unknown default: break }
        }
    }
}

// MARK: - Toggle

struct PillToggle: View {
    @Binding var isOn: Bool
    var label: String
    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { isOn.toggle() }
            Haptics.shared.playUI(.alignment)
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Color.accentColor : Color.primary.opacity(0.14)).frame(width: 40, height: 24)
                Circle().fill(Color.white).shadow(color: .black.opacity(0.2), radius: 2, y: 1).frame(width: 20, height: 20).padding(2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Choice controls

/// A wrapping row of capsules for options with long names.
struct ChoiceChips: View {
    let choices: [Choice]
    @Binding var selection: String
    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(choices) { c in
                let on = c.value == selection
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { selection = c.value } } label: {
                    Text(c.label)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.85))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > maxW && x > 0 { x = 0; y += rowH + lineSpacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); w = max(w, x - spacing)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowH + lineSpacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Swatches

struct SwatchChoice: View {
    let choices: [Choice]
    @Binding var selection: String
    var body: some View {
        HStack(alignment: .top, spacing: choices.count > 5 ? 6 : 14) {
            ForEach(choices) { c in
                let on = c.value == selection
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { selection = c.value }; Haptics.shared.playUI(.alignment) } label: {
                    VStack(spacing: 6) {
                        SwatchArt(key: c.swatch ?? "")
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.accentColor, lineWidth: on ? 2 : 0))
                            .scaleEffect(on ? 1.0 : 0.96)
                        Text(c.label)
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                            .lineLimit(2).multilineTextAlignment(.center)
                            .frame(width: choices.count > 5 ? 62 : 72)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Draws a swatch: real renders for leaves, beds and grounds; hand-drawn gradients for the rest.
struct SwatchArt: View {
    let key: String
    @ObservedObject private var render = RenderService.shared
    @Environment(\.colorScheme) private var scheme

    private var kind: String { String(key.split(separator: ".").first ?? "") }
    private var name: String { String(key.split(separator: ".").last ?? "") }

    var body: some View {
        ZStack {
            switch kind {
            case "leaf":
                ZStack {
                    Color(white: scheme == .dark ? 0.10 : 0.90)
                    if let img = render.swatch(key) ?? render.swatches[key] { Image(nsImage: img).resizable().scaledToFit().scaleEffect(1.22).shadow(color: .black.opacity(0.35), radius: 2, x: 1, y: 2) }
                }
            case "bed", "ground":
                if let img = render.swatch(key) ?? render.swatches[key] { Image(nsImage: img).resizable().scaledToFill() } else { Color.gray.opacity(0.2) }
            case "sandc":
                let c: [Color] = name == "white" ? [Color(red: 0.95, green: 0.92, blue: 0.85), Color(red: 0.85, green: 0.81, blue: 0.72)]
                    : name == "grey" ? [Color(red: 0.62, green: 0.61, blue: 0.60), Color(red: 0.42, green: 0.41, blue: 0.40)]
                    : name == "black" ? [Color(red: 0.20, green: 0.20, blue: 0.22), Color(red: 0.07, green: 0.07, blue: 0.08)]
                    : [Color(red: 0.90, green: 0.76, blue: 0.55), Color(red: 0.74, green: 0.57, blue: 0.37)]
                ZStack {
                    LinearGradient(colors: c, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { ctx, size in
                        for i in 0..<5 {
                            var p = Path(); let y = size.height * (0.2 + 0.15 * CGFloat(i))
                            p.move(to: CGPoint(x: 4, y: y)); p.addCurve(to: CGPoint(x: size.width - 4, y: y), control1: CGPoint(x: size.width * 0.35, y: y - 4), control2: CGPoint(x: size.width * 0.65, y: y + 4))
                            ctx.stroke(p, with: .color(.black.opacity(0.18)), lineWidth: 1.1)
                            ctx.stroke(p.offsetBy(dx: 0, dy: 1.3), with: .color(.white.opacity(0.35)), lineWidth: 0.8)
                        }
                    }
                }
            case "grad":
                // grad.<hex>-<hex>-<hex>[.<sf symbol>]: a gradient tile with an optional glyph
                let parts = key.split(separator: ".").map(String.init)
                let cols = (parts.count > 1 ? parts[1] : "888888").split(separator: "-").map { Color(hex: String($0)) }
                ZStack {
                    LinearGradient(colors: cols.count > 1 ? cols : [cols[0], cols[0].opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if parts.count > 2 { Image(systemName: parts[2]).font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.9)).shadow(color: .black.opacity(0.3), radius: 2) }
                }
            case "tool":
                ZStack {
                    LinearGradient(colors: [Color(red: 0.90, green: 0.76, blue: 0.55), Color(red: 0.74, green: 0.57, blue: 0.37)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    SandToolIcon(tool: name).foregroundStyle(Color(red: 0.25, green: 0.17, blue: 0.08)).frame(width: 28, height: 28)
                }
            case "glow":
                let col: Color = name == "violet" ? Color(red: 0.62, green: 0.36, blue: 1) : name == "green" ? Color(red: 0.25, green: 1, blue: 0.55) : Color(red: 0.2, green: 0.82, blue: 1)
                ZStack {
                    LinearGradient(colors: [Color(white: 0.03), col.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                    ForEach(0..<4, id: \.self) { i in
                        let pts: [(CGFloat, CGFloat, CGFloat)] = [(0.3, 0.35, 7), (0.68, 0.3, 4), (0.55, 0.68, 8), (0.25, 0.72, 4)]
                        Circle().fill(col).frame(width: pts[i].2, height: pts[i].2)
                            .shadow(color: col, radius: 5).shadow(color: col.opacity(0.7), radius: 9)
                            .position(x: 44 * pts[i].0, y: 44 * pts[i].1)
                    }
                }
            case "light":
                let sky: [Color] = name == "midday" ? [Color(red: 0.25, green: 0.52, blue: 0.9), Color(red: 0.7, green: 0.86, blue: 0.98)]
                    : name == "dusk" ? [Color(red: 0.25, green: 0.22, blue: 0.5), Color(red: 0.98, green: 0.56, blue: 0.42)]
                    : [Color(red: 0.42, green: 0.6, blue: 0.86), Color(red: 0.98, green: 0.82, blue: 0.66)]
                ZStack {
                    LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom)
                    Circle().fill(Color.white.opacity(0.9)).frame(width: 10, height: 10).blur(radius: 1.5)
                        .shadow(color: .white.opacity(0.8), radius: 6)
                        .position(x: name == "midday" ? 24 : 12, y: name == "midday" ? 11 : (name == "dusk" ? 30 : 22))
                }
            case "pal":
                let g: [Color] = name == "ember" ? [.red, .orange, .yellow] : name == "moon" ? [Color(white: 0.95), Color(red: 0.7, green: 0.78, blue: 1), Color(red: 0.55, green: 0.6, blue: 0.9)] : [.purple, .blue, .green]
                ZStack {
                    LinearGradient(colors: [Color(red: 0.06, green: 0.04, blue: 0.12), Color(red: 0.08, green: 0.06, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule().fill(g[i]).frame(width: 2, height: 30)
                                .shadow(color: g[i], radius: 3).shadow(color: g[i].opacity(0.7), radius: 6)
                        }
                    }
                }
            case "dotc":
                let accent = Color.accentColor
                ZStack {
                    Color(white: 0.06)
                    Canvas { ctx, size in
                        for j in 0..<4 { for i in 0..<4 {
                            let cx = 7 + CGFloat(i) * 10, cy = 7 + CGFloat(j) * 10
                            let d = hypot(cx - 22, cy - 22)
                            let m = exp(-d * d / 150)
                            let r = 1.2 + m * 3.2
                            let col: Color = name == "mono" ? Color.white.opacity(0.4 + 0.6 * m) : name == "aurora" ? Color(hue: 0.58 + 0.2 * m, saturation: 0.6, brightness: 1).opacity(0.5 + 0.5 * m) : accent.opacity(0.5 + 0.5 * m)
                            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: .color(col))
                        } }
                    }
                }
            default: Color.gray.opacity(0.2)
            }
        }
    }
}

// MARK: - Hotkey recorder

@MainActor
final class HotkeyCapture: ObservableObject {
    @Published var recording = false
    private var monitor: Any?

    static func label(for e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case 49: return "Space"; case 36: return "Return"; case 48: return "Tab"; case 51: return "Delete"
        case 123: return "←"; case 124: return "→"; case 125: return "↓"; case 126: return "↑"
        case 122: return "F1"; case 120: return "F2"; case 99: return "F3"; case 118: return "F4"; case 96: return "F5"; case 97: return "F6"
        case 98: return "F7"; case 100: return "F8"; case 101: return "F9"; case 109: return "F10"; case 103: return "F11"; case 111: return "F12"
        default: return (e.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
    static func glyphs(_ mods: Int) -> String {
        (mods & 4096 != 0 ? "⌃" : "") + (mods & 2048 != 0 ? "⌥" : "") + (mods & 512 != 0 ? "⇧" : "") + (mods & 256 != 0 ? "⌘" : "")
    }

    func start(_ settings: Settings) {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 53 { self.stop(); return nil }                       // Esc cancels
            var mods = 0
            let f = e.modifierFlags
            if f.contains(.control) { mods |= 4096 }; if f.contains(.option) { mods |= 2048 }
            if f.contains(.shift) { mods |= 512 }; if f.contains(.command) { mods |= 256 }
            guard mods != 0 else { NSSound.beep(); return nil }                  // need at least one modifier
            settings.hotkeyCode = Int(e.keyCode); settings.hotkeyModifiers = mods; settings.hotkeyLabel = Self.label(for: e)
            self.stop()
            return nil
        }
    }
    func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

struct HotkeyRecorder: View {
    @ObservedObject var settings: Settings
    @StateObject private var capture = HotkeyCapture()
    var body: some View {
        Button {
            if capture.recording { capture.stop() } else { capture.start(settings) }
        } label: {
            Text(capture.recording ? "Press shortcut…" : HotkeyCapture.glyphs(settings.hotkeyModifiers) + settings.hotkeyLabel)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(capture.recording ? Color.accentColor : Color.primary)
                .padding(.horizontal, 14).frame(height: 28)
                .background(Capsule().fill(Color.primary.opacity(capture.recording ? 0.04 : 0.07)))
                .overlay(Capsule().strokeBorder(capture.recording ? Color.accentColor : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open panel shortcut")
        .accessibilityValue(HotkeyCapture.glyphs(settings.hotkeyModifiers) + settings.hotkeyLabel)
        .onDisappear { capture.stop() }
    }
}


/// Small drawn icons for the sand tools (shared by Settings and the in-panel picker).
struct SandToolIcon: View {
    let tool: String
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ lw: CGFloat) {
                var p = Path(); p.move(to: CGPoint(x: x0 * w, y: y0 * h)); p.addLine(to: CGPoint(x: x1 * w, y: y1 * h))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
            switch tool {
            case "rake":
                line(0.14, 0.22, 0.86, 0.22, 2.2)
                for i in 0..<5 { let x = 0.16 + 0.17 * CGFloat(i); line(x, 0.22, x, 0.86, 1.6) }
            case "comb":
                line(0.12, 0.2, 0.88, 0.2, 1.8)
                for i in 0..<9 { let x = 0.14 + 0.09 * CGFloat(i); line(x, 0.2, x, 0.82, 0.8) }
            case "finger":
                var p = Path(); p.move(to: CGPoint(x: 0.18 * w, y: 0.82 * h))
                p.addCurve(to: CGPoint(x: 0.8 * w, y: 0.2 * h), control1: CGPoint(x: 0.3 * w, y: 0.3 * h), control2: CGPoint(x: 0.6 * w, y: 0.9 * h))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
            case "smoother":
                let r = CGRect(x: 0.12 * w, y: 0.40 * h, width: 0.76 * w, height: 0.2 * h)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .foreground)
                line(0.2, 0.2, 0.2, 0.3, 1.4); line(0.5, 0.15, 0.5, 0.3, 1.4); line(0.8, 0.2, 0.8, 0.3, 1.4)
                line(0.2, 0.7, 0.2, 0.8, 1.4); line(0.5, 0.7, 0.5, 0.85, 1.4); line(0.8, 0.7, 0.8, 0.8, 1.4)
            case "stamp":
                ctx.stroke(Path(ellipseIn: CGRect(x: 0.2 * w, y: 0.2 * h, width: 0.6 * w, height: 0.6 * h)), with: .foreground, lineWidth: 2.4)
                ctx.stroke(Path(ellipseIn: CGRect(x: 0.36 * w, y: 0.36 * h, width: 0.28 * w, height: 0.28 * h)), with: .foreground, lineWidth: 1.4)
            default:
                ctx.fill(Path(ellipseIn: CGRect(x: 0.22 * w, y: 0.34 * h, width: 0.56 * w, height: 0.44 * h)), with: .foreground)
                ctx.fill(Path(ellipseIn: CGRect(x: 0.34 * w, y: 0.40 * h, width: 0.16 * w, height: 0.1 * h)), with: .color(.white.opacity(0.4)))
            }
        }
    }
}


extension Color {
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}
