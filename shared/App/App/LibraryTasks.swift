import Observation
import SwiftUI
import TonariCore

/// The import or rescan currently running, shown as a banner over the
/// library; the outcome shows as a notice, and failures also go to the
/// message inbox, where they outlive it.
@Observable
final class LibraryTasks {
    private let database: AppDatabase
    private let notices: Notices
    struct Running: Equatable {
        let title: String
        var detail: String
    }

    private(set) var running: Running?

    var isBusy: Bool { running != nil }

    init(database: AppDatabase, notices: Notices) {
        self.database = database
        self.notices = notices
    }

    /// Updates the running task's detail line, e.g. with progress.
    func report(_ detail: String) {
        running?.detail = detail
    }

    func run(_ title: String, detail: String, _ operation: () async throws -> String?) async {
        running = Running(title: title, detail: detail)
        DiagnosticLog.shared.write("library_task", "start", ["title": title, "detail": detail])
        do {
            if let message = try await operation() {
                notices.show(message)
            }
            DiagnosticLog.shared.write("library_task", "done", ["title": title])
        } catch {
            notices.show("\(title)失败：\(error.localizedDescription)", .failure)
            DiagnosticLog.shared.write("library_task", "failed", ["title": title, "error": "\(error)"])
            try! database.logEvent(
                category: "task", title: "\(title)失败", detail: error.localizedDescription, action: Self.reauth(after: error)
            )
        }
        running = nil
    }

    private static func reauth(after error: Error) -> AppEvents.Action? {
        if error as? P115Error == .authExpired { return .reauth }
        if error as? BaiduError == .authExpired { return .baiduReauth }
        return nil
    }
}

extension AppModel {
    /// A FANZA work is nothing without its match on the server, so importing
    /// them waits until one is set; DLsite works play without metadata.
    func canImport(_ catalog: Catalog) -> Bool {
        catalog == .dlsite || hasServer(for: "导入 FANZA 作品")
    }

    /// Works' metadata and numbers come through the server; says so when
    /// `action` needs one and none is set.
    func hasServer(for action: String) -> Bool {
        guard !TonariServer.isConfigured else { return true }
        notices.show("\(action)前，请先在「设置 → 服务器」填写地址和 token", .failure)
        return false
    }

    /// Adds folders the user picked as sources and imports their works, then
    /// fills in the metadata of them all.
    func importLocalFolders(_ urls: [URL], catalog: Catalog, database: AppDatabase, enrichment: EnrichmentQueue) async {
        let flow = LocalImport(database: database)
        for url in urls {
            await tasks.run("导入本地文件夹", detail: url.lastPathComponent) {
                let folder = try flow.addFolder(url, catalog: catalog)
                let summary = try await flow.importFolder(folder)
                if summary.workIds.isEmpty { try flow.removeIfEmpty(folder) }
                return summary.resultText
            }
        }
        await enrichment.runPending()
    }

    /// Imports the works found in a remote folder, or the one work it is,
    /// then downloads their subtitles as a task of its own while metadata
    /// fills in.
    func importRemoteFolder(_ folder: RemoteEntry, catalog: Catalog, database: AppDatabase, enrichment: EnrichmentQueue) async {
        let kind = folder.remoteKind
        let tasks = tasks
        var importer: RemoteImport?
        var imported: RemoteImport.Imported?
        let title = switch kind {
        case .p115: "导入 115 网盘"
        case .webdav: "导入 WebDAV"
        case .baidu: "导入百度网盘"
        }
        await tasks.run(title, detail: folder.name) {
            let remote = switch kind {
            case .p115: RemoteImport.p115(database)
            case .webdav: RemoteImport.webdav(database, client: try database.webdavClient(folder.sourceId))
            case .baidu: RemoteImport.baidu(database)
            }
            importer = remote
            let result = try await remote.importFolder(folder, catalog: catalog) { found, current in
                Task { @MainActor in tasks.report("扫描中 · 已找到 \(found) 个新作品 · \(current)") }
            }
            let incomplete = result.summary.incompleteWorks
            if !incomplete.isEmpty {
                try database.logEvent(
                    category: "import", severity: .warning, title: "\(incomplete.count) 个作品扫描失败",
                    detail: "\(kind == .p115 ? "疑似 115 风控" : "列目录失败")，已跳过：\(incomplete.joined(separator: "、"))。可稍后重新导入整个文件夹。",
                    sourceName: folder.name
                )
            }
            imported = result
            return result.summary.resultText
        }
        guard let importer, let imported, imported.subtitleCount > 0 else {
            await enrichment.runPending()
            return
        }
        async let enriched: Void = enrichment.runPending()
        await tasks.run("下载字幕", detail: "0 / \(imported.subtitleCount)") {
            let downloaded = try await importer.importSubtitles(imported) { done, total in
                Task { @MainActor in tasks.report("\(done) / \(total)") }
            }
            return "字幕下载完成：\(downloaded) / \(imported.subtitleCount)"
        }
        await enriched
    }
    /// Copies videos picked in Files into the app and adds them to the library.
    func importVideos(_ urls: [URL], database: AppDatabase) async {
        let tasks = tasks
        await tasks.run("导入视频", detail: "0 / \(urls.count)") {
            for (index, url) in urls.enumerated() {
                try database.addVideo(try await LocalVideoImport.adopt(url))
                tasks.report("\(index + 1) / \(urls.count)")
            }
            return "已导入 \(urls.count) 个视频"
        }
    }

    /// Rescans one work and prompts for removal if its source folder vanished.
    func rescanWork(_ work: Work, database: AppDatabase) {
        Task {
            await tasks.run("重新扫描作品", detail: work.productId) {
                do {
                    let summary = try await reimport(work, database: database)
                    return summary.contentText.isEmpty ? "作品已重新扫描" : "作品已重新扫描：\(summary.contentText)"
                } catch RescanError.workFolderMissing {
                    missingRescanWork = work
                    return nil
                }
            }
        }
    }

    /// Rescans one work from its source, reviving it if removed.
    func reimport(_ work: Work, database: AppDatabase) async throws -> ImportSummary {
        let folder = try await database.reader.read { db in
            try work.importedFolderId.flatMap { try ImportedFolder.fetchOne(db, key: $0) }
        }
        guard let folder else { throw LocalImport.Failure("原始导入位置已不存在，无法重新扫描") }
        switch folder.type {
        case "local": return try await LocalImport(database: database).reimportWork(work, from: folder)
        case "p115": return try await RemoteImport.p115(database).reimportWork(work)
        case "baidu": return try await RemoteImport.baidu(database).reimportWork(work)
        default: return try await RemoteImport.webdav(database, client: try database.webdavClient(folder.serverId!)).reimportWork(work)
        }
    }

    /// Translates what a work is missing, or with `force` redoes it all;
    /// `done` runs once the translation is in.
    func translate(_ productId: String, force: Bool, database: AppDatabase, done: @escaping () -> Void) {
        let tasks = tasks
        let translation = WorkTranslation(database: database)
        Task {
            await tasks.run("翻译", detail: productId) {
                try await translation.translate(productId, force: force) { stage in
                    let text = switch stage {
                    case .title: "翻译标题"
                    case .description(let done, let total): "翻译简介 \(done)/\(total) 段"
                    case .trackNames(let done, let total): "翻译曲目名 \(done)/\(total)"
                    }
                    Task { @MainActor in tasks.report(text) }
                }
                done()
                return "翻译完成"
            }
        }
    }

    /// Brings the ratings, sales and ranks of the whole library up to date.
    func refreshAllStats(with enrichment: EnrichmentQueue) {
        guard hasServer(for: "更新统计数据") else { return }
        let tasks = tasks
        let service = enrichment.service
        Task {
            await tasks.run("更新统计数据", detail: "准备中") {
                let result = await service.refreshAllStats { done, total in
                    Task { @MainActor in tasks.report("正在批量更新 \(done)/\(total)…") }
                }
                if result.updated > 0 {
                    UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: LibraryUpdate.statsRefreshedKey)
                }
                if result.total == 0 { return "没有可更新统计数据的作品" }
                return result.failed == 0
                    ? "已更新 \(result.updated) 部作品的统计数据"
                    : "已更新 \(result.updated)/\(result.total) 部，\(result.failed) 部失败"
            }
        }
    }

    /// Writes a backup into `folder`, leaving out the secrets named.
    func exportBackup(to folder: URL, dirs: [BackupDir], withoutSecrets skipped: Set<String> = [], database: AppDatabase) {
        let tasks = tasks
        Task {
            await tasks.run("备份", detail: "准备中") {
                let backup = try await Self.writeBackup(of: database, into: folder, dirs: dirs, withoutSecrets: skipped, tasks: tasks)
                UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: BackupExport.lastExportedKey)
                try database.logEvent(category: "backup", severity: .info, title: "备份完成", detail: backup.lastPathComponent)
                return "备份完成：\(backup.lastPathComponent)"
            }
        }
    }

    @concurrent
    private static func writeBackup(
        of database: AppDatabase, into url: URL, dirs: [BackupDir], withoutSecrets skipped: Set<String>, tasks: LibraryTasks
    ) async throws -> URL {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var reported = ""
        return try BackupExport.run(
            database: database,
            documents: .appData,
            into: url,
            dirs: dirs,
            prefs: UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)!,
            secrets: try KeychainStore.shared.all().filter { !skipped.contains($0.key) }
        ) { stage, done, total in
            // Image folders are thousands of small files; report per percent.
            let text = total > 1
                ? "\(stage) \(done * 100 / total)% · \(total.formatted(.byteCount(style: .file)))"
                : stage
            guard text != reported else { return }
            reported = text
            Task { @MainActor in tasks.report(text) }
        }
    }
}

extension BackupDir {
    @concurrent
    static func sizes() async -> [BackupDir: Int64] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, try! $0.size(in: .appData)) })
    }
}

extension Work {
    /// Everything there is to translate has been, `tracks` included.
    func isTranslated(tracks: [Track] = []) -> Bool {
        titleZh?.isEmpty == false
            && (descriptionHtml?.isEmpty != false || descriptionHtmlZh?.isEmpty == false)
            && tracks.allSatisfy { $0.titleZh?.isEmpty == false }
    }
}
