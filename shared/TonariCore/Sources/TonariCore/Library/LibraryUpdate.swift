import Foundation
import GRDB

/// Counts shown on the library update screen: works still missing metadata,
/// works behind the current parser version, and total enriched works per catalog.
public struct LibraryUpdateCounts: Equatable, Sendable {
    public var pendingDLsite: Int
    public var pendingFanza: Int
    public var outdatedDLsite: Int
    public var outdatedFanza: Int
    public var enrichedDLsite: Int
    public var enrichedFanza: Int

    public init(
        pendingDLsite: Int = 0, pendingFanza: Int = 0,
        outdatedDLsite: Int = 0, outdatedFanza: Int = 0,
        enrichedDLsite: Int = 0, enrichedFanza: Int = 0
    ) {
        self.pendingDLsite = pendingDLsite
        self.pendingFanza = pendingFanza
        self.outdatedDLsite = outdatedDLsite
        self.outdatedFanza = outdatedFanza
        self.enrichedDLsite = enrichedDLsite
        self.enrichedFanza = enrichedFanza
    }

    public var pendingTotal: Int { pendingDLsite + pendingFanza }
    public var outdatedTotal: Int { outdatedDLsite + outdatedFanza }
    public var enrichedTotal: Int { enrichedDLsite + enrichedFanza }

    public static func fetch(_ db: Database, documents: URL) throws -> LibraryUpdateCounts {
        let works = try Work.filter(Column("is_removed") == false).fetchAll(db)
        var counts = LibraryUpdateCounts()
        for work in works {
            let catalog = Catalog.of(work.productId)
            let pending = MetadataEnrichment.needsEnrichment(work, documents: documents)
            switch catalog {
            case .dlsite:
                if pending { counts.pendingDLsite += 1 }
                if work.scrapedAt != nil {
                    counts.enrichedDLsite += 1
                    if work.metadataVersion < Catalog.dlsite.metadataVersion { counts.outdatedDLsite += 1 }
                }
            case .fanza:
                if pending { counts.pendingFanza += 1 }
                if work.scrapedAt != nil {
                    counts.enrichedFanza += 1
                    if work.metadataVersion < Catalog.fanza.metadataVersion { counts.outdatedFanza += 1 }
                }
            }
        }
        return counts
    }
}

/// Constants, queries and periodic reminders for library metadata and stats updates.
public enum LibraryUpdate {
    /// Kept under its original key so existing refresh timestamps survive the update.
    public static let statsRefreshedKey = "dlsite.statsRefreshedAt"
    public static let statsRemindedKey = "stats.remindedAt"
    public static let metadataNotifiedVersionKey = "metadata.notifiedVersion"
    static let statsReminderInterval: TimeInterval = 15 * 24 * 3600

    public static var versionTag: String {
        "dlsite:\(Catalog.dlsite.metadataVersion),fanza:\(Catalog.fanza.metadataVersion)"
    }

    /// Enriched non-removed works whose `metadata_version` is behind their
    /// catalog's current parser version, ordered deterministically for resumption.
    public static func outdatedWorkIds(_ db: Database, catalog: Catalog? = nil) throws -> [String] {
        switch catalog {
        case .dlsite:
            try String.fetchAll(
                db,
                sql: "SELECT product_id FROM works WHERE is_removed = 0 AND scraped_at IS NOT NULL AND product_id GLOB 'RJ[0-9]*' AND metadata_version < ? ORDER BY product_id",
                arguments: [Catalog.dlsite.metadataVersion]
            )
        case .fanza:
            try String.fetchAll(
                db,
                sql: "SELECT product_id FROM works WHERE is_removed = 0 AND scraped_at IS NOT NULL AND product_id NOT GLOB 'RJ[0-9]*' AND metadata_version < ? ORDER BY product_id",
                arguments: [Catalog.fanza.metadataVersion]
            )
        case nil:
            try String.fetchAll(
                db,
                sql: """
                    SELECT product_id FROM works
                    WHERE is_removed = 0 AND scraped_at IS NOT NULL
                      AND ((product_id GLOB 'RJ[0-9]*' AND metadata_version < ?)
                        OR (product_id NOT GLOB 'RJ[0-9]*' AND metadata_version < ?))
                    ORDER BY product_id
                    """,
                arguments: [Catalog.dlsite.metadataVersion, Catalog.fanza.metadataVersion]
            )
        }
    }
}

extension AppDatabase {
    /// Resets `metadata_version` to 0 for enriched works of `catalog` so the
    /// resumable upgrade queue refreshes every one of them.
    @discardableResult
    public func markForMetadataRefresh(catalog: Catalog) throws -> Int {
        try writer.write { db in
            let condition = catalog == .dlsite ? "product_id GLOB 'RJ[0-9]*'" : "product_id NOT GLOB 'RJ[0-9]*'"
            try db.execute(sql: "UPDATE works SET metadata_version = 0 WHERE is_removed = 0 AND scraped_at IS NOT NULL AND \(condition)")
            return db.changesCount
        }
    }

    /// Marks specific works as up to date with their catalog's current parser
    /// version, e.g. to dismiss permanently delisted works from the upgrade queue.
    public func markMetadataUpToDate(_ productIds: [String]) throws {
        guard !productIds.isEmpty else { return }
        try writer.write { db in
            for id in productIds {
                try db.execute(
                    sql: "UPDATE works SET metadata_version = ? WHERE product_id = ?",
                    arguments: [Catalog.of(id).metadataVersion, id]
                )
            }
        }
    }

    /// Records when a source folder was last scanned.
    public func markFolderScanned(_ folderId: String, at date: Date = .now) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE imported_folders SET last_scanned_at = ? WHERE id = ?",
                arguments: [Int64(date.timeIntervalSince1970), folderId]
            )
        }
    }

    /// Logs a reminder every 15 days when the library has enriched works and
    /// stats haven't been refreshed within the interval.
    public func remindStatsRefreshIfDue(defaults: UserDefaults, now: Date = .now) throws {
        let earliest = try reader.read { db in
            try Int64.fetchOne(db, sql: "SELECT MIN(scraped_at) FROM works WHERE is_removed = 0 AND scraped_at IS NOT NULL")
        }
        guard let earliest else { return }
        let refreshed = defaults.double(forKey: LibraryUpdate.statsRefreshedKey)
        let reminded = defaults.double(forKey: LibraryUpdate.statsRemindedKey)
        let baseline = max(refreshed > 0 ? refreshed : Double(earliest), reminded)
        guard now.timeIntervalSince1970 - baseline >= LibraryUpdate.statsReminderInterval else { return }
        try logEvent(
            category: "update",
            severity: .info,
            title: refreshed > 0 ? "已超过 15 天没有更新统计数据" : "可以更新作品统计数据",
            detail: "批量更新评分、收藏、销量与排名，仅需几秒。",
            action: .libraryUpdate,
            at: now
        )
        defaults.set(now.timeIntervalSince1970, forKey: LibraryUpdate.statsRemindedKey)
    }

    /// Logs one inbox prompt per parser version bump when enriched works lag
    /// behind `Catalog.metadataVersion`; never fetches automatically.
    public func notifyMetadataUpgradeIfNeeded(defaults: UserDefaults, now: Date = .now) throws {
        let (dlsite, fanza) = try reader.read { db in
            (
                try LibraryUpdate.outdatedWorkIds(db, catalog: .dlsite).count,
                try LibraryUpdate.outdatedWorkIds(db, catalog: .fanza).count
            )
        }
        let tag = LibraryUpdate.versionTag
        if dlsite + fanza == 0 {
            defaults.set(tag, forKey: LibraryUpdate.metadataNotifiedVersionKey)
            return
        }
        guard defaults.string(forKey: LibraryUpdate.metadataNotifiedVersionKey) != tag else { return }
        let detail = switch (dlsite > 0, fanza > 0) {
        case (true, true): "DLsite \(dlsite) 部、FANZA \(fanza) 部作品可升级本地资料，支持随时暂停与续传。"
        case (true, false): "DLsite 共 \(dlsite) 部作品可升级本地资料，支持随时暂停与续传。"
        default: "FANZA 共 \(fanza) 部作品可升级本地资料，支持随时暂停与续传。"
        }
        try logEvent(
            category: "update",
            severity: .info,
            title: "资料解析规则已更新",
            detail: detail,
            action: .libraryUpdate,
            at: now
        )
        defaults.set(tag, forKey: LibraryUpdate.metadataNotifiedVersionKey)
    }
}
