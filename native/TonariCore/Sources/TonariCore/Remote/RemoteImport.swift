import Foundation
import GRDB

/// Imports works from a remote folder. Tracks store the file's handle as
/// their path (115: the pickcode, WebDAV: the server path, Google Drive: the
/// file id, Baidu: the fs_id) and works the path of their folder, which is all playback and
/// rescans need.
public struct RemoteImport: Sendable {
    /// (works found so far, the work being scanned)
    public typealias Progress = @Sendable (Int, String) -> Void

    /// Works already in the library whose subtitles are still remote.
    public struct Imported: Sendable {
        public let summary: ImportSummary
        let scan: ScanResult
        let subtitles: [ScannedFile]

        public var subtitleCount: Int { subtitles.count }
    }

    /// Result of an incremental source check: new works imported plus any
    /// active works of this source absent from the listing.
    public struct Synced: Sendable {
        public let imported: Imported
        public let missingWorks: [Work]
    }

    /// A failure every later request would meet too. `auth` ends any scan;
    /// `unavailable` (115 blocking, a WebDAV server out of reach) ends it
    /// between works, while one met inside a work only marks that work
    /// incomplete. `notFound` means the target folder itself no longer exists.
    enum Failure {
        case auth, unavailable, notFound
    }

    /// How one kind of remote source is listed, read and recorded.
    struct Source: Sendable {
        /// `imported_folders.type`
        let type: String
        let serverId: String
        let name: String
        let rootPath: String
        let list: @Sendable (String) async throws -> [RemoteEntry]
        let download: @Sendable (String) async throws -> Data
        let failure: @Sendable (Error) -> Failure?
        let categoryHint: @Sendable (_ parent: String, _ file: String) -> String?
    }

    let database: AppDatabase
    let source: Source

    init(database: AppDatabase, source: Source) {
        self.database = database
        self.source = source
    }

    /// Scans a folder and imports what it finds, leaving subtitles to
    /// `importSubtitles` so the works show up, and a scan cut short is
    /// reported, without waiting a request per subtitle. Works already in
    /// the library are skipped while scanning, so re-importing a big folder
    /// only lists the new ones and doesn't trip 115's rate limit.
    public func importFolder(_ folder: RemoteEntry, catalog: Catalog, progress: Progress? = nil) async throws -> Imported {
        let folderId = try await ensureSource(folder, catalog: catalog)
        let skip = try await database.reader.read { db in
            try Set(String.fetchAll(db, sql: "SELECT product_id FROM works"))
        }
        let scan = try await scan(folder, catalog: catalog, skip: skip, progress: progress)
        if scan.works.isEmpty, let error = scan.errors.first, scan.skippedExisting == 0 {
            throw LocalImport.Failure("扫描失败：\(error)")
        }
        let summary = try database.applyScanResult(scan, sourceFolderId: folderId, includesSubtitles: false)
        try database.markFolderScanned(folderId)
        return imported(scan, summary)
    }

    /// Incremental check of an existing source: lists only top-level folders
    /// and descends solely into new works, detects moved folders, and reports
    /// active works that disappeared without deleting them.
    public func syncSource(_ folder: ImportedFolder, progress: Progress? = nil) async throws -> Synced {
        guard let remotePath = folder.remotePath else {
            throw LocalImport.Failure("来源「\(folder.displayName)」缺少远程路径")
        }
        let root = RemoteEntry(id: remotePath, path: remotePath, name: rootName(for: folder), kind: .folder, sourceId: source.serverId)
        let skip = try await database.reader.read { db in
            try Set(String.fetchAll(db, sql: "SELECT product_id FROM works"))
        }
        let scan = try await scan(root, catalog: folder.catalog, skip: skip, progress: progress)
        if scan.works.isEmpty && scan.seenWorkPaths.isEmpty, let error = scan.errors.first {
            throw LocalImport.Failure("扫描失败：\(error)")
        }
        let summary = try database.applyScanResult(scan, sourceFolderId: folder.id, skipExisting: true, includesSubtitles: false)
        let missing = try database.reconcileSource(folder.id, seenPaths: scan.seenWorkPaths, listingIncomplete: scan.listingIncomplete)
        try database.markFolderScanned(folder.id)
        return Synced(imported: imported(scan, summary), missingWorks: missing)
    }

    /// Rescans one work's own folder, reviving it if removed. Throws
    /// `RescanError.workFolderMissing` if the folder is gone or empty.
    public func reimportWork(_ work: Work) async throws -> ImportSummary {
        let entry = RemoteEntry(id: work.localFolderPath, path: work.localFolderPath, name: work.productId, kind: .folder, sourceId: source.serverId)
        var errors: [String] = []
        let scanned = try await buildWork(entry, work.productId, &errors, treatRootMissingAsError: true)
        if scanned.incomplete { throw LocalImport.Failure("扫描未完成：\(work.productId)") }
        if scanned.files.isEmpty { throw RescanError.workFolderMissing(work.productId) }
        let scan = ScanResult(rootPath: entry.path, works: [scanned], unrecognizedDirs: [], errors: errors)
        let summary = try database.applyScanResult(scan, sourceFolderId: work.importedFolderId, reviveTombstoned: true, includesSubtitles: false)
        try await importSubtitles(imported(scan, summary))
        return summary
    }

    /// Rescans `works` sequentially with cooperative cancellation so a user
    /// pause or a cloud rate-limit block leaves the remaining works resumable.
    public func rescanWorks(
        _ works: [Work],
        of folder: ImportedFolder,
        onProgress: @Sendable (Int, Int, String) -> Void
    ) async -> BatchRescanResult {
        var result = BatchRescanResult()
        for (index, work) in works.enumerated() {
            if Task.isCancelled {
                result.cancelled = true
                return result
            }
            onProgress(index, works.count, work.productId)
            do {
                _ = try await reimportWork(work)
                result.updated += 1
                result.processed += 1
            } catch RescanError.workFolderMissing {
                result.missingWorks.append(work)
                result.processed += 1
            } catch is CancellationError {
                result.cancelled = true
                return result
            } catch {
                if Task.isCancelled {
                    result.cancelled = true
                    return result
                }
                if let failure = source.failure(error), failure == .auth || failure == .unavailable {
                    result.interruptedError = error
                    return result
                }
                result.failedIds.append(work.productId)
                result.processed += 1
                DiagnosticLog.shared.write(source.type, "batch_rescan_failed", ["productId": work.productId, "error": "\(error)"])
            }
        }
        try? database.markFolderScanned(folder.id)
        return result
    }

    // MARK: - Scanning

    /// Same layout rules as a local folder: the folder itself, its children or
    /// grandchildren carry the work id.
    func scan(_ root: RemoteEntry, catalog: Catalog, skip: Set<String>, progress: Progress?) async throws -> ScanResult {
        var works: [ScannedWork] = []
        var unrecognized: [String] = []
        var errors: [String] = []
        var skipped = 0
        var seenWorkPaths: [String: String] = [:]
        var listingIncomplete = false

        func add(_ dir: RemoteEntry, _ id: String) async throws {
            seenWorkPaths[id] = dir.path
            if skip.contains(id) {
                skipped += 1
                return
            }
            progress?(works.count, id)
            works.append(try await buildWork(dir, id, &errors))
        }

        if let id = catalog.extractId(root.name) {
            try await add(root, id)
        } else {
            let top: [RemoteEntry]
            do {
                top = try await source.list(root.path)
            } catch where source.failure(error) == .auth || source.failure(error) == .unavailable {
                throw error
            } catch {
                return ScanResult(
                    rootPath: root.path, works: [], unrecognizedDirs: [],
                    errors: ["\(root.path): \(error.localizedDescription)"], listingIncomplete: true
                )
            }
            for child in top where child.isFolder {
                if let id = catalog.extractId(child.name) {
                    try await add(child, id)
                    continue
                }
                var found = false
                do {
                    for grandchild in try await source.list(child.path) where grandchild.isFolder {
                        if let id = catalog.extractId(grandchild.name) {
                            found = true
                            try await add(grandchild, id)
                        }
                    }
                } catch where source.failure(error) == .auth || source.failure(error) == .unavailable {
                    throw error
                } catch {
                    listingIncomplete = true
                    errors.append("\(child.path): \(error.localizedDescription)")
                }
                if !found { unrecognized.append(child.path) }
            }
        }
        return ScanResult(
            rootPath: root.path, works: works, unrecognizedDirs: unrecognized, errors: errors,
            skippedExisting: skipped, seenWorkPaths: seenWorkPaths, listingIncomplete: listingIncomplete
        )
    }

    /// A listing that fails midway (often 115 throttling a sub-folder) marks
    /// the work incomplete so its existing snapshot is left alone.
    private func buildWork(
        _ dir: RemoteEntry, _ productId: String, _ errors: inout [String], treatRootMissingAsError: Bool = false
    ) async throws -> ScannedWork {
        var files: [ScannedFile] = []
        var incomplete = false
        var pending: [(entry: RemoteEntry, prefix: String)] = [(dir, "")]
        while !pending.isEmpty {
            let (folder, prefix) = pending.removeFirst()
            let entries: [RemoteEntry]
            do {
                entries = try await source.list(folder.path)
            } catch where source.failure(error) == .auth {
                throw error
            } catch where treatRootMissingAsError && prefix.isEmpty && source.failure(error) == .notFound {
                throw RescanError.workFolderMissing(productId)
            } catch where treatRootMissingAsError && source.failure(error) == .unavailable {
                throw error
            } catch {
                errors.append("\(folder.path): \(error.localizedDescription)")
                incomplete = true
                continue
            }
            for entry in entries {
                let relative = prefix.isEmpty ? entry.name : "\(prefix)/\(entry.name)"
                if entry.isFolder {
                    pending.append((entry, relative))
                    continue
                }
                let parent = prefix.isEmpty ? dir.name : String(prefix.split(separator: "/").last!)
                files.append(ScannedFile(
                    path: entry.pickcode ?? entry.path, relativePath: relative, fileName: entry.name, sizeBytes: entry.size ?? 0,
                    parentDirName: parent, categoryHint: source.categoryHint(parent, entry.name)
                ))
            }
        }
        return ScannedWork(productId: productId, rootPath: dir.path, files: files, incomplete: incomplete)
    }

    private func rootName(for folder: ImportedFolder) -> String {
        let prefix = "\(source.name) / "
        return folder.displayName.hasPrefix(prefix) ? String(folder.displayName.dropFirst(prefix.count)) : folder.displayName
    }

    // MARK: - Subtitles and source

    private func imported(_ scan: ScanResult, _ summary: ImportSummary) -> Imported {
        let subtitles = scan.works.filter { summary.workIds.contains($0.productId) }.flatMap { $0.files(.subtitle) }
            .filter { SubtitleParser.supports(FileKind.ext($0.fileName)) }
        return Imported(summary: summary, scan: scan, subtitles: subtitles)
    }

    /// Downloads and writes the subtitles of imported works, returning how
    /// many came down; `progress` gets (done, total). A subtitle that fails
    /// to download is skipped; a failed login or a block aborts before
    /// anything is written, since every later request would fail the same
    /// way, and the works keep the subtitles they had.
    @discardableResult
    public func importSubtitles(_ imported: Imported, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Int {
        var downloaded: [String: Data] = [:]
        for (index, subtitle) in imported.subtitles.enumerated() {
            progress?(index, imported.subtitles.count)
            do {
                downloaded[subtitle.path] = try await source.download(subtitle.path)
            } catch where source.failure(error) != nil {
                throw error
            } catch {
                DiagnosticLog.shared.write(source.type, "subtitle_download_failed", ["file": subtitle.fileName, "error": "\(error)"])
            }
        }
        try database.applySubtitles(imported.scan, to: imported.summary.workIds, downloaded: downloaded)
        return downloaded.count
    }

    /// Re-importing a folder already a source takes the catalog picked now.
    private func ensureSource(_ folder: RemoteEntry, catalog: Catalog) async throws -> String {
        let name = folder.path == source.rootPath ? source.name : "\(source.name) / \(folder.name)"
        let now = Date.now
        return try await database.writer.write { [source] db in
            if var existing = try ImportedFolder.filter(
                Column("type") == source.type && Column("server_id") == source.serverId && Column("remote_path") == folder.path
            ).fetchOne(db) {
                existing.displayName = name
                existing.catalog = catalog
                existing.updatedAt = now
                try existing.update(db)
                return existing.id
            }
            let folder = ImportedFolder(
                id: UUID().uuidString.lowercased(), displayName: name, bookmarkBase64: "", type: source.type,
                serverId: source.serverId, remotePath: folder.path, catalog: catalog, createdAt: now, updatedAt: now
            )
            try folder.insert(db)
            return folder.id
        }
    }
}
