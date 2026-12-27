import AppKit
import SwiftUI
import TonariCore

@main
struct TonariApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var window = MainWindow()
    @State private var accounts = CloudAccounts()
    @State private var model: AppModel
    @State private var enrichment: EnrichmentQueue
    @State private var player: PlaybackController
    @State private var video: VideoController
    @State private var nowPlaying: NowPlaying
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
            await WorkImages.prune(database)
            await LocalImport(database: database).rescanFlaggedLocalWorks()
            await enrichment.runPending()
        }
        let player = PlaybackController(database: database)
        let video = VideoController(database: database, sleep: player.sleep)
        AudioRoute.onChange { player.routeChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { player.savePosition() }
        }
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
            RootView()
                .environment(window)
                .environment(accounts)
                .environment(model)
                .environment(enrichment)
                .environment(player)
                .environment(video)
                .environment(nowPlaying)
                .environment(\.appDatabase, database)
        }
        .defaultSize(width: 1100, height: 720)
        .onChange(of: appearance, initial: true) { NSApplication.shared.appearance = appearance.nsAppearance }
        .commands {
            CommandGroup(replacing: .newItem) {
                ImportCommand(window: window, model: model)
            }
            CommandMenu("播放") {
                PlaybackMenu(window: window, player: player)
            }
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
