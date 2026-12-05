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
                        .background {
                            LinearGradient(
                                stops: [
                                    .init(color: Color(.separator), location: 0),
                                    .init(color: Color(.separator), location: 0.92),
                                    .init(color: .clear, location: 1),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(width: 1.5)
                        }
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

    /// Sticky column headers flanking the trunk's root heart.
    private var treeHeader: some View {
        let dlsite = entries.count { Catalog.of($0.id) == .dlsite }
        let fanza = entries.count - dlsite
        return HStack(spacing: 0) {
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                Image(systemName: "headphones")
                Text("DLsite")
                Text("\(dlsite)").monospacedDigit().foregroundStyle(.tertiary)
            }
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity)
            Image(systemName: "heart.fill")
                .font(.footnote)
                .foregroundStyle(.pink)
                .frame(width: WishlistTreeLayout.trunkWidth)
            HStack(spacing: 5) {
                Image(systemName: "film.stack")
                Text("FANZA")
                Text("\(fanza)").monospacedDigit().foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .frame(maxWidth: .infinity)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// One leaf on the wishlist tree: native-aspect cover, id tag, title, meta
/// and a branch connecting its trunk-facing corner to the central line.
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
                Text(([entry.work.circle].compactMap(\.self) + [entry.work.addedAt.formatted(.relative(presentation: .named))]).joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: side == .left ? .trailing : .leading)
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
        .overlay(alignment: side == .left ? .topTrailing : .topLeading) {
            BranchArm(side: side, owned: entry.imported, length: WishlistTreeLayout.trunkWidth / 2)
                .offset(y: 18)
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
        .overlay(alignment: .bottomLeading) {
            Text(entry.id)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(.black.opacity(0.5), in: .rect(cornerRadius: 4))
                .padding(6)
        }
        .overlay(alignment: .topTrailing) {
            if entry.imported {
                Label("已入库", systemImage: "checkmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.green.opacity(0.92), in: .capsule)
                    .padding(6)
            }
        }
    }
}

/// Zero-size anchor at the card's trunk-facing edge: draws a horizontal twig
/// to the center line and a dot directly on the trunk.
private struct BranchArm: View {
    let side: WishlistTreeSide
    let owned: Bool
    let length: CGFloat

    var body: some View {
        let sign: CGFloat = side == .left ? 1 : -1
        ZStack {
            Rectangle()
                .fill(Color(.separator))
                .frame(width: length, height: 1.5)
                .offset(x: sign * length / 2)
            Circle()
                .fill(owned ? Color.green : Color(.systemBackground))
                .overlay {
                    Circle().strokeBorder(owned ? Color.green : Color.pink, lineWidth: 2)
                }
                .frame(width: 9, height: 9)
                .offset(x: sign * length)
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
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
