import AppIntents
import AVFoundation
import MetricKit
import SwiftUI
import TonariCore

@main
struct TonariApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel
    @State private var enrichment: EnrichmentQueue
    @State private var player: PlaybackController
    @State private var subtitlePiP: SubtitlePiP
    @State private var video: VideoController
    @State private var nowPlaying: NowPlaying
    @State private var offline: OfflineDownloads
    @AppStorage(Appearance.preferenceKey) private var appearance = Appearance.system
    private let database: AppDatabase
    private let crashReporter: CrashReporter

    init() {
        try! AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        // DLsite covers and samples load straight from the web; the default
        // cache is too small to keep even one list's worth.
        URLCache.shared = URLCache(memoryCapacity: 50_000_000, diskCapacity: 500_000_000)
        let documents = URL.documentsDirectory
        do {
            // Must run before the database opens: it may replace the file.
            if let summary = try BackupRestore.applyPending(in: documents, defaults: .standard, applySecrets: { secrets in
                for (key, value) in secrets {
                    try KeychainStore.shared.set(value, for: key)
                }
            }) {
                DiagnosticLog.shared.write("backup", "restore_applied", [
                    "prefs": summary.prefs, "secrets": summary.secrets, "dirs": summary.dirs,
                ])
            }
            database = try AppDatabase.open(in: documents)
            crashReporter = CrashReporter(database: database)
            MXMetricManager.shared.add(crashReporter)
            let model = AppModel(database: database)
            let enrichment = EnrichmentQueue(database: database)
            _model = State(initialValue: model)
            _enrichment = State(initialValue: enrichment)
            // Launch work lives as long as the app: in the root view's task
            // it was cancelled whenever a full-screen presentation covered
            // the view, mid-way through a database read.
            Task { [database] in
                try! database.remindBackupIfDue(defaults: .standard)
                try! database.remindStatsRefreshIfDue(defaults: .standard)
                try! database.notifyMetadataUpgradeIfNeeded(defaults: .standard)
                async let lists: Void = model.discover.refreshStale()
                async let fanzaLists: Void = model.fanzaDiscover.refreshStale()
                await WorkImages.prune(database)
                await LocalImport(database: database).rescanFlaggedLocalWorks()
                await enrichment.runPending()
                _ = await (lists, fanzaLists)
            }
            let player = PlaybackController(database: database)
            let subtitlePiP = SubtitlePiP(database: database, player: player)
            player.follower = subtitlePiP
            player.workStarted = { [database] in MediaSuggestions.workStarted($0, database: database) }
            AppDelegate.playMedia = PlayMediaHandler(player: player, database: database)
            MediaSuggestions.publishUserContext(database: database)
            AppDependencyManager.shared.add(dependency: player)
            AppDependencyManager.shared.add(dependency: model)
            let appDatabase = database
            AppDependencyManager.shared.add(dependency: appDatabase)
            let video = VideoController(database: database, sleep: player.sleep)
            AppDependencyManager.shared.add(dependency: video)
            SystemEvents.connect(audio: player, video: video)
            _player = State(initialValue: player)
            _subtitlePiP = State(initialValue: subtitlePiP)
            _video = State(initialValue: video)
            _nowPlaying = State(initialValue: NowPlaying(audio: player, video: video))
            let offline = OfflineDownloads(database: database, notices: model.notices, platform: .phone)
            offline.notifications.open = { target in
                switch target {
                case .work(let productId): model.openWork(productId)
                case .messages: model.openMessages()
                }
            }
            _offline = State(initialValue: offline)
        } catch {
            fatalError("Failed to open the library: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(enrichment)
                .environment(player)
                .environment(subtitlePiP)
                .environment(video)
                .environment(nowPlaying)
                .environment(offline)
                .environment(\.appDatabase, database)
                .preferredColorScheme(appearance.colorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            DiagnosticLog.shared.write("app", "lifecycle", ["phase": "\(phase)"])
            PrivacyShield.update(phase)
            if phase == .background { player.savePosition() }
            if phase == .active { offline.becameActive() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(NowPlaying.self) private var nowPlaying
    @Environment(SubtitlePiP.self) private var subtitlePiP
    @Namespace private var playerTransition

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        TabView(selection: Binding(get: { model.tab }, set: { tab in
            if tab == .search && model.tab == .search && model.searchPath.isEmpty { model.searchTaps += 1 }
            model.tab = tab
        })) {
            Tab("Tonari", image: "TabSeal", value: AppTab.home) {
                HomeView()
            }
            Tab("发现", systemImage: "safari", value: AppTab.discover) {
                DiscoverView()
            }
            Tab("资料库", systemImage: "books.vertical", value: AppTab.library) {
                LibraryView()
            }
            Tab("浏览", systemImage: "folder", value: AppTab.browse) {
                BrowseView()
            }
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .background { SubtitlePiPHost(pip: subtitlePiP).frame(width: 1, height: 1) }
        .onAppear { NoticeWindow.install(model.notices, player: player, video: video) }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: nowPlaying.front == .video ? video.hasCurrent : player.hasCurrent) {
            MiniPlayer().matchedTransitionSource(id: "player", in: playerTransition)
        }
        .fullScreenCover(isPresented: $model.showingPlayer) {
            PlayerView().navigationTransition(.zoom(sourceID: "player", in: playerTransition))
        }
        .fullScreenCover(isPresented: $model.showingVideo) {
            VideoPlayerView().navigationTransition(.zoom(sourceID: "player", in: playerTransition))
        }
        .onChange(of: video.offersTranscode) { _, offers in
            // The open player points at the transcode itself.
            if offers, !model.showingVideo { model.notices.show("视频无法播放，可在播放器里改播转码版", .failure) }
        }
        .onChange(of: video.transcoding) { _, transcoding in
            // The open player shows the queue itself.
            if transcoding != nil, !model.showingVideo { model.notices.show("115 正在转码这个视频", .failure) }
        }
        .modifier(WorkPrompts(isActive: !model.showingSettings))
        .sheet(isPresented: $model.showingSettings) {
            SettingsView()
                .modifier(WorkPrompts(isActive: true))
        }
    }
}

/// Adding a work to a group and removing it, asked from work pages and
/// lists. The settings sheet shows those too (its offline downloads open
/// work pages), and a sheet or alert only comes up from what's on top, so
/// while it's showing it asks instead of the root.
private struct WorkPrompts: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { isActive ? model.collectionPicker : nil }, set: { model.collectionPicker = $0 })) {
                CollectionPickerSheet(member: $0)
            }
            .alert(
                "从媒体库移除",
                isPresented: Binding(get: { isActive && model.removingWork != nil }, set: { if !$0 { model.removingWork = nil } })
            ) {
                Button("取消", role: .cancel) {}
                Button("移除", role: .destructive) {
                    try! database.removeWork(model.removingWork!.productId)
                }
            } message: {
                Text("将清除该作品在 App 内的快照（音轨、文件、字幕），云盘/本地的原文件不受影响。重新导入可找回。")
            }
            .alert(
                "未找到作品文件",
                isPresented: Binding(get: { isActive && model.missingRescanWork != nil }, set: { if !$0 { model.missingRescanWork = nil } })
            ) {
                Button("保留", role: .cancel) {}
                Button("从媒体库移除", role: .destructive) {
                    let work = model.missingRescanWork!
                    try! database.removeWork(work.productId)
                    model.notices.show("已从媒体库移除")
                }
            } message: {
                if let work = model.missingRescanWork {
                    Text("原始位置已找不到「\(work.displayTitle)」的文件夹或文件，是否从媒体库移除？")
                }
            }
    }
}
