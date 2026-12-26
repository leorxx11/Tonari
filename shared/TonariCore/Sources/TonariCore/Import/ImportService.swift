import CryptoKit
import Foundation
import GRDB

public enum RescanError: LocalizedError, Equatable {
    case workFolderMissing(String)

    public var errorDescription: String? {
        switch self {
        case .workFolderMissing(let productId): "未在原始位置找到 \(productId) 的文件夹或文件"
        }
    }
}

/// Outcome of rescanning a source's works in order; `processed` lets the caller
/// resume from the remaining slice after a pause or a cloud rate-limit block.
public struct BatchRescanResult: Sendable {
    public var processed = 0
    public var updated = 0
    public var missingWorks: [Work] = []
    public var failedIds: [String] = []
    public var cancelled = false
    public var interruptedError: (any Error)?

    public init() {}
}

public struct ImportSummary: Sendable {
    public var worksInserted = 0
    public var worksUpdated = 0
    public var tracksTotal = 0
    public var videosTotal = 0
    public var workIds: Set<String> = []
    /// Skipped because their scan was incomplete; the user can retry later.
    public var incompleteWorks: [String] = []
    /// Already in the library and left untouched (`skipExisting`).
    public var worksSkipped = 0

    /// What the works hold, audio tracks and videos, whichever there are:
    /// a FANZA work has videos only.
    public var contentText: String {
        [tracksTotal > 0 ? "\(tracksTotal) 个音轨" : nil, videosTotal > 0 ? "\(videosTotal) 个视频" : nil]
            .compactMap(\.self).joined(separator: "、")
    }

    public var resultText: String {
        let content = contentText.isEmpty ? "" : "，共 \(contentText)"
        var text = "导入完成：新增 \(worksInserted)，已有 \(worksSkipped) 跳过\(content)。封面和元数据后台补全中。"
        if !incompleteWorks.isEmpty {
            text += "\n\(incompleteWorks.count) 个作品扫描失败已跳过，可稍后重新导入：\(incompleteWorks.joined(separator: "、"))"
        }
        return text
    }
}

extension AppDatabase {
    /// Writes a scan into the library; idempotent for the same input. A
    /// rescan adds new files, prunes vanished ones per work, and keeps each
    /// track's position and play count.
    ///
    /// - `reviveTombstoned`: an explicit single-work reimport brings back a
    ///   removed work; a folder import never does.
    /// - `skipExisting`: leave works already in the library untouched.
    /// - `includesSubtitles`: false leaves subtitles to `applySubtitles`, for
    ///   remote sources that download them once the works are in.
    public func applyScanResult(
        _ scan: ScanResult,
        sourceFolderId: String?,
        reviveTombstoned: Bool = false,
        skipExisting: Bool = false,
        includesSubtitles: Bool = true
    ) throws -> ImportSummary {
        var summary = ImportSummary()
        let skip: Set<String> = skipExisting ? try activeWorkIds(among: scan.works.map(\.productId)) : []
        summary.worksSkipped = skip.count + scan.skippedExisting
        // File IO outside the write transaction.
        let subtitles = includesSubtitles
            ? scan.works.filter { !skip.contains($0.productId) && !$0.incomplete }.flatMap { Self.readSubtitles($0, remote: nil) }
            : []
        let now = Date.now

        try writer.write { db in
            for scanned in scan.works {
                if scanned.incomplete {
                    summary.incompleteWorks.append(scanned.productId)
                    continue
                }
                if skip.contains(scanned.productId) { continue }
                let id = scanned.productId
                let existing = try Work.fetchOne(db, key: id)
                if let existing, existing.isRemoved, !reviveTombstoned { continue }
                summary.workIds.insert(id)

                if existing == nil {
                    try Work.shell(id, folderPath: scanned.rootPath, folderId: sourceFolderId, at: now).insert(db)
                    summary.worksInserted += 1
                } else {
                    try db.execute(sql: """
                        UPDATE works SET local_folder_path = ?, updated_at = ?, imported_folder_id = ?, needs_rescan = 0,
                        is_removed = CASE WHEN ? THEN 0 ELSE is_removed END WHERE product_id = ?
                        """, arguments: [scanned.rootPath, now.unixSeconds, sourceFolderId, reviveTombstoned, id])
                    summary.worksUpdated += 1
                }

                let existingTracks = try Track.filter(Column("work_id") == id).fetchAll(db)
                let existingById = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.id, $0) })
                let existingByFilePath = Dictionary(existingTracks.map { ($0.filePath, $0) }, uniquingKeysWith: { first, _ in first })
                let scannedAudios = scanned.files(.audio)
                let incomingIds = Set(scannedAudios.map { Self.fileId(id, $0.relativePath) })
                var trackIds: [String] = []
                var renamedTrackIds: [String: String] = [:]

                for audio in scannedAudios {
                    let trackId = Self.fileId(id, audio.relativePath)
                    trackIds.append(trackId)
                    let title = (audio.fileName as NSString).deletingPathExtension
                    let hint = audio.categoryHint
                    if existingById[trackId] != nil {
                        try db.execute(sql: """
                            UPDATE tracks SET file_path = ?, relative_path = ?, file_name = ?, file_format = ?,
                            file_size_bytes = ?, parent_dir_name = ?, title = ?, category_hint = ?, updated_at = ? WHERE id = ?
                            """, arguments: [audio.path, audio.relativePath, audio.fileName, FileKind.ext(audio.fileName),
                                             audio.sizeBytes, audio.parentDirName, title, hint, now.unixSeconds, trackId])
                    } else if let prior = existingByFilePath[audio.path], !incomingIds.contains(prior.id) {
                        // Remote sources key `file_path` by a stable handle (115 pickcode,
                        // Drive file id, Baidu fs_id); renaming or moving the file keeps
                        // playback progress and drops `titleZh` only when the title changed.
                        renamedTrackIds[prior.id] = trackId
                        try Track(
                            id: trackId, workId: id, filePath: audio.path, relativePath: audio.relativePath,
                            fileName: audio.fileName, fileFormat: FileKind.ext(audio.fileName), fileSizeBytes: audio.sizeBytes,
                            durationMs: prior.durationMs, sampleRate: prior.sampleRate, bitRate: prior.bitRate,
                            categoryHint: hint, userCategory: prior.userCategory, parentDirName: audio.parentDirName,
                            trackNumber: prior.trackNumber, title: title,
                            alternateQualityPathsJson: prior.alternateQualityPathsJson,
                            lastPositionMs: prior.lastPositionMs, playCount: prior.playCount,
                            createdAt: prior.createdAt, updatedAt: now,
                            titleZh: prior.title == title ? prior.titleZh : nil
                        ).insert(db)
                    } else {
                        try Track(
                            id: trackId, workId: id, filePath: audio.path, relativePath: audio.relativePath,
                            fileName: audio.fileName, fileFormat: FileKind.ext(audio.fileName), fileSizeBytes: audio.sizeBytes,
                            durationMs: 0, sampleRate: nil, bitRate: nil, categoryHint: hint, userCategory: nil,
                            parentDirName: audio.parentDirName, trackNumber: nil, title: title,
                            alternateQualityPathsJson: [:], lastPositionMs: 0, playCount: 0,
                            createdAt: now, updatedAt: now, titleZh: nil
                        ).insert(db)
                    }
                    summary.tracksTotal += 1
                }
                summary.videosTotal += scanned.files(.video).count
                if let lastTrackId = existing?.lastPlayedTrackId, let mapped = renamedTrackIds[lastTrackId] {
                    try db.execute(
                        sql: "UPDATE works SET last_played_track_id = ? WHERE product_id = ?",
                        arguments: [mapped, id]
                    )
                }
                for (oldId, newId) in renamedTrackIds {
                    if var subtitle = try Subtitle.fetchOne(db, key: oldId) {
                        try Subtitle.deleteOne(db, key: oldId)
                        subtitle.id = newId
                        subtitle.trackId = newId
                        try subtitle.save(db)
                    }
                }
                let removedTrackIds = existingTracks.map(\.id).filter { !incomingIds.contains($0) }
                if !removedTrackIds.isEmpty {
                    try Subtitle.filter(removedTrackIds.contains(Column("track_id"))).deleteAll(db)
                    try Track.filter(keys: removedTrackIds).deleteAll(db)
                }

                if includesSubtitles {
                    try Self.writeSubtitles(db, subtitles.filter { $0.workId == id }, workId: id, trackIds: trackIds, at: now)
                }

                // Everything that isn't audio, so the folder tree can be drawn.
                var fileIds: [String] = []
                for file in scanned.files where file.kind != .audio {
                    let fileId = Self.fileId(id, file.relativePath)
                    fileIds.append(fileId)
                    if try WorkFile.exists(db, key: fileId) {
                        try db.execute(sql: """
                            UPDATE work_files SET file_path = ?, file_name = ?, file_kind = ?, file_size_bytes = ?, updated_at = ?
                            WHERE id = ?
                            """, arguments: [file.path, file.fileName, file.kind.rawValue, file.sizeBytes, now.unixSeconds, fileId])
                    } else {
                        try WorkFile(
                            id: fileId, workId: id, filePath: file.path, relativePath: file.relativePath,
                            fileName: file.fileName, fileKind: file.kind.rawValue, fileSizeBytes: file.sizeBytes,
                            createdAt: now, updatedAt: now
                        ).insert(db)
                    }
                }
                try WorkFile.filter(Column("work_id") == id && !fileIds.contains(Column("id"))).deleteAll(db)
            }
        }
        return summary
    }

    /// Writes the subtitles of works applied with `includesSubtitles: false`,
    /// from the bytes downloaded since, keyed by file path.
    public func applySubtitles(_ scan: ScanResult, to workIds: Set<String>, downloaded: [String: Data]) throws {
        let works = scan.works.filter { workIds.contains($0.productId) }
        let subtitles = works.flatMap { Self.readSubtitles($0, remote: downloaded) }
        let now = Date.now
        try writer.write { db in
            for work in works {
                let id = work.productId
                let trackIds = work.files(.audio).map { Self.fileId(id, $0.relativePath) }
                try Self.writeSubtitles(db, subtitles.filter { $0.workId == id }, workId: id, trackIds: trackIds, at: now)
            }
        }
    }

    /// A subtitle row shares its track's id; upserting keeps the user's time
    /// offset and any translation.
    private static func writeSubtitles(_ db: Database, _ subtitles: [ParsedSubtitle], workId: String, trackIds: [String], at now: Date) throws {
        var subtitleIds: [String] = []
        for parsed in subtitles {
            let trackId = fileId(workId, parsed.audioRelativePath)
            guard trackIds.contains(trackId) else { continue }
            subtitleIds.append(trackId)
            if var row = try Subtitle.fetchOne(db, key: trackId) {
                row.filePath = parsed.path
                row.fileFormat = parsed.format
                row.fileHash = parsed.hash
                row.originalLinesJson = parsed.lines
                row.updatedAt = now
                try row.update(db)
            } else {
                try Subtitle(
                    id: trackId, trackId: trackId, filePath: parsed.path, fileFormat: parsed.format,
                    fileHash: parsed.hash, timeOffsetMs: 0, originalLinesJson: parsed.lines,
                    translatedLinesJson: nil, translatedAt: nil, translatedByModel: nil,
                    createdAt: now, updatedAt: now
                ).insert(db)
            }
        }
        try Subtitle.filter(trackIds.contains(Column("track_id")) && !subtitleIds.contains(Column("id"))).deleteAll(db)
    }

    /// Non-removed works among `ids`.
    public func activeWorkIds(among ids: [String]) throws -> Set<String> {
        try reader.read { db in
            try Set(String.fetchAll(db, Work.filter(keys: ids).filter(Column("is_removed") == false).select(Column("product_id"))))
        }
    }

    /// Updates `local_folder_path` for active works of `sourceFolderId` whose
    /// folder moved or was renamed within the source, and returns works that
    /// disappeared from `seenPaths` (empty when `listingIncomplete` is true).
    func reconcileSource(_ sourceFolderId: String, seenPaths: [String: String], listingIncomplete: Bool) throws -> [Work] {
        let active = try reader.read { db in
            try Work.filter(Column("imported_folder_id") == sourceFolderId && Column("is_removed") == false)
                .order(Column("product_id"))
                .fetchAll(db)
        }
        let moved = active.compactMap { work -> (String, String)? in
            guard let path = seenPaths[work.productId], path != work.localFolderPath else { return nil }
            return (work.productId, path)
        }
        if !moved.isEmpty {
            let now = Date.now.unixSeconds
            try writer.write { db in
                for (id, path) in moved {
                    try db.execute(
                        sql: "UPDATE works SET local_folder_path = ?, updated_at = ? WHERE product_id = ?",
                        arguments: [path, now, id]
                    )
                }
            }
        }
        guard !listingIncomplete else { return [] }
        return active.filter { seenPaths[$0.productId] == nil }
    }

    /// Stable across rescans for the same logical file.
    static func fileId(_ workId: String, _ relativePath: String) -> String {
        "\(workId)|\(relativePath.lowercased())"
    }

    private struct ParsedSubtitle {
        let workId: String
        let audioRelativePath: String
        let path: String
        let format: String
        let hash: String
        let lines: [Subtitle.Line]
    }

    /// Subtitles matched to audio in the same folder, named either
    /// `track.wav.vtt` (DLsite style) or `track.srt` (shared stem). An ass /
    /// ssa only goes to audio without a plain one, so supporting them never
    /// swaps out a subtitle a track already has, nor its translation.
    private static func readSubtitles(_ work: ScannedWork, remote: [String: Data]?) -> [ParsedSubtitle] {
        let audios = work.files(.audio)
        func dir(_ relativePath: String) -> String { (relativePath as NSString).deletingLastPathComponent }
        let parsed: [ParsedSubtitle] = work.files(.subtitle).compactMap { subtitle in
            let format = FileKind.ext(subtitle.fileName)
            guard SubtitleParser.supports(format) else { return nil }
            let stem = (subtitle.fileName as NSString).deletingPathExtension
            guard let audio = audios.first(where: {
                dir($0.relativePath) == dir(subtitle.relativePath)
                    && ($0.fileName == stem || ($0.fileName as NSString).deletingPathExtension == stem)
            }) else { return nil }
            let data: Data
            if let remote {
                guard let downloaded = remote[subtitle.path] else { return nil }
                data = downloaded
            } else {
                do {
                    data = try Data(contentsOf: URL(filePath: subtitle.path))
                } catch {
                    DiagnosticLog.shared.write("import", "subtitle_unreadable", ["path": subtitle.path, "error": "\(error)"])
                    return nil
                }
            }
            let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
            let lines = SubtitleParser.parse(String(decoding: body, as: UTF8.self), format: format)
            guard !lines.isEmpty else { return nil }
            return ParsedSubtitle(
                workId: work.productId, audioRelativePath: audio.relativePath, path: subtitle.path, format: format,
                hash: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), lines: lines
            )
        }
        let plain = Set(parsed.filter { !SubtitleParser.isStyled($0.format) }.map(\.audioRelativePath))
        return parsed.filter { !SubtitleParser.isStyled($0.format) || !plain.contains($0.audioRelativePath) }
    }
}

extension Work {
    /// A freshly imported work before its metadata is fetched.
    static func shell(_ productId: String, folderPath: String, folderId: String?, at now: Date) -> Work {
        Work(
            productId: productId, title: productId, titleRomaji: nil, translatedTitle: nil, originalProductId: nil,
            circleId: nil, circleName: nil, releaseDate: nil, voiceActors: [], illustrators: [], scenarioWriters: [],
            musicians: [], ageRating: nil, workType: nil, workTypeName: nil, fileFormats: [], genresJson: [],
            fileSize: nil, seriesId: nil, seriesName: nil, descriptionHtml: nil, titleZh: nil, descriptionHtmlZh: nil,
            mainImageUrl: nil, sampleImageUrls: [], mainImageLocalPath: nil, sampleImageLocalPaths: [],
            descriptionImageLocalPaths: [], officialPrice: nil, currentPrice: nil, discountRate: nil, rating: nil,
            ratingCount: nil, dlCount: nil, wishlistCount: nil, reviewCount: nil, rankDay: nil, rankWeek: nil,
            rankMonth: nil, supportedLanguages: [], scrapedAt: nil, localImportedAt: now, localFolderPath: folderPath,
            importedFolderId: folderId, lastPlayedAt: nil, lastPlayedTrackId: nil, isFavorite: false, isRemoved: false,
            needsRescan: false, userRating: nil, userTags: [], notes: nil, createdAt: now, updatedAt: now,
            fanzaContentId: nil, fanzaDetail: nil
        )
    }
}
