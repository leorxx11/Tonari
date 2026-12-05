import Foundation
import GRDB

/// A video the player can open, wherever it came from: a 115, WebDAV,
/// Google Drive or Baidu file (browsed, in the library or in the history) or one
/// imported from Files. Ids match the Flutter build, so history, library rows
/// and covers line up.
public struct PlayableVideo: Sendable, Hashable, Identifiable {
    public static let localSourceId = "video_import"
    public static let localSourceName = "本地导入"

    public let id: String
    /// `p115`, `webdav`, `gdrive`, `baidu`, `local` (copied into Documents) or
    /// `folder` (inside a work's imported folder).
    public let sourceKind: String
    public let sourceId: String
    public let sourceName: String
    /// The 115 file id (the pickcode for one met in a work), the WebDAV
    /// server path, the Drive file id, the Baidu fs_id, a path relative to
    /// Documents for imports, or the absolute path inside a folder.
    public let path: String
    public let fileName: String
    public let pickcode: String?
    public let size: Int?

    public var title: String { PlaybackStore.fileTitle(fileName) }
    public var isLocal: Bool { sourceKind == "local" }
    public var isP115: Bool { sourceKind == "p115" }
    public var isWebdav: Bool { sourceKind == "webdav" }
    public var isInFolder: Bool { sourceKind == "folder" }
    /// Nil for a video on the device.
    public var remoteKind: RemoteKind? { RemoteKind(rawValue: sourceKind) }

    public init(remote entry: RemoteEntry, sourceName: String) {
        id = PlaybackStore.historyId(entry)
        sourceKind = entry.remoteKind.rawValue
        sourceId = entry.sourceId
        self.sourceName = sourceName
        path = entry.path
        fileName = entry.name
        pickcode = entry.pickcode
        size = entry.size
    }

    /// A video in a work imported from 115, where only its pickcode is
    /// kept; the id matches the same file browsed on 115.
    public init(p115Pickcode pickcode: String, fileName: String, size: Int?) {
        id = "p115:\(pickcode)"
        sourceKind = "p115"
        sourceId = P115Client.sourceId
        sourceName = P115Client.sourceName
        path = pickcode
        self.fileName = fileName
        self.pickcode = pickcode
        self.size = size
    }

    /// A video in a work imported from WebDAV; the id matches the same file
    /// browsed on the server.
    public init(webdav folder: ImportedFolder, path: String, fileName: String, size: Int?) {
        id = "webdav:\(folder.serverId!):\(path)"
        sourceKind = "webdav"
        sourceId = folder.serverId!
        sourceName = folder.displayName
        self.path = path
        self.fileName = fileName
        pickcode = nil
        self.size = size
    }

    /// A video in a work imported from Google Drive; the id matches the same
    /// file browsed on Drive.
    public init(gdriveFileId fileId: String, fileName: String, size: Int?) {
        id = "gdrive:\(fileId)"
        sourceKind = RemoteKind.gdrive.rawValue
        sourceId = GDriveClient.sourceId
        sourceName = GDriveClient.sourceName
        path = fileId
        self.fileName = fileName
        pickcode = nil
        self.size = size
    }

    /// A video in a work imported from Baidu; the id matches the same file
    /// browsed on Baidu.
    public init(baiduFsId fsId: String, fileName: String, size: Int?) {
        id = "baidu:\(fsId)"
        sourceKind = RemoteKind.baidu.rawValue
        sourceId = BaiduClient.sourceId
        sourceName = BaiduClient.sourceName
        path = fsId
        self.fileName = fileName
        pickcode = nil
        self.size = size
    }

    /// A video inside a work's imported folder, played where it lies.
    public init(folder: ImportedFolder, filePath: String, fileName: String, size: Int?) {
        id = "folder:\(folder.id):\(filePath)"
        sourceKind = "folder"
        sourceId = folder.id
        sourceName = folder.displayName
        path = filePath
        self.fileName = fileName
        pickcode = nil
        self.size = size
    }

    /// A video kept in a work, reached the way its source stores files:
    /// 115 by pickcode, WebDAV by server path, Google Drive by file id,
    /// Baidu by fs_id, a local folder in place.
    public init?(file: WorkFile, source: ImportedFolder?) {
        switch source?.type {
        case "p115": self.init(p115Pickcode: file.filePath, fileName: file.fileName, size: file.fileSizeBytes)
        case "webdav": self.init(webdav: source!, path: file.filePath, fileName: file.fileName, size: file.fileSizeBytes)
        case "gdrive": self.init(gdriveFileId: file.filePath, fileName: file.fileName, size: file.fileSizeBytes)
        case "baidu": self.init(baiduFsId: file.filePath, fileName: file.fileName, size: file.fileSizeBytes)
        case "local": self.init(folder: source!, filePath: file.filePath, fileName: file.fileName, size: file.fileSizeBytes)
        default: return nil
        }
    }

    /// A file copied into Documents by the import.
    public init(localPath: String, fileName: String, size: Int?) {
        id = "local:\(Self.localSourceId):\(localPath)"
        sourceKind = "local"
        sourceId = Self.localSourceId
        sourceName = Self.localSourceName
        path = localPath
        self.fileName = fileName
        pickcode = nil
        self.size = size
    }

    public init(_ item: VideoItem) {
        id = item.id
        sourceKind = item.sourceKind
        sourceId = item.sourceId
        sourceName = item.sourceName
        path = item.path
        fileName = item.fileName
        pickcode = item.pickcode
        size = item.size
    }

    /// The video a history entry played, when it is one this build can open.
    public init?(history entry: PlayHistoryEntry) {
        guard entry.kind == "video", let sourceKind = entry.sourceKind, ["p115", "webdav", "gdrive", "baidu", "local", "folder"].contains(sourceKind),
              let sourceId = entry.sourceId, let path = entry.path, let fileName = entry.fileName
        else { return nil }
        id = entry.id
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        sourceName = entry.sourceName ?? (sourceKind == "local" ? Self.localSourceName : P115Client.sourceName)
        self.path = path
        self.fileName = fileName
        pickcode = entry.pickcode
        size = entry.size
    }
}

/// A video partly watched, for 继续观看.
public struct VideoProgress: Sendable, Identifiable {
    public let video: PlayableVideo
    public let positionMs: Int
    public let durationMs: Int
    public let playedAt: Date
    public var id: String { video.id }
}

extension AppDatabase {
    public func addVideo(_ video: PlayableVideo, at date: Date = .now) throws {
        try writer.write { db in
            try VideoItem(
                id: video.id, sourceKind: video.sourceKind, sourceId: video.sourceId, sourceName: video.sourceName,
                path: video.path, fileName: video.fileName, pickcode: video.pickcode, size: video.size,
                customTitle: nil, coverPath: nil, isFavorite: false, addedAt: date, lastPlayedAt: nil
            ).insert(db, onConflict: .ignore)
        }
    }

    /// Leaves groups too; history keeps its own entry.
    public func removeVideo(_ id: String) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM collection_videos WHERE video_id = ?", arguments: [id])
            _ = try VideoItem.deleteOne(db, key: id)
        }
    }

    /// Nil or blank goes back to the file name.
    public func renameVideo(_ id: String, to title: String?) throws {
        let title = title.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        try writer.write { db in
            try db.execute(sql: "UPDATE video_items SET custom_title = ? WHERE id = ?", arguments: [title, id])
        }
    }

    public func setVideoCover(_ id: String, path: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE video_items SET cover_path = ? WHERE id = ?", arguments: [path, id])
        }
    }

    public func setMembership(video videoId: String, collection collectionId: String, member: Bool) throws {
        try writer.write { db in
            if member {
                try CollectionVideo(collectionId: collectionId, videoId: videoId, addedAt: .now).insert(db, onConflict: .ignore)
            } else {
                try db.execute(
                    sql: "DELETE FROM collection_videos WHERE collection_id = ? AND video_id = ?",
                    arguments: [collectionId, videoId]
                )
            }
        }
    }
}

extension CollectionQueries {
    public static func collectionIds(containingVideo videoId: String, _ db: Database) throws -> Set<String> {
        try Set(String.fetchAll(db, sql: "SELECT collection_id FROM collection_videos WHERE video_id = ?", arguments: [videoId]))
    }
}
