import SwiftUI
import AppKit

/// A real blurred-glass background that stays "active" even when the window isn't key
/// (the panel never takes focus, so SwiftUI's own materials would render flat).
struct Glass: View {
    var material: NSVisualEffectView.Material = .hudWindow
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        if reduceTransparency { Rectangle().fill(Color(white: 0.14).opacity(0.94)) }
        else { GlassRepresentable(material: material) }
    }
}

struct GlassRepresentable: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .withinWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .active
        v.appearance = NSAppearance(named: .vibrantDark)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
