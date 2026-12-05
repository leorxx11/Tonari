import Observation
import SwiftUI
import TonariCore

/// Coordinates incremental source checks ("检查新增") and pausable/resumable
/// per-source batch file rescans ("重扫全部作品文件"), keeping progress alive
/// across navigation and collecting disappeared works for user confirmation.
@Observable
final class SourceSyncController {
    struct RescanState {
        let folder: ImportedFolder
        var remaining: [Work]
        let total: Int
        var done = 0
        var updated = 0
        var current: String?
        var missingWorks: [Work] = []
        var failedIds: [String] = []
        var isRunning = false
        var isPausing = false
        var pauseReason: String?
    }

    private let database: AppDatabase
    private let notices: Notices

    private(set) var rescan: RescanState?
    /// Works detected as absent from their source, awaiting confirmation sheet.
    var pendingMissingWorks: [Work] = []
    private var rescanTask: Task<Void, Never>?

    var isRescanRunning: Bool { rescan?.isRunning == true }

    init(database: AppDatabase, notices: Notices) {
        self.database = database
        self.notices = notices
    }

    /// Runs an incremental top-level check over one or more sources: imports
    /// new works and their subtitles, updates moved folder paths, triggers
    /// metadata enrichment for new works, and queues any disappeared works for
    /// confirmation without deleting them.
    func syncSources(_ folders: [ImportedFolder], tasks: LibraryTasks, enrichment: EnrichmentQueue) async {
        guard !folders.isEmpty else { return }
        let single = folders.count == 1
        let title = single ? "检查新增" : "检查全部来源"
        let initialDetail = single ? folders[0].displayName : "共 \(folders.count) 个来源"
        var totalInserted = 0
        var missingById: [String: Work] = [:]

        await tasks.run(title, detail: initialDetail) {
            var failedSources: [String] = []
            for (index, folder) in folders.enumerated() {
                let prefix = single ? folder.displayName : "(\(index + 1)/\(folders.count)) \(folder.displayName)"
                tasks.report("\(prefix) · 扫描目录…")
                do {
                    let (inserted, missing) = try await syncOne(folder, prefix: prefix, tasks: tasks)
                    totalInserted += inserted
                    for work in missing { missingById[work.productId] = work }
                } catch {
                    if single { throw error }
                    failedSources.append(folder.displayName)
                    DiagnosticLog.shared.write("sync", "source_sync_failed", ["source": folder.displayName, "error": "\(error)"])
                    try! database.logEvent(
                        category: "import",
                        severity: .warning,
                        title: "检查来源失败",
                        detail: error.localizedDescription,
                        sourceName: folder.displayName,
                        action: Self.reauth(after: error)
                    )
                }
            }
            let missing = missingById.values.sorted { $0.productId < $1.productId }
            if !missing.isEmpty {
                pendingMissingWorks = missing
            }
            var parts: [String] = []
            parts.append(totalInserted > 0 ? "新增 \(totalInserted) 部作品" : "没有新增作品")
            if !missing.isEmpty { parts.append("\(missing.count) 部已不在原位置") }
            if !failedSources.isEmpty { parts.append("\(failedSources.count) 个来源失败") }
            return parts.joined(separator: "，")
        }

        if totalInserted > 0 {
            await enrichment.runPending()
        }
    }

    private func syncOne(_ folder: ImportedFolder, prefix: String, tasks: LibraryTasks) async throws -> (inserted: Int, missing: [Work]) {
        if folder.type == "local" {
            let synced = try await LocalImport(database: database).syncSource(folder)
            return (synced.summary.worksInserted, synced.missingWorks)
        }
        let remote = try remoteImporter(for: folder)
        let synced = try await remote.syncSource(folder) { found, current in
            Task { @MainActor in tasks.report("\(prefix) · 已找到 \(found) 部新作品 · \(current)") }
        }
        let incomplete = synced.imported.summary.incompleteWorks
        if !incomplete.isEmpty {
            try database.logEvent(
                category: "import",
                severity: .warning,
                title: "\(incomplete.count) 个作品扫描失败",
                detail: "\(folder.type == "p115" ? "疑似 115 风控" : "列目录失败")，已跳过：\(incomplete.joined(separator: "、"))。",
                sourceName: folder.displayName
            )
        }
        if synced.imported.subtitleCount > 0 {
            let total = synced.imported.subtitleCount
            _ = try await remote.importSubtitles(synced.imported) { done, _ in
                Task { @MainActor in tasks.report("\(prefix) · 下载字幕 \(done)/\(total)") }
            }
        }
        return (synced.imported.summary.worksInserted, synced.missingWorks)
    }

    /// Starts rescanning every active work under `folder` to pick up renamed,
    /// added or deleted files inside work folders.
    func startRescan(of folder: ImportedFolder) {
        guard rescanTask == nil else { return }
        let works = try! database.reader.read { db in
            try Work.filter(Column("imported_folder_id") == folder.id && Column("is_removed") == false)
                .order(Column("product_id"))
                .fetchAll(db)
        }
        guard !works.isEmpty else {
            notices.show("「\(folder.displayName)」下没有可重扫的作品", .info)
            return
        }
        rescan = RescanState(folder: folder, remaining: works, total: works.count)
        resumeRescan()
    }

    func resumeRescan() {
        guard let state = rescan, !state.isRunning, !state.remaining.isEmpty else { return }
        rescan?.isRunning = true
        rescan?.isPausing = false
        rescan?.pauseReason = nil
        let folder = state.folder
        let batch = state.remaining
        let baseDone = state.done
        let total = state.total

        rescanTask = Task {
            let result: BatchRescanResult
            do {
                if folder.type == "local" {
                    result = try await LocalImport(database: database).rescanWorks(batch, in: folder) { idx, _, id in
                        Task { @MainActor in
                            self.rescan?.done = baseDone + idx
                            self.rescan?.current = id
                        }
                    }
                } else {
                    let remote = try remoteImporter(for: folder)
                    result = await remote.rescanWorks(batch, of: folder) { idx, _, id in
                        Task { @MainActor in
                            self.rescan?.done = baseDone + idx
                            self.rescan?.current = id
                        }
                    }
                }
            } catch {
                var r = BatchRescanResult()
                r.interruptedError = error
                result = r
            }

            let nextRemaining = Array(batch.dropFirst(result.processed))
            let newDone = baseDone + result.processed
            rescan?.remaining = nextRemaining
            rescan?.done = newDone
            rescan?.updated += result.updated
            rescan?.missingWorks += result.missingWorks
            rescan?.failedIds += result.failedIds
            rescan?.current = nil
            rescan?.isRunning = false
            rescan?.isPausing = false
            rescanTask = nil

            if let error = result.interruptedError {
                rescan?.pauseReason = error.localizedDescription
                notices.show("\(error.localizedDescription)（已处理 \(newDone)/\(total)，可稍后继续）", .failure)
                try! database.logEvent(
                    category: "import",
                    severity: .warning,
                    title: "批量重扫已暂停",
                    detail: "\(error.localizedDescription)（已完成 \(newDone)/\(total)）",
                    sourceName: folder.displayName,
                    action: Self.reauth(after: error)
                )
                return
            }

            if result.cancelled {
                rescan?.pauseReason = "已暂停"
                notices.show("已暂停重扫（已完成 \(newDone)/\(total)）", .info)
                return
            }

            let finished = rescan!
            rescan = nil
            if !finished.missingWorks.isEmpty {
                pendingMissingWorks = finished.missingWorks
            }
            var parts = ["已重扫 \(finished.updated) 部作品"]
            if !finished.missingWorks.isEmpty { parts.append("\(finished.missingWorks.count) 部未找到") }
            if !finished.failedIds.isEmpty { parts.append("\(finished.failedIds.count) 部失败") }
            notices.show(parts.joined(separator: "，"), finished.failedIds.isEmpty ? .success : .failure)
        }
    }

    func pauseRescan() {
        guard rescanTask != nil else { return }
        rescan?.isPausing = true
        rescanTask?.cancel()
    }

    func cancelRescan() {
        rescanTask?.cancel()
        rescanTask = nil
        rescan = nil
    }

    private func remoteImporter(for folder: ImportedFolder) throws -> RemoteImport {
        switch folder.type {
        case "p115": RemoteImport.p115(database)
        case "gdrive": RemoteImport.gdrive(database)
        case "baidu": RemoteImport.baidu(database)
        default: RemoteImport.webdav(database, client: try database.webdavClient(folder.serverId!))
        }
    }

    private static func reauth(after error: Error) -> AppEvents.Action? {
        if error as? P115Error == .authExpired { return .reauth }
        if error as? GDriveError == .authExpired { return .gdriveReauth }
        if error as? BaiduError == .authExpired { return .baiduReauth }
        return nil
    }
}
