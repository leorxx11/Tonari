import AVFoundation
import Foundation
import GRDB

/// Imports works from folders the user picked in the Files app, reaching
/// them again later through the security-scoped bookmark stored on the
/// source.
public struct LocalImport: Sendable {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        public init(_ message: String) { errorDescription = message }
    }

    let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    /// Records a picked folder as a source of `catalog` works. Re-picking a
    /// folder already imported refreshes its bookmark and catalog instead of
    /// adding a duplicate, which is also how a restored source regains access.
    public func addFolder(_ url: URL, catalog: Catalog) throws -> ImportedFolder {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData().base64EncodedString()
        let path = url.resolvingSymlinksInPath().path
        let now = Date.now
        return try database.writer.write { db in
            let existing = try ImportedFolder.filter(Column("type") == "local" && Column("remote_path") == path).fetchOne(db)
            var folder = existing ?? ImportedFolder(
                id: UUID().uuidString.lowercased(), displayName: url.lastPathComponent, bookmarkBase64: bookmark,
                type: "local", serverId: nil, remotePath: path, catalog: catalog, createdAt: now, updatedAt: now
            )
            folder.displayName = url.lastPathComponent
            folder.bookmarkBase64 = bookmark
            folder.catalog = catalog
            folder.updatedAt = now
            try folder.save(db)
            return folder
        }
    }

    public struct Synced: Sendable {
        public let summary: ImportSummary
        public let missingWorks: [Work]
    }

    /// Scans a whole source. New works only unless `skipExisting` is false.
    public func importFolder(_ folder: ImportedFolder, skipExisting: Bool = true) async throws -> ImportSummary {
        try await withAccess(folder) { root in
            let scan = FolderScanner.scan(root, catalog: folder.catalog)
            // A listing that fails at the root means the folder isn't readable
            // (typically a bookmark restored from another app), not that it
            // holds no works.
            if scan.works.isEmpty, let error = scan.errors.first {
                throw Failure("「\(folder.displayName)」无法读取，请从媒体库重新导入这个文件夹以重新授权（\(error)）")
            }
            let summary = try database.applyScanResult(scan, sourceFolderId: folder.id, skipExisting: skipExisting)
            try database.markFolderScanned(folder.id)
            await probeDurations(of: summary.workIds)
            return summary
        }
    }

    /// Incremental check of a local source: skips files inside existing works,
    /// imports new works, updates moved folder paths, and reports disappeared works.
    public func syncSource(_ folder: ImportedFolder) async throws -> Synced {
        try await withAccess(folder) { root in
            let skip = try await database.reader.read { db in
                try Set(String.fetchAll(db, sql: "SELECT product_id FROM works"))
            }
            let scan = FolderScanner.scan(root, catalog: folder.catalog, skip: skip)
            if scan.works.isEmpty && scan.seenWorkPaths.isEmpty, let error = scan.errors.first {
                throw Failure("「\(folder.displayName)」无法读取，请从媒体库重新导入这个文件夹以重新授权（\(error)）")
            }
            let summary = try database.applyScanResult(scan, sourceFolderId: folder.id, skipExisting: true)
            let missing = try database.reconcileSource(folder.id, seenPaths: scan.seenWorkPaths, listingIncomplete: scan.listingIncomplete)
            try database.markFolderScanned(folder.id)
            await probeDurations(of: summary.workIds)
            return Synced(summary: summary, missingWorks: missing)
        }
    }

    /// Rescans one work in place, reviving it if it was removed. Throws
    /// `RescanError.workFolderMissing` if the work folder is no longer present.
    public func reimportWork(_ work: Work, from folder: ImportedFolder) async throws -> ImportSummary {
        try await withAccess(folder) { root in
            let scan = FolderScanner.scan(root, catalog: folder.catalog, only: work.productId)
            if scan.works.isEmpty && scan.seenWorkPaths.isEmpty, let error = scan.errors.first {
                throw Failure("「\(folder.displayName)」无法读取，请从媒体库重新导入这个文件夹以重新授权（\(error)）")
            }
            guard let scanned = scan.works.first else { throw RescanError.workFolderMissing(work.productId) }
            if scanned.incomplete { throw Failure("扫描未完成：\(work.productId)") }
            if scanned.files.isEmpty { throw RescanError.workFolderMissing(work.productId) }
            let summary = try database.applyScanResult(scan, sourceFolderId: folder.id, reviveTombstoned: true)
            await probeDurations(of: summary.workIds)
            return summary
        }
    }

    /// Rescans `works` sequentially while holding one security-scoped access
    /// to `folder`, stopping cooperatively if cancelled.
    public func rescanWorks(
        _ works: [Work],
        in folder: ImportedFolder,
        onProgress: @Sendable (Int, Int, String) -> Void
    ) async throws -> BatchRescanResult {
        try await withAccess(folder) { root in
            var result = BatchRescanResult()
            for (index, work) in works.enumerated() {
                if Task.isCancelled {
                    result.cancelled = true
                    return result
                }
                onProgress(index, works.count, work.productId)
                let scan = FolderScanner.scan(root, catalog: folder.catalog, only: work.productId)
                guard let scanned = scan.works.first, !scanned.files.isEmpty else {
                    result.missingWorks.append(work)
                    result.processed += 1
                    continue
                }
                if scanned.incomplete {
                    result.failedIds.append(work.productId)
                    result.processed += 1
                    continue
                }
                do {
                    let summary = try database.applyScanResult(scan, sourceFolderId: folder.id, reviveTombstoned: true)
                    await probeDurations(of: summary.workIds)
                    result.updated += 1
                    result.processed += 1
                } catch {
                    result.failedIds.append(work.productId)
                    result.processed += 1
                    DiagnosticLog.shared.write("import", "batch_rescan_failed", ["productId": work.productId, "error": "\(error)"])
                }
            }
            try database.markFolderScanned(folder.id)
            return result
        }
    }

    /// Drops a source that yielded no works, e.g. a folder picked by mistake.
    public func removeIfEmpty(_ folder: ImportedFolder) throws {
        try database.writer.write { db in
            if try Work.filter(Column("imported_folder_id") == folder.id).fetchCount(db) == 0 {
                try ImportedFolder.deleteOne(db, key: folder.id)
            }
        }
    }

    private func withAccess<T>(_ folder: ImportedFolder, _ body: (URL) async throws -> T) async throws -> T {
        var stale = false
        let root: URL
        do {
            root = try URL(resolvingBookmarkData: Data(base64Encoded: folder.bookmarkBase64)!, bookmarkDataIsStale: &stale)
        } catch {
            throw Failure("「\(folder.displayName)」需要重新授权：请从媒体库重新导入这个文件夹")
        }
        // False for folders that need no scope, e.g. inside the app's container.
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }
        if stale {
            let bookmark = try root.bookmarkData().base64EncodedString()
            try await database.writer.write { db in
                try db.execute(sql: "UPDATE imported_folders SET bookmark_base64 = ?, updated_at = ? WHERE id = ?",
                               arguments: [bookmark, Date.now.unixSeconds, folder.id])
            }
        }
        return try await body(root)
    }

    /// The scanner doesn't read audio headers; fill in lengths while the
    /// folder is accessible.
    private func probeDurations(of workIds: Set<String>) async {
        let tracks = try! await database.reader.read { db in
            try Track.filter(workIds.contains(Column("work_id")) && Column("duration_ms") == 0).fetchAll(db)
        }
        for track in tracks {
            do {
                let duration = try await AVURLAsset(url: URL(filePath: track.filePath)).load(.duration)
                let ms = Int(duration.seconds * 1000)
                guard ms > 0 else { continue }
                try await database.writer.write { db in
                    try db.execute(sql: "UPDATE tracks SET duration_ms = ?, updated_at = ? WHERE id = ?",
                                   arguments: [ms, Date.now.unixSeconds, track.id])
                }
            } catch {
                DiagnosticLog.shared.write("import", "duration_probe_failed", ["path": track.filePath, "error": "\(error)"])
            }
        }
    }

    /// Launch-time pass for local works flagged `needsRescan`. Remote sources
    /// are left to the user so a cold start never hammers 115.
    public func rescanFlaggedLocalWorks() async {
        let folders = try! await database.reader.read { db in
            try ImportedFolder.fetchAll(db, sql: """
                SELECT DISTINCT f.* FROM imported_folders f JOIN works w ON w.imported_folder_id = f.id
                WHERE w.needs_rescan = 1 AND f.type = 'local'
                """)
        }
        for folder in folders {
            do {
                _ = try await importFolder(folder, skipExisting: false)
            } catch {
                DiagnosticLog.shared.write("import", "flagged_rescan_failed", ["folder": folder.displayName, "error": "\(error)"])
            }
        }
    }
}
