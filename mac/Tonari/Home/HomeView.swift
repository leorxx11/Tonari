import SwiftUI
import TonariCore

/// Pick up where listening or watching left off, or go back to what's recent
/// or never played. Every row's tiles fill the width exactly, so that the rows
/// line up at both ends; the rest of a row scrolls in sideways.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var content: Content?
    @State private var pickingTags = false
    @State private var width: CGFloat = 0

    nonisolated private static let rowLimit = 20

    nonisolated private struct Content: Sendable {
        let resume: [ResumeItem]
        let recent: [Work]
        let unplayed: [Work]
        let media: LibraryMedia
        let hasWorks: Bool

        var isEmpty: Bool { !hasWorks && resume.isEmpty }
    }

    var body: some View {
        ScrollView {
            if let content, !content.isEmpty, width > 0 {
                VStack(alignment: .leading, spacing: 28) {
                    if !content.resume.isEmpty { HomeContinue(items: content.resume, width: width) }
                    shelf("最近播放", content.recent, route: .playHistory, media: content.media)
                    shelf(HomeShelf.unplayed.title, content.unplayed, route: .shelf(.unplayed), media: content.media)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width - 48 } action: { width = $0 }
        .overlay {
            if let content, content.isEmpty { ImportPrompt() }
        }
        .navigationTitle("首页")
        .toolbar {
            if content?.hasWorks == true {
                Button("随机一部", systemImage: "shuffle") { model.openRandomWork(in: nil, database: database) }
                    .help("随机一部")
                Button("按标签挑", systemImage: "tag") { pickingTags = true }
                    .help("按标签挑")
            }
        }
        .sheet(isPresented: $pickingTags) { TagPickerSheet() }
        .task {
            await database.observe({ db in
                Content(
                    resume: try ResumeItem.fetch(limit: HomeContinue.limit, db),
                    recent: try CollectionQueries.recentlyPlayedWorks(audioOnly: true, limit: Self.rowLimit, db),
                    unplayed: try HomeQueries.unplayed(limit: Self.rowLimit, db),
                    media: try LibraryMedia.fetch(db),
                    hasWorks: try Work.filter(Column("is_removed") == false).fetchCount(db) > 0
                )
            }) { content = $0 }
        }
    }

    /// As many tiles of at least `minimum` as fit, sharing the width evenly.
    private func tileWidth(atLeast minimum: CGFloat) -> CGFloat {
        let spacing = HomeRowMetrics.spacing
        let count = max(2, ((width + spacing) / (minimum + spacing)).rounded(.down))
        return (width - spacing * (count - 1)) / count
    }

    @ViewBuilder private func shelf(_ title: String, _ works: [Work], route: Route, media: LibraryMedia) -> some View {
        if !works.isEmpty {
            HomeRow {
                ShelfHeading(title: title) { model.push(route) }
            } tiles: {
                ForEach(works) { WorkTile(work: $0, media: media[$0]).frame(width: tileWidth(atLeast: 180)) }
            }
        }
    }
}

private enum HomeRowMetrics {
    static let spacing: CGFloat = 16
}

/// Stops only at whole tiles, so none is ever cut off at the edge.
private struct HomeRow<Heading: View, Tiles: View>: View {
    @ViewBuilder let heading: () -> Heading
    @ViewBuilder let tiles: () -> Tiles

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading()
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: HomeRowMetrics.spacing, content: tiles).scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}
