import TonariCore

/// A play-history entry with the cover and target it opens.
nonisolated struct RecentItem: Identifiable, Sendable {
    let entry: PlayHistoryEntry
    let coverPath: String?
    /// Set when the entry is a work still in the library.
    let workId: String?
    /// 1-based position of the work's last track within its folder.
    let trackNumber: Int?
    /// How a video is shown.
    let label: VideoLabel?

    var id: String { entry.id }
    var title: String { label?.title ?? entry.title }

    static func fetch(limit: Int, _ db: Database) throws -> [RecentItem] {
        let entries = try CollectionQueries.recentlyPlayed(limit: limit, db)
        let works = try Work.filter(keys: entries.compactMap(\.workId)).filter(Column("is_removed") == false).fetchAll(db)
        let worksById = Dictionary(uniqueKeysWithValues: works.map { ($0.productId, $0) })
        let labels = try VideoQueries.labels(entries.compactMap(PlayableVideo.init(history:)), db)
        return try entries.map { entry in
            if entry.kind == "work", let work = entry.workId.flatMap({ worksById[$0] }) {
                RecentItem(entry: entry, coverPath: work.mainImageLocalPath, workId: work.productId, trackNumber: try HomeQueries.trackNumber(of: work, db), label: nil)
            } else {
                RecentItem(entry: entry, coverPath: labels[entry.id]?.cover, workId: nil, trackNumber: nil, label: labels[entry.id])
            }
        }
    }

    var caption: String {
        if let trackNumber { return "听到第 \(trackNumber) 首" }
        if let duration = entry.durationMs, duration > 0 {
            return "看到 \(min(100, entry.positionMs * 100 / duration))%"
        }
        return entry.playedAt.formatted(.relative(presentation: .named))
    }
}
