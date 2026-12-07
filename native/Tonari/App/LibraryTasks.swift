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
        if error as? GDriveError == .authExpired { return .gdriveReauth }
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

    /// Adds a folder picked in Files as a source and imports its works.
    func importLocalFolder(_ url: URL, catalog: Catalog, database: AppDatabase, enrichment: EnrichmentQueue) async {
        let flow = LocalImport(database: database)
        await tasks.run("导入本地文件夹", detail: url.lastPathComponent) {
            let folder = try flow.addFolder(url, catalog: catalog)
            let summary = try await flow.importFolder(folder)
            if summary.workIds.isEmpty { try flow.removeIfEmpty(folder) }
            return summary.resultText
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
        case .gdrive: "导入 Google 云端硬盘"
        case .baidu: "导入百度网盘"
        }
        await tasks.run(title, detail: folder.name) {
            let remote = switch kind {
            case .p115: RemoteImport.p115(database)
            case .webdav: RemoteImport.webdav(database, client: try database.webdavClient(folder.sourceId))
            case .gdrive: RemoteImport.gdrive(database)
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
        case "gdrive": return try await RemoteImport.gdrive(database).reimportWork(work)
        case "baidu": return try await RemoteImport.baidu(database).reimportWork(work)
        default: return try await RemoteImport.webdav(database, client: try database.webdavClient(folder.serverId!)).reimportWork(work)
        }
    }
}

/// Progress of the running library task, pinned above the bottom edge.
struct TaskBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment

    var body: some View {
        if let running = model.tasks.running {
            banner(running.title, running.detail)
        } else if let rescan = model.sourceSync.rescan, rescan.isRunning {
            banner(
                rescan.isPausing ? "正在暂停重扫…" : "重扫文件 \(rescan.done + 1)/\(rescan.total)",
                rescan.current ?? rescan.folder.displayName
            )
        } else if let current = enrichment.upgradeCurrent {
            banner(
                enrichment.upgradePausing ? "正在暂停更新…" : "更新资料 \(enrichment.upgradeDone + 1)/\(enrichment.upgradeTotal)",
                current
            )
        } else if let current = enrichment.current {
            banner("补全资料 \(enrichment.done + 1)/\(enrichment.total)", current)
        }
    }

    private func banner(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}
