import SwiftUI
import TonariCore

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
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}

/// Tiles paging sideways under a heading that opens them all.
struct TileShelf<Tiles: View>: View {
    let title: String
    let open: () -> Void
    @ViewBuilder let tiles: () -> Tiles

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeading(title: title, open: open)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12, content: tiles)
                    .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 16, for: .scrollContent)
        }
    }
}

extension Catalog {
    /// Heads the works a site has, with how many once known.
    func heading(total: Int?) -> String {
        total.map { "\(label) · \(Formatting.count($0)) 部" } ?? label
    }
}
