import SwiftUI
import TonariCore

/// An audio work or a video left unfinished, as the home page shows it.
nonisolated struct ResumeItem: Sendable, Identifiable {
    enum Source: Sendable {
        case work(Work)
        case video(VideoProgress)
    }

    let id: String
    let source: Source
    let title: String
    let detail: String
    let progress: Double?
    let cover: String?
    /// The library work it is, or belongs to.
    let workId: String?

    static func fetch(limit: Int, _ db: Database) throws -> [ResumeItem] {
        let resumes = try HomeQueries.resumes(limit: limit, db)
        let labels = try VideoQueries.labels(resumes.compactMap { if case .video(let progress) = $0 { progress.video } else { nil } }, db)
        return try resumes.map { resume in
            switch resume {
            case .work(let listening):
                let work = listening.work
                let track = try work.lastPlayedTrackId.flatMap { try Track.fetchOne(db, key: $0) }
                return ResumeItem(
                    id: work.productId, source: .work(work), title: work.displayTitle,
                    detail: [
                        listening.trackNumber.map { "第 \($0) 首" },
                        listening.remainingMs.map { "剩 \(max(1, $0 / 60_000)) 分钟" },
                    ].compactMap(\.self).joined(separator: " · "),
                    progress: track.flatMap { $0.durationMs > 0 ? min(1, Double($0.lastPositionMs) / Double($0.durationMs)) : nil },
                    cover: work.mainImageLocalPath, workId: work.productId
                )
            case .video(let progress):
                let label = labels[progress.id]!
                return ResumeItem(
                    id: progress.id, source: .video(progress), title: label.title, detail: "剩 \(progress.remainingText) · \(label.detail)",
                    progress: Double(progress.positionMs) / Double(progress.durationMs), cover: label.cover, workId: label.workId
                )
            }
        }
    }
}

/// The latest thing left unfinished as a large picture, and beside it the ones
/// before, as many as its height holds.
struct HomeContinue: View {
    let items: [ResumeItem]
    let width: CGFloat

    /// The picture, and the rows beside it at its widest.
    static let limit = 7
    private static let maxCardWidth: CGFloat = 640
    private static let captionHeight: CGFloat = 49
    private static let rowHeight: CGFloat = 54
    private static let minRowSpacing: CGFloat = 14

    var body: some View {
        let cardWidth = min(width / 2, Self.maxCardWidth)
        let height = cardWidth * 9 / 16 + Self.captionHeight
        let rows = max(2, ((height + Self.minRowSpacing) / (Self.rowHeight + Self.minRowSpacing)).rounded(.down))
        VStack(alignment: .leading, spacing: 12) {
            Text("继续").font(.title3.bold())
            HStack(alignment: .top, spacing: 28) {
                ResumeCard(item: items[0]).frame(width: cardWidth, height: height, alignment: .top)
                // Spread so that the last row ends level with the caption.
                VStack(spacing: (height - Self.rowHeight * rows) / (rows - 1)) {
                    ForEach(items.dropFirst().prefix(Int(rows))) { ResumeRow(item: $0).frame(height: Self.rowHeight) }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ResumeCard: View {
    let item: ResumeItem

    var body: some View {
        ResumeButton(item: item) { playing in
            VStack(alignment: .leading, spacing: 0) {
                VideoThumbnail(coverPath: item.cover, seed: item.id, cornerRadius: 10)
                    .overlay(alignment: .bottom) {
                        if let progress = item.progress { ProgressLine(fraction: progress).frame(height: 4).padding(10) }
                    }
                    .overlay {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(Color.sealInk)
                            .frame(width: 48, height: 48)
                            .background(.seal, in: .circle)
                    }
                Text(item.title).font(.system(size: 17, weight: .bold)).padding(.top, 10)
                Text(item.detail).foregroundStyle(.secondary).padding(.top, 2)
            }
        }
    }
}

private struct ResumeRow: View {
    let item: ResumeItem

    @State private var hovering = false

    var body: some View {
        ResumeButton(item: item) { playing in
            HStack(spacing: 13) {
                VideoThumbnail(coverPath: item.cover, seed: item.id, cornerRadius: 6)
                    .overlay(alignment: .bottom) {
                        if let progress = item.progress { ProgressLine(fraction: progress).frame(height: 3).padding(5) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.medium)
                    Text(item.detail).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .foregroundStyle(hovering ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
                    .padding(.trailing, 4)
            }
        }
        .onHover { hovering = $0 }
    }
}

/// Picks the item up where it was left, or pauses it while it plays.
private struct ResumeButton<Content: View>: View {
    let item: ResumeItem
    @ViewBuilder let label: (_ playing: Bool) -> Content

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database

    private var playing: Bool {
        switch item.source {
        case .work(let work): player.work?.productId == work.productId && player.isPlaying
        case .video(let progress): video.video?.id == progress.id && video.isPlaying
        }
    }

    var body: some View {
        Button(action: toggle) {
            label(playing).lineLimit(1).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let workId = item.workId {
                Button("打开作品页", systemImage: "info.circle") { model.push(.work(workId)) }
            }
        }
    }

    private func toggle() {
        switch item.source {
        case .work(let work):
            if playing { player.pause() } else { player.playWork(work.productId, database: database) }
        case .video(let progress):
            if playing { video.pause() } else { model.playVideo(progress.video, with: video) }
        }
    }
}
