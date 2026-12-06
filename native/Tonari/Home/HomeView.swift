import SwiftUI
import TonariCore

/// The first tab: what to listen to now. Pick up where listening or
/// watching left off (with a sleep timer on the way), let chance or a tag
/// choose, or revisit what's recent, forgotten, never played or new.
/// Settings open from the gear.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @State private var content = Content()
    @State private var unread = 0
    @State private var pickingTags = false

    nonisolated private static let rowLimit = 10

    nonisolated private struct Content: Sendable {
        var resume: HomeQueries.Resume?
        /// How the resume card's video is shown, when it is a video.
        var resumeLabel: VideoLabel?
        var recent: [RecentItem] = []
        var watching = ContinueWatching()
        var forgotten: [Work] = []
        var unplayed: [Work] = []
        var added: [Work] = []
        var voiceActors: [String] = []
        var actresses: [FanzaActress] = []
        var trackCounts: [String: Int] = [:]
        var videoWorks: Set<String> = []
        var hasWorks = false
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.homePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    resumeCard.padding(.horizontal, 16)
                    sleepSection
                    pickButtons
                    if !content.recent.isEmpty {
                        section("最近播放", route: .playHistory) {
                            row(content.recent) { RecentTile(item: $0) }
                        }
                    }
                    if !content.watching.progress.isEmpty {
                        section("继续观看", route: nil) { ContinueWatchingRow(watching: content.watching) }
                    }
                    if !content.forgotten.isEmpty {
                        section(HomeShelf.forgotten.title, route: .shelf(.forgotten)) {
                            row(content.forgotten) { work in
                                WorkTile(work: work, caption: work.lastPlayedAt!.formatted(.relative(presentation: .named)), trackCount: content.trackCounts[work.productId] ?? 0, hasVideo: content.videoWorks.contains(work.productId))
                            }
                        }
                    }
                    if !content.unplayed.isEmpty {
                        section(HomeShelf.unplayed.title, route: .shelf(.unplayed)) {
                            row(content.unplayed) { work in
                                WorkTile(work: work, caption: "\(work.localImportedAt.formatted(.relative(presentation: .named)))添加", trackCount: content.trackCounts[work.productId] ?? 0, hasVideo: content.videoWorks.contains(work.productId))
                            }
                        }
                    }
                    if !content.added.isEmpty {
                        section("最近添加", action: showAllAdded) {
                            row(content.added) { work in
                                WorkTile(work: work, caption: work.creditLine(), trackCount: content.trackCounts[work.productId] ?? 0, hasVideo: content.videoWorks.contains(work.productId))
                            }
                        }
                    }
                    if !content.voiceActors.isEmpty { voiceActorSection }
                    if !content.actresses.isEmpty { actressSection }
                }
                .padding(.vertical, 8)
            }
            .overlay {
                if !content.hasWorks {
                    ContentUnavailableView {
                        Label("还没有作品", systemImage: "music.note")
                    } description: {
                        Text("到「资料库」点 ＋ 导入包含 RJ 编号或番号的文件夹")
                    }
                }
            }
            .navigationTitle("Tonari")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { DownloadsToolbarButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("设置", systemImage: "gearshape") { model.showingSettings = true }
                        .badge(unread)
                }
            }
            .sheet(isPresented: $pickingTags) { TagPickerSheet() }
            .safeAreaInset(edge: .bottom) { TaskBanner() }
            .appDestinations()
        }
        .task {
            await database.observe(AppEvents.unreadCount) { unread = $0 }
        }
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
                    recent: try RecentItem.fetch(limit: Self.rowLimit, db),
                    watching: watching,
                    forgotten: try HomeQueries.forgotten(limit: Self.rowLimit, db),
                    unplayed: try HomeQueries.unplayed(limit: Self.rowLimit, db),
                    added: try HomeQueries.recentlyAdded(limit: Self.rowLimit, db),
                    voiceActors: try HomeQueries.topVoiceActors(limit: 8, db),
                    actresses: try HomeQueries.topActresses(limit: 8, db),
                    trackCounts: try WorkQueries.trackCounts(db),
                    videoWorks: try WorkQueries.videoWorkIds(db),
                    hasWorks: try Work.filter(Column("is_removed") == false).fetchCount(db) > 0
                )
            }) { content = $0 }
        }
    }

    // MARK: - Sections

    @ViewBuilder private var resumeCard: some View {
        switch content.resume {
        case .work(let resume): ResumeCard(resume: resume)
        case .video(let progress): VideoResumeCard(progress: progress, label: content.resumeLabel!)
        case nil: EmptyView()
        }
    }

    private func section(_ title: String, route: Route?, @ViewBuilder content: () -> some View) -> some View {
        section(title, action: route.map { route in { model.push(route) } }, content: content)
    }

    private func section(_ title: String, action: (() -> Void)?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title).font(.title3.bold())
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            } else {
                Text(title).font(.title3.bold()).padding(.horizontal, 16)
            }
            content()
        }
    }

    private func row<Item: Identifiable>(_ items: [Item], @ViewBuilder tile: @escaping (Item) -> some View) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { tile($0) }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }

    private var sleepSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("睡眠定时").font(.title3.bold())
            HStack(spacing: 8) {
                ForEach([15, 30, 60], id: \.self) { minutes in
                    sleepChip(minutes == 60 ? "1 小时" : "\(minutes) 分钟", active: player.sleep.countdown == minutes * 60) {
                        player.sleep.start(seconds: minutes * 60)
                    }
                }
                sleepChip("播完本曲", active: player.sleep.remainingTracks == 1 || player.sleep.waitingTrackEnd) {
                    player.sleep.stopAfter(tracks: 1)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// A second tap on the running preset cancels it. With nothing playing,
    /// a preset also starts playback: the resume card's video, else the
    /// paused audio or the card's work. A video plays on behind the mini
    /// player rather than opening full screen.
    private func sleepChip(_ title: String, active: Bool, start: @escaping () -> Void) -> some View {
        Button {
            if active { return player.sleep.cancel() }
            if !player.isPlaying && !video.isPlaying {
                switch content.resume {
                case .video(let progress): video.play(progress.video)
                case .work(let resume):
                    if player.hasCurrent { player.play() } else { player.playWork(resume.work.productId, database: database) }
                case nil: player.play()
                }
            }
            start()
        } label: {
            Label(title, systemImage: "moon.fill")
                .labelStyle(ChipLabelStyle(showsIcon: active))
                .font(.subheadline)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(active ? Color.sealInk : .primary)
                .background(active ? AnyShapeStyle(.seal) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(!player.hasCurrent && content.resume == nil)
    }

    private var pickButtons: some View {
        HStack(spacing: 12) {
            pickButton("随机一部", systemImage: "shuffle") { model.openRandomWork(in: nil, database: database) }
            pickButton("按标签挑", systemImage: "tag") { pickingTags = true }
        }
        .padding(.horizontal, 16)
        .disabled(!content.hasWorks)
    }

    private func pickButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(Color.seal) }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var voiceActorSection: some View {
        section("常听声优", route: nil) {
            people {
                ForEach(content.voiceActors, id: \.self) { name in
                    person(name, route: .chip(WorkChip(.voiceActor, name))) { Monogram(name: name).frame(width: 64, height: 64) }
                }
            }
        }
    }

    private var actressSection: some View {
        section("常看女优", route: nil) {
            people {
                ForEach(content.actresses) { actress in
                    person(actress.name, route: .fanzaActress(actress)) { FanzaAvatar(actress: actress, size: 64) }
                }
            }
        }
    }

    private func people(@ViewBuilder content: () -> some View) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16, content: content)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }

    private func person(_ name: String, route: Route, @ViewBuilder avatar: () -> some View) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 6) {
                avatar()
                Text(name).font(.caption).lineLimit(1)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
    }

    /// 最近添加's arrow opens the wall of both catalogs sorted by when works
    /// came in.
    private func showAllAdded() {
        model.sort = WorkSort(field: .addedAt, descending: true)
        model.push(.works(nil))
    }
}

/// The last audio work played, as a large cover: the cover opens the work,
/// the button resumes it (or opens the player when it is the one playing).
private struct ResumeCard: View {
    let resume: HomeQueries.ContinueListening
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database

    var body: some View {
        let playing = player.work?.productId == resume.work.productId && player.isPlaying
        NavigationLink(value: Route.work(resume.work.productId)) {
            WorkArtwork(work: resume.work)
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 120)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("继续收听").font(.caption).opacity(0.8)
                        Text(resume.work.displayTitle).font(.headline).lineLimit(2)
                        if let detail { Text(detail).font(.caption).opacity(0.85) }
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 14)
                    .padding(.trailing, 110)
                    .padding(.bottom, 14)
                }
                .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            Button {
                if playing { model.showingPlayer = true } else { player.playWork(resume.work.productId, database: database) }
            } label: {
                Label(playing ? "播放中" : "播放", systemImage: playing ? "waveform" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sealInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.seal, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .workContextMenu(resume.work, trackCount: nil, hasVideo: false)
    }

    private var detail: String? {
        let parts = [
            resume.trackNumber.map { "第 \($0) 首" },
            resume.remainingMs.map { "剩 \(max(1, $0 / 60_000)) 分钟" },
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The latest unfinished video, when it came after any audio: tapping picks
/// it up where it was left, or opens the player when it is the one playing.
private struct VideoResumeCard: View {
    let progress: VideoProgress
    let label: VideoLabel
    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video

    var body: some View {
        let playing = video.video?.id == progress.id && video.isPlaying
        Button {
            if playing { model.showingVideo = true } else { model.playVideo(progress.video, with: video) }
        } label: {
            VideoThumbnail(coverPath: label.cover, seed: progress.id, cornerRadius: 14)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 120)
                        .clipShape(.rect(cornerRadius: 14))
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("继续观看").font(.caption).opacity(0.8)
                        Text(label.title).font(.headline).lineLimit(2)
                        Text("剩 \(ContinueWatchingRow.remaining(progress)) · \(label.detail)")
                            .font(.caption).opacity(0.85).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 14)
                    .padding(.trailing, 110)
                    .padding(.bottom, 14)
                }
                .overlay(alignment: .bottomTrailing) {
                    Label(playing ? "播放中" : "播放", systemImage: playing ? "waveform" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.sealInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.seal, in: .capsule)
                        .padding(14)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A cover with two lines under it, for the home rows.
private struct WorkTile: View {
    let work: Work
    let caption: String
    let trackCount: Int
    let hasVideo: Bool

    var body: some View {
        NavigationLink(value: Route.work(work.productId)) {
            VStack(alignment: .leading, spacing: 2) {
                WorkArtwork(work: work)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 8))
                    .padding(.bottom, 4)
                Text(work.displayTitle).font(.subheadline).lineLimit(1)
                Text(caption).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 150)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .workContextMenu(work, trackCount: trackCount, hasVideo: hasVideo)
    }
}

/// A voice actor has no picture: the first character on a color derived
/// from the name, the same every launch.
private struct Monogram: View {
    let name: String

    private static let palette: [Color] = [.pink, .orange, .teal, .indigo, .purple, .green, .blue, .brown]

    var body: some View {
        let color = Self.palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.palette.count]
        Circle()
            .fill(color.gradient)
            .overlay {
                Text(String(name.prefix(1))).font(.title2.weight(.semibold)).foregroundStyle(.white)
            }
    }
}

/// Shows the icon only while the chip is on, like the running timer's moon.
private struct ChipLabelStyle: LabelStyle {
    let showsIcon: Bool

    func makeBody(configuration: LabelStyleConfiguration) -> some View {
        HStack(spacing: 4) {
            if showsIcon { configuration.icon.font(.caption) }
            configuration.title
        }
    }
}
