import SwiftUI

/// Custom capsule segmented control with a sliding selection.
struct CapsuleSegmented<T: Hashable>: View {
    let options: [(label: String, value: T)]
    @Binding var selection: T
    var height: CGFloat = 28
    var minSegmentWidth: CGFloat = 0
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let on = o.value == selection
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) { selection = o.value }
                } label: {
                    Text(o.label)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(minWidth: minSegmentWidth, minHeight: height - 4)
                        .background {
                            if on {
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "sel", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(o.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.5))
    }
}
