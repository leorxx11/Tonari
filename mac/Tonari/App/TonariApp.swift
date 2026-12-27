import AppKit
import SwiftUI
import TonariCore

@main
struct TonariApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var window: MainWindow
    @State private var accounts = CloudAccounts()
    @State private var model: AppModel
    @State private var enrichment: EnrichmentQueue
    @State private var player: PlaybackController
    @State private var video: VideoController
    @State private var nowPlaying: NowPlaying
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(Appearance.preferenceKey) private var appearance = Appearance.system
    private let database: AppDatabase

    init() {
        do {
            try FileManager.default.createDirectory(at: .appData, withIntermediateDirectories: true)
            try Self.applyRestore()
            database = try AppDatabase.open(in: .appData)
        } catch {
            fatalError("Failed to open the library: \(error)")
        }
        let model = AppModel(database: database)
        // Every page opens on one stack; the sidebar picks its root.
        model.tab = .library
        let enrichment = EnrichmentQueue(database: database)
        Task { [database] in
            async let lists: Void = model.discover.refreshStale()
            async let fanzaLists: Void = model.fanzaDiscover.refreshStale()
            await WorkImages.prune(database)
            await LocalImport(database: database).rescanFlaggedLocalWorks()
            await enrichment.runPending()
            _ = await (lists, fanzaLists)
        }
        let player = PlaybackController(database: database)
        let video = VideoController(database: database, sleep: player.sleep)
        AudioRoute.onChange { player.routeChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                player.savePosition()
                // Pausing saves, which would make a video left paused the last played.
                if video.isPlaying { video.pause() }
            }
        }
        let window = MainWindow()
        video.isInBackground = { !window.showsVideo }
        _window = State(initialValue: window)
        _model = State(initialValue: model)
        _enrichment = State(initialValue: enrichment)
        _player = State(initialValue: player)
        _video = State(initialValue: video)
        _nowPlaying = State(initialValue: NowPlaying(audio: player, video: video))
    }

    /// Swaps in a backup staged from settings, before the library opens.
    private static func applyRestore() throws {
        let summary = try BackupRestore.applyPending(in: .appData, defaults: .standard) { secrets in
            // A Baidu refresh token works once: sharing the phone's would sign
            // out whichever of the two refreshes second.
            for (key, value) in secrets where key != BaiduClient.tokenKey {
                try KeychainStore.shared.set(value, for: key)
            }
        }
        if let summary {
            DiagnosticLog.shared.write("backup", "restore_applied", [
                "prefs": summary.prefs, "secrets": summary.secrets, "dirs": summary.dirs,
            ])
        }
    }

    var body: some Scene {
        // One window: the players and the pages open are the app's, not a window's.
        Window("Tonari", id: "main") {
            withAppState(RootView())
        }
        .defaultSize(width: 1100, height: 720)
        .onChange(of: appearance, initial: true) { NSApplication.shared.appearance = appearance.nsAppearance }
        .commands {
            CommandGroup(replacing: .newItem) {
                ImportCommand(window: window, model: model)
            }
            CommandGroup(after: .pasteboard) {
                SearchCommand(window: window, model: model)
            }
            CommandMenu("播放") {
                PlaybackMenu(window: window, model: model, nowPlaying: nowPlaying)
            }
        }

        Window("视频", id: "video") {
            withAppState(VideoPlayerWindow())
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 960, height: 540)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        // It opens with a video, not from the Window menu.
        .commandsRemoved()
        .onChange(of: model.showingVideo) {
            // A request rather than a state: asking again brings the window forward.
            guard model.showingVideo else { return }
            model.showingVideo = false
            openWindow(id: "video")
        }
        // A video started from the bar or a media key still needs its picture.
        .onChange(of: video.isPlaying || video.isLoading) { _, starting in
            if starting && !window.showsVideo { openWindow(id: "video") }
        }

        Window("预览", id: "preview") {
            withAppState(PreviewWindow())
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 960, height: 540)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        // It opens with a preview, not from the Window menu.
        .commandsRemoved()
        .onChange(of: window.preview.map(ObjectIdentifier.init)) { _, preview in
            if preview == nil { dismissWindow(id: "preview") } else { openWindow(id: "preview") }
        }

        Settings {
            SettingsView()
                .environment(window)
                .environment(accounts)
                .environment(model)
                .environment(enrichment)
                .environment(player)
                .environment(\.appDatabase, database)
        }
    }

    private func withAppState(_ content: some View) -> some View {
        content
            .environment(window)
            .environment(accounts)
            .environment(model)
            .environment(enrichment)
            .environment(player)
            .environment(video)
            .environment(nowPlaying)
            .environment(\.appDatabase, database)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Audio plays on with the window closed; the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private extension Appearance {
    /// Set on the app rather than per window, which reaches the menus and
    /// alerts and goes back to the system's own when cleared.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
