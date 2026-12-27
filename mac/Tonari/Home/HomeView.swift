import SwiftUI
import TonariCore

/// Pick up where listening or watching left off, or go back to what's recent
/// or never played. Below the banner, every row's tiles fill the width exactly, so that the rows
/// line up at both ends; the rest of a row scrolls in sideways.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @State private var content: Content?
    @State private var pickingTags = false
    @State private var width: CGFloat = 0

    nonisolated private static let rowLimit = 20

    nonisolated private struct Content: Sendable {
        let resume: Resume?
        let watching: ContinueWatching
        let recent: [Work]
        let unplayed: [Work]
        let media: LibraryMedia
        let hasWorks: Bool

        var isEmpty: Bool { !hasWorks && resume == nil }
    }

    var body: some View {
        ScrollView {
            if let content, !content.isEmpty, width > 0 {
                VStack(alignment: .leading, spacing: 28) {
                    if let resume = content.resume { ResumeBanner(resume: resume) }
                    if !content.watching.progress.isEmpty { watchingRow(content.watching) }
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
                let resume = try Resume.fetch(db)
                var watching = try ContinueWatching.fetch(db)
                // On the banner already, so not again in the row.
                if case .video(let progress) = resume?.source { watching.progress.removeAll { $0.id == progress.id } }
                return Content(
                    resume: resume,
                    watching: watching,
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

    private func watchingRow(_ watching: ContinueWatching) -> some View {
        HomeRow {
            Text("继续观看").font(.title3.bold())
        } tiles: {
            ForEach(watching.progress) { item in
                let label = watching.labels[item.id]!
                Button { model.playVideo(item.video, with: video) } label: {
                    VideoTile(
                        cover: label.cover, seed: item.id, title: label.title, detail: "剩 \(item.remainingText) · \(label.detail)",
                        progress: Double(item.positionMs) / Double(item.durationMs)
                    )
                }
                .buttonStyle(.plain)
                .frame(width: tileWidth(atLeast: 230))
            }
        }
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

/// What the banner offers to pick up.
nonisolated private struct Resume: Sendable {
    enum Source: Sendable {
        case work(Work)
        case video(VideoProgress)
    }

    let source: Source
    let title: String
    let detail: String
    let progress: Double?
    let cover: String?

    static func fetch(_ db: Database) throws -> Resume? {
        switch try HomeQueries.resume(db) {
        case .work(let resume):
            let track = try resume.work.lastPlayedTrackId.flatMap { try Track.fetchOne(db, key: $0) }
            return Resume(
                source: .work(resume.work), title: resume.work.displayTitle,
                detail: [
                    resume.trackNumber.map { "第 \($0) 首" },
                    resume.remainingMs.map { "剩 \(max(1, $0 / 60_000)) 分钟" },
                ].compactMap(\.self).joined(separator: " · "),
                progress: track.flatMap { $0.durationMs > 0 ? min(1, Double($0.lastPositionMs) / Double($0.durationMs)) : nil },
                cover: resume.work.mainImageLocalPath
            )
        case .video(let progress):
            let label = try VideoQueries.labels([progress.video], db)[progress.id]!
            return Resume(
                source: .video(progress), title: label.title, detail: "剩 \(progress.remainingText) · \(label.detail)",
                progress: Double(progress.positionMs) / Double(progress.durationMs), cover: label.cover
            )
        case nil: return nil
        }
    }
}

private struct ResumeBanner: View {
    let resume: Resume

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @AppStorage(VideoThumbnail.defaultCoverKey) private var defaultVideoCover: String?

    var body: some View {
        switch resume.source {
        case .work(let work):
            let playing = player.work?.productId == work.productId && player.isPlaying
            banner("继续收听", cover: resume.cover, seed: work.productId, ratio: 4 / 3, playing: playing) {
                model.push(.work(work.productId))
            } toggle: {
                if playing { player.pause() } else { player.playWork(work.productId, database: database) }
            }
        case .video(let progress):
            let playing = video.video?.id == progress.id && video.isPlaying
            let cover = resume.cover ?? defaultVideoCover
            let size = cover.flatMap { ThumbnailCache.shared.pixelSize(path: $0) }
            banner("继续观看", cover: cover, seed: progress.id, ratio: size.map { $0.width / $0.height } ?? 16 / 9, playing: playing) {
                model.playVideo(progress.video, with: video)
            } toggle: {
                if playing { video.pause() } else { model.playVideo(progress.video, with: video) }
            }
        }
    }

    private func banner(
        _ heading: String, cover: String?, seed: String, ratio: CGFloat, playing: Bool, open: @escaping () -> Void, toggle: @escaping () -> Void
    ) -> some View {
        HomeBanner(
            heading: heading, title: resume.title, detail: resume.detail, progress: resume.progress,
            cover: cover, seed: seed, ratio: ratio, playing: playing, open: open, toggle: toggle
        )
    }
}
