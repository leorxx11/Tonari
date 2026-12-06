import Intents
import TonariCore

/// Feeds the system's playback suggestions, which the lock screen shows when
/// headphones connect (Control Center and the Home app too): a donation each
/// time a work starts, the works played last as upcoming media, and the
/// library's size as the user context. App Intents has no equivalent.
///
/// Every intent names its work as the container alone: the supported
/// combination with only `mediaContainer` in Intents.intentdefinition is what
/// opts the app into these suggestions.
enum MediaSuggestions {
    /// Once per launch, as Apple asks.
    static func publishUserContext(database: AppDatabase) {
        let context = INMediaUserContext()
        context.numberOfLibraryItems = try! database.reader.read { try Work.filter(Column("is_removed") == false).fetchCount($0) }
        context.becomeCurrent()
    }

    static func workStarted(_ work: Work, database: AppDatabase) {
        // Asks once; Siri won't hand the app a suggestion it picked until allowed.
        // Sendable so it doesn't inherit the main actor: the answer comes back on another queue.
        INPreferences.requestSiriAuthorization { @Sendable _ in }
        let productId = work.productId
        let played = INInteraction(
            intent: intent(for: WorkEntity(work)),
            response: INPlayMediaIntentResponse(code: .success, userActivity: nil)
        )
        Task {
            do {
                try await played.donate()
                DiagnosticLog.shared.write("siri", "donated", ["work": productId])
            } catch {
                DiagnosticLog.shared.write("siri", "donate_failed", ["work": productId, "error": "\(error)"])
            }
            let recent = try! await WorkEntityQuery.recentlyPlayed(in: database, audioOnly: true)
            INUpcomingMediaManager.shared.setSuggestedMediaIntents(NSOrderedSet(array: recent.map(intent(for:))))
        }
    }

    private static func intent(for work: WorkEntity) -> INPlayMediaIntent {
        let container = INMediaItem(
            identifier: work.id, title: work.title, type: .audioBook,
            artwork: work.cover.map { INImage(imageData: $0) }, artist: work.cast
        )
        return INPlayMediaIntent(
            mediaItems: nil, mediaContainer: container, playShuffled: nil, playbackRepeatMode: .unknown,
            resumePlayback: nil, playbackQueueLocation: .unknown, playbackSpeed: nil, mediaSearch: nil
        )
    }
}

/// Plays the work a suggestion names, where it was left.
final class PlayMediaHandler: NSObject, INPlayMediaIntentHandling {
    private let player: PlaybackController
    private let database: AppDatabase

    init(player: PlaybackController, database: AppDatabase) {
        self.player = player
        self.database = database
    }

    nonisolated func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        // A spoken request arrives as a search with nothing named; suggestions name the work.
        guard let productId = intent.mediaContainer?.identifier else {
            return INPlayMediaIntentResponse(code: .failure, userActivity: nil)
        }
        DiagnosticLog.shared.write("siri", "play_intent", ["work": productId])
        return INPlayMediaIntentResponse(code: await play(productId) ? .success : .failure, userActivity: nil)
    }

    /// A suggestion outlives the work it names once that is removed.
    private func play(_ productId: String) async -> Bool {
        let tracks = try! await database.reader.read { try WorkQueries.tracks(of: productId).fetchCount($0) }
        guard tracks > 0 else { return false }
        player.playWork(productId, database: database)
        return true
    }
}
