import Observation
import TonariCore

/// Background metadata enrichment (first-time fill) and pausable/resumable
/// metadata upgrades/refreshes across the library.
@Observable
final class EnrichmentQueue {
    let service: MetadataEnrichment
    private let database: AppDatabase

    private(set) var current: String?
    private(set) var done = 0
    private(set) var total = 0
    private var attempts: [String: Int] = [:]
    private var running = false

    private(set) var upgradeCurrent: String?
    private(set) var upgradeDone = 0
    private(set) var upgradeTotal = 0
    private(set) var upgradeFailedIds: [String] = []
    private(set) var upgradePausing = false
    private var upgradeTask: Task<Void, Never>?

    private static let maxAttempts = 2

    var isActive: Bool { current != nil }
    var isUpgrading: Bool { upgradeTask != nil }

    init(database: AppDatabase) {
        self.database = database
        service = MetadataEnrichment(database: database, documents: .documentsDirectory) { productId in
            Task { @MainActor in
                ThumbnailCache.shared.evict(prefix: "images/\(productId)/")
            }
        }
    }

    /// Enriches every pending work, re-querying after each pass so works
    /// imported meanwhile are picked up too. Without a server they wait:
    /// saving one in settings runs this again.
    func runPending(reset: Bool = false) async {
        if reset { attempts = [:] }
        guard !running, TonariServer.isConfigured else { return }
        running = true
        defer {
            running = false
            current = nil
        }
        while true {
            let pending = try! await database.reader.read { db in
                try Work.filter(Column("is_removed") == false).fetchAll(db)
            }
            .filter { MetadataEnrichment.needsEnrichment($0, documents: .documentsDirectory) && attempts[$0.productId, default: 0] < Self.maxAttempts }
            guard !pending.isEmpty else { return }
            total = pending.count
            for (index, work) in pending.enumerated() {
                let id = work.productId
                current = id
                done = index
                attempts[id, default: 0] += 1
                do {
                    try await service.enrich(id)
                } catch {
                    DiagnosticLog.shared.write("metadata", "enrich_failed", ["productId": id, "attempt": attempts[id]!, "error": "\(error)"])
                    if attempts[id]! >= Self.maxAttempts {
                        try! database.logEvent(
                            category: "metadata", title: "资料补全失败", detail: error.localizedDescription,
                            productId: id, workTitle: work.displayTitle, action: .enrich
                        )
                    }
                }
            }
        }
    }

    /// Runs the pausable/resumable metadata upgrade over outdated works.
    func startUpgrade(catalog: Catalog? = nil, fresh: Bool = false, notices: Notices) {
        guard upgradeTask == nil else { return }
        upgradeFailedIds = []
        upgradeDone = 0
        upgradeTotal = 0
        upgradePausing = false
        upgradeTask = Task {
            let result = await service.refreshOutdated(of: catalog, fresh: fresh) { done, total, id in
                Task { @MainActor in
                    self.upgradeDone = done
                    self.upgradeTotal = total
                    self.upgradeCurrent = id
                }
            }
            upgradeFailedIds = result.failedIds
            upgradeDone = result.updated
            upgradeCurrent = nil
            upgradePausing = false
            upgradeTask = nil
            if result.cancelled {
                notices.show("已暂停更新，已完成 \(result.updated) 部", .info)
            } else if result.failedIds.isEmpty {
                notices.show(result.updated == 0 ? "全部作品已是最新" : "已更新 \(result.updated) 部作品资料")
            } else {
                notices.show("更新完成：成功 \(result.updated) 部，\(result.failedIds.count) 部失败", .failure)
                let preview = result.failedIds.prefix(10).joined(separator: "、")
                    + (result.failedIds.count > 10 ? " 等" : "")
                try! database.logEvent(
                    category: "update",
                    severity: .warning,
                    title: "\(result.failedIds.count) 部作品资料更新失败",
                    detail: preview,
                    action: .libraryUpdate
                )
            }
        }
    }

    /// Resets `catalog`'s enriched works to `metadata_version = 0` and starts
    /// refreshing them through the resumable queue.
    func startFullRefresh(catalog: Catalog, notices: Notices) {
        guard upgradeTask == nil else { return }
        let count = try! database.markForMetadataRefresh(catalog: catalog)
        guard count > 0 else {
            notices.show("没有可刷新的 \(catalog.label) 作品", .info)
            return
        }
        startUpgrade(catalog: catalog, fresh: true, notices: notices)
    }

    /// Stops after the in-flight work finishes; remaining works keep their old
    /// `metadata_version` and resume next time.
    func pauseUpgrade() {
        guard upgradeTask != nil else { return }
        upgradePausing = true
        upgradeTask?.cancel()
    }

    /// Marks remaining outdated works as up to date so permanently delisted
    /// works don't stay stuck in the queue.
    func dismissOutdated() {
        let ids = try! database.reader.read { try LibraryUpdate.outdatedWorkIds($0) }
        try! database.markMetadataUpToDate(ids)
        upgradeFailedIds = []
    }
}
