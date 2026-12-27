import SwiftUI

/// A capsule after Apple Music's page buttons.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case plain, solid, seal }

    var kind = Kind.plain
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .frame(minWidth: 14)
            .padding(.horizontal, 15)
            .frame(height: 32)
            .background(background, in: .capsule)
            .contentShape(.capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }

    private var foreground: AnyShapeStyle {
        switch kind {
        case .plain: AnyShapeStyle(.primary)
        case .solid: AnyShapeStyle(.background)
        case .seal: AnyShapeStyle(Color.sealInk)
        }
    }

    private var background: AnyShapeStyle {
        switch kind {
        case .plain: AnyShapeStyle(.quaternary)
        case .solid: AnyShapeStyle(.primary)
        case .seal: AnyShapeStyle(.seal)
        }
    }
}

struct ChipButtonStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .font(.callout)
            .lineLimit(1)
            .foregroundStyle(on ? AnyShapeStyle(Color.sealInk) : AnyShapeStyle(.primary))
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(on ? AnyShapeStyle(.seal) : AnyShapeStyle(.quaternary), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
