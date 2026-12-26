import SwiftUI
import TonariCore

@main
struct TonariApp: App {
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
            database = try AppDatabase.open(in: .appData)
        } catch {
            fatalError("Failed to open the library: \(error)")
        }
        let player = PlaybackController(database: database)
        let video = VideoController(database: database, sleep: player.sleep)
        AudioRoute.onChange { player.routeChanged() }
        _model = State(initialValue: AppModel(database: database))
        _enrichment = State(initialValue: EnrichmentQueue(database: database))
        _player = State(initialValue: player)
        _video = State(initialValue: video)
        _nowPlaying = State(initialValue: NowPlaying(audio: player, video: video))
    }

    var body: some Scene {
        // One window: the players and the pages open are the app's, not a window's.
        Window("Tonari", id: "main") {
            RootView()
                .environment(model)
                .environment(enrichment)
                .environment(player)
                .environment(video)
                .environment(nowPlaying)
                .environment(\.appDatabase, database)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 1100, height: 720)
    }
}
