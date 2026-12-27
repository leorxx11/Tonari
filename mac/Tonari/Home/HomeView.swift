import SwiftUI
import TonariCore

/// Pick up where listening left off, let chance or a tag choose, or go back
/// to what's recent or never played.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var content: Content?
    @State private var pickingTags = false

    nonisolated private static let rowLimit = 20

    nonisolated private struct Content: Sendable {
        let resume: HomeQueries.ContinueListening?
        let recent: [Work]
        let unplayed: [Work]
        let watching: ContinueWatching
        let media: LibraryMedia
        let hasWorks: Bool
    }

    var body: some View {
        ScrollView {
            if let content, content.hasWorks || !content.watching.progress.isEmpty {
                VStack(alignment: .leading, spacing: 26) {
                    if let resume = content.resume {
                        ResumeCard(resume: resume) { pickButtons }.padding(.horizontal, 24)
                    } else {
                        HStack(spacing: 10) { pickButtons }.padding(.horizontal, 24)
                    }
                    if !content.watching.progress.isEmpty { ContinueWatchingRow(watching: content.watching) }
                    shelf("最近播放", content.recent, route: .playHistory, media: content.media)
                    shelf(HomeShelf.unplayed.title, content.unplayed, route: .shelf(.unplayed), media: content.media)
                }
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let content, !content.hasWorks, content.watching.progress.isEmpty { ImportPrompt() }
        }
        .navigationTitle("首页")
        .sheet(isPresented: $pickingTags) { TagPickerSheet() }
        .task {
            await database.observe({ db in
                Content(
                    resume: try HomeQueries.continueListening(db),
                    recent: try CollectionQueries.recentlyPlayedWorks(audioOnly: true, limit: Self.rowLimit, db),
                    unplayed: try HomeQueries.unplayed(limit: Self.rowLimit, db),
                    watching: try ContinueWatching.fetch(db),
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
private struct ResumeCard<Buttons: View>: View {
    let resume: HomeQueries.ContinueListening
    @ViewBuilder let buttons: () -> Buttons

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database

    var body: some View {
        let playing = player.work?.productId == resume.work.productId && player.isPlaying
        HStack(spacing: 22) {
            Button { model.push(.work(resume.work.productId)) } label: {
                LocalImage(path: resume.work.mainImageLocalPath, seed: resume.work.productId)
                    .frame(width: 300, height: 225)
                    .clipShape(.rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                Text("继续收听").font(.subheadline).foregroundStyle(.secondary)
                Text(resume.work.displayTitle)
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(3)
                    .padding(.top, 4)
                Text(detail).foregroundStyle(.secondary).padding(.top, 6)
                FlowLayout(spacing: 10, lineSpacing: 10) {
                    Button(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill") {
                        if playing { player.pause() } else { player.playWork(resume.work.productId, database: database) }
                    }
                    .buttonStyle(PillButtonStyle(kind: .seal))
                    buttons()
                }
                .padding(.top, 16)
            }
            Spacer(minLength: 0)
        }
    }

    private var detail: String {
        [
            resume.trackNumber.map { "第 \($0) 首" },
            resume.remainingMs.map { "剩 \(max(1, $0 / 60_000)) 分钟" },
        ].compactMap(\.self).joined(separator: " · ")
    }
}
