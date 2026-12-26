import SwiftUI
import TonariCore

/// Local 心愿单: DLsite and FANZA works noted to add to the library later,
/// grown along one chronological trunk with DLsite (4:3) on the left and
/// FANZA (upright poster) on the right (docs/design/wishlist.html, scheme A).
struct WishlistView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var entries: [WantedWorks.Entry] = []

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "心愿单是空的",
                    systemImage: "heart",
                    description: Text("在发现页的作品详情里点爱心，记下之后要放进资料库的作品")
                )
            } else {
                VStack(spacing: 0) {
                    treeHeader
                    Divider()
                    ScrollView {
                        WishlistTreeLayout {
                            ForEach(entries) { entry in
                                let side: WishlistTreeSide = Catalog.of(entry.id) == .dlsite ? .left : .right
                                WishlistNode(entry: entry, side: side)
                                    .wishlistTreeSide(side)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 14)
                        .padding(.bottom, 28)
                        .background { Color(.separator).frame(width: 0.5) }
                    }
                }
            }
        }
        .navigationTitle("心愿单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if entries.contains(where: \.imported) {
                Button("清除已入库") { try! database.clearImportedWanted() }
            }
        }
        .task { await database.observe(WantedWorks.all) { entries = $0 } }
    }

    /// The two columns' names, either side of the trunk.
    private var treeHeader: some View {
        HStack(spacing: WishlistTreeLayout.trunkWidth) {
            Text("DLsite").frame(maxWidth: .infinity)
            Text("FANZA").frame(maxWidth: .infinity)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// One leaf on the wishlist tree: its cover at the catalog's shape and the
/// title; one already in the library fades, with a tick.
private struct WishlistNode: View {
    let entry: WantedWorks.Entry
    let side: WishlistTreeSide

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    private var catalog: Catalog { Catalog.of(entry.id) }
    private var route: Route {
        entry.imported ? .work(entry.id) : catalog == .fanza ? .fanzaOnlineWork(.number(entry.id)) : .onlineWork(entry.id)
    }

    var body: some View {
        NavigationLink(value: route) {
            VStack(alignment: side == .left ? .trailing : .leading, spacing: 0) {
                cover
                Text(entry.work.title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(side == .left ? .trailing : .leading)
                    .lineLimit(2)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: side == .left ? .trailing : .leading)
            .opacity(entry.imported ? 0.45 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(entry.imported ? "打开作品" : "查看详情", systemImage: entry.imported ? "music.note.list" : "safari") {
                model.push(route)
            }
            Button("移出心愿单", systemImage: "heart.slash", role: .destructive) {
                try! database.removeWanted(entry.id)
            }
        }
    }

    private var cover: some View {
        let url = URL(string: entry.work.coverUrl)!
        return Group {
            if catalog == .fanza {
                FanzaPoster(url: url, cornerRadius: 8)
            } else {
                RemoteCover(url: url, cornerRadius: 8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if entry.imported {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.45), in: .circle)
                    .padding(6)
            }
        }
    }
}

private nonisolated enum WishlistTreeSide: Equatable, Sendable {
    case left, right
}

private nonisolated struct WishlistTreeSideKey: LayoutValueKey {
    static let defaultValue: WishlistTreeSide = .left
}

private extension View {
    func wishlistTreeSide(_ side: WishlistTreeSide) -> some View {
        layoutValue(key: WishlistTreeSideKey.self, value: side)
    }
}

/// Interleaved two-column timeline tree: places every entry strictly after the
/// previous one along the central trunk while letting opposite-side leaves
/// overlap vertically so the tree stays compact.
private struct WishlistTreeLayout: Layout {
    static let trunkWidth: CGFloat = 28
    var sameSideGap: CGFloat = 18
    var staggerStep: CGFloat = 44

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let (_, totalHeight) = arrange(width: width, subviews: subviews)
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columnWidth = max(0, (bounds.width - Self.trunkWidth) / 2)
        let (frames, _) = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in frames.enumerated() {
            let x = frame.side == .left ? bounds.minX : bounds.minX + columnWidth + Self.trunkWidth
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.minY + frame.y),
                proposal: ProposedViewSize(width: columnWidth, height: frame.height)
            )
        }
    }

    private struct Placement {
        let side: WishlistTreeSide
        let y: CGFloat
        let height: CGFloat
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> ([Placement], CGFloat) {
        let columnWidth = max(0, (width - Self.trunkWidth) / 2)
        var leftBottom: CGFloat = 0
        var rightBottom: CGFloat = 0
        var lastTop: CGFloat = -.infinity
        var placements: [Placement] = []
        placements.reserveCapacity(subviews.count)
        for subview in subviews {
            let side = subview[WishlistTreeSideKey.self]
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let minSameSide = side == .left
                ? (leftBottom == 0 ? 0 : leftBottom + sameSideGap)
                : (rightBottom == 0 ? 0 : rightBottom + sameSideGap)
            let minChronological = lastTop == -.infinity ? 0 : lastTop + staggerStep
            let y = max(minSameSide, minChronological)
            if side == .left {
                leftBottom = y + height
            } else {
                rightBottom = y + height
            }
            lastTop = y
            placements.append(Placement(side: side, y: y, height: height))
        }
        return (placements, max(leftBottom, rightBottom))
    }
}
