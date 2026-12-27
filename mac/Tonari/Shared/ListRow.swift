import SwiftUI

extension View {
    /// The look of every list's rows: a hairline under each, and a light
    /// background under the pointer.
    func listRow() -> some View { modifier(ListRow()) }
}

private struct ListRow: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(hovering ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear))
            .overlay(alignment: .bottom) { Divider() }
            .onHover { hovering = $0 }
    }
}
