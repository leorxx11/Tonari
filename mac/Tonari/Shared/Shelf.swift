import SwiftUI

/// A section's title with an arrow, opening the whole of it.
struct ShelfHeading: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                Text(title).font(.title3.bold())
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Tiles in a row that scrolls sideways, under a heading that opens them all.
struct Shelf<Tiles: View>: View {
    let title: String
    let open: () -> Void
    @ViewBuilder let tiles: () -> Tiles

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeading(title: title, open: open).padding(.horizontal, 24)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16, content: tiles)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 24, for: .scrollContent)
        }
    }
}
