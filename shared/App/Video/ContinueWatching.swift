import TonariCore

/// Videos half watched, library or not, straight from the play history.
nonisolated struct ContinueWatching: Sendable {
    var progress: [VideoProgress] = []
    var labels: [String: VideoLabel] = [:]

    static func fetch(_ db: Database) throws -> ContinueWatching {
        let progress = try PlaybackStore.continueWatching(limit: 12, db)
        return ContinueWatching(progress: progress, labels: try VideoQueries.labels(progress.map(\.video), db))
    }
}

extension VideoProgress {
    nonisolated var remainingText: String {
        let minutes = max(1, (durationMs - positionMs) / 60_000)
        return minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分钟" : "\(minutes) 分钟"
    }
}

extension VideoItem {
    var displayTitle: String { customTitle ?? PlaybackStore.fileTitle(fileName) }
}
