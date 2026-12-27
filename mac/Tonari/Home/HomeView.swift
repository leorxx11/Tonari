import SwiftUI
import TonariCore

/// Pick up where listening or watching left off, let chance or a tag choose, or go back
/// to what's recent or never played.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var content: Content?
    @State private var pickingTags = false

    nonisolated private static let rowLimit = 20

    nonisolated private struct Content: Sendable {
        let resume: HomeQueries.Resume?
        /// How the resume card's video is shown, when it is a video.
        let resumeLabel: VideoLabel?
        let recent: [Work]
        let unplayed: [Work]
        let watching: ContinueWatching
        let media: LibraryMedia
        let hasWorks: Bool

        var isEmpty: Bool { !hasWorks && resume == nil }
    }

    var body: some View {
        ScrollView {
            if let content, !content.isEmpty {
                VStack(alignment: .leading, spacing: 26) {
                    Group {
                        switch content.resume {
                        case .work(let resume): WorkResumeCard(resume: resume) { pickButtons }
                        case .video(let progress): VideoResumeCard(progress: progress, label: content.resumeLabel!) { pickButtons }
                        case nil: HStack(spacing: 10) { pickButtons }
                        }
                    }
                    .padding(.horizontal, 24)
                    if !content.watching.progress.isEmpty { ContinueWatchingRow(watching: content.watching) }
                    shelf("最近播放", content.recent, route: .playHistory, media: content.media)
                    shelf(HomeShelf.unplayed.title, content.unplayed, route: .shelf(.unplayed), media: content.media)
                }
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let content, content.isEmpty { ImportPrompt() }
        }
        .navigationTitle("首页")
        .sheet(isPresented: $pickingTags) { TagPickerSheet() }
        .task {
            await database.observe({ db in
                let resume = try HomeQueries.resume(db)
                var watching = try ContinueWatching.fetch(db)
                var resumeLabel: VideoLabel?
                if case .video(let progress) = resume {
                    // On the card already, so not again in the row.
                    watching.progress.removeAll { $0.id == progress.id }
                    resumeLabel = try VideoQueries.labels([progress.video], db)[progress.id]
                }
                return Content(
                    resume: resume,
                    resumeLabel: resumeLabel,
                    recent: try CollectionQueries.recentlyPlayedWorks(audioOnly: true, limit: Self.rowLimit, db),
                    unplayed: try HomeQueries.unplayed(limit: Self.rowLimit, db),
                    watching: watching,
                    media: try LibraryMedia.fetch(db),
                    hasWorks: try Work.filter(Column("is_removed") == false).fetchCount(db) > 0
                )
            }) { content = $0 }
        }
    }

    @ViewBuilder private var pickButtons: some View {
        Button("随机一部", systemImage: "shuffle") { model.openRandomWork(in: nil, database: database) }
            .buttonStyle(PillButtonStyle())
        Button("按标签挑", systemImage: "tag") { pickingTags = true }
            .buttonStyle(PillButtonStyle())
    }

    @ViewBuilder private func shelf(_ title: String, _ works: [Work], route: Route, media: LibraryMedia) -> some View {
        if !works.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button { model.push(route) } label: {
                    HStack(spacing: 4) {
                        Text(title).font(.title3.bold())
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(works) { WorkTile(work: $0, media: media[$0]).frame(width: 168) }
                    }
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, 24, for: .scrollContent)
            }
        }
    }
}

/// The last work played: the cover opens it, the button picks it up.
private struct WorkResumeCard<Buttons: View>: View {
    let resume: HomeQueries.ContinueListening
    @ViewBuilder let buttons: () -> Buttons

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database

    var body: some View {
        let playing = player.work?.productId == resume.work.productId && player.isPlaying
        ResumeCard(heading: "继续收听", title: resume.work.displayTitle, detail: detail, playing: playing) {
            model.push(.work(resume.work.productId))
        } toggle: {
            if playing { player.pause() } else { player.playWork(resume.work.productId, database: database) }
        } cover: {
            LocalImage(path: resume.work.mainImageLocalPath, seed: resume.work.productId)
                .frame(width: 300, height: 225)
                .clipShape(.rect(cornerRadius: 12))
        } buttons: {
            buttons()
        }
    }

    private var detail: String {
        [
            resume.trackNumber.map { "第 \($0) 首" },
            resume.remainingMs.map { "剩 \(max(1, $0 / 60_000)) 分钟" },
        ].compactMap(\.self).joined(separator: " · ")
    }
}

/// The latest unfinished video, when it came after any audio: the cover and
/// the button both pick it up where it was left.
private struct VideoResumeCard<Buttons: View>: View {
    let progress: VideoProgress
    let label: VideoLabel
    @ViewBuilder let buttons: () -> Buttons

    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video

    var body: some View {
        let playing = video.video?.id == progress.id && video.isPlaying
        ResumeCard(heading: "继续观看", title: label.title, detail: "剩 \(progress.remainingText) · \(label.detail)", playing: playing) {
            model.playVideo(progress.video, with: video)
        } toggle: {
            if playing { video.pause() } else { model.playVideo(progress.video, with: video) }
        } cover: {
            VideoThumbnail(coverPath: label.cover, seed: progress.id, cornerRadius: 12).frame(width: 300)
        } buttons: {
            buttons()
        }
    }
}

private struct ResumeCard<Cover: View, Buttons: View>: View {
    let heading: String
    let title: String
    let detail: String
    let playing: Bool
    let open: () -> Void
    let toggle: () -> Void
    @ViewBuilder let cover: () -> Cover
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(spacing: 22) {
            Button(action: open, label: cover).buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                Text(heading).font(.subheadline).foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(3)
                    .padding(.top, 4)
                Text(detail).foregroundStyle(.secondary).padding(.top, 6)
                FlowLayout(spacing: 10, lineSpacing: 10) {
                    Button(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill", action: toggle)
                        .buttonStyle(PillButtonStyle(kind: .seal))
                    buttons()
                }
                .padding(.top, 16)
            }
            Spacer(minLength: 0)
        }
    }
}
