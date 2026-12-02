import Foundation

/// Reaches files on any remote source: 115, Google Drive and Baidu through
/// their app-wide clients, WebDAV through the server an entry names.
public struct RemoteFiles: Sendable {
    let database: AppDatabase

    public init(_ database: AppDatabase) {
        self.database = database
    }

    public func list(_ folder: RemoteEntry) async throws -> [RemoteEntry] {
        switch folder.remoteKind {
        case .p115: try await P115Client.shared.list(folder.path)
        case .webdav: try await database.webdavClient(folder.sourceId).list(folder.path)
        case .gdrive: try await GDriveClient.shared.list(folder.path)
        case .baidu: try await BaiduClient.shared.list(folder.path)
        }
    }

    public func media(_ file: RemoteEntry) async throws -> ResolvedMedia {
        switch file.remoteKind {
        case .p115: try await P115Client.shared.resolve(pickcode: file.pickcode!)
        case .webdav: try database.webdavClient(file.sourceId).media(file.path)
        case .gdrive: try await GDriveClient.shared.media(file.path)
        case .baidu: try await BaiduClient.shared.media(file.path)
        }
    }

    public func download(_ file: RemoteEntry) async throws -> Data {
        switch file.remoteKind {
        case .p115: try await P115Client.shared.download(pickcode: file.pickcode!)
        case .webdav: try await database.webdavClient(file.sourceId).download(file.path)
        case .gdrive: try await GDriveClient.shared.download(file.path)
        case .baidu: try await BaiduClient.shared.download(file.path)
        }
    }
}

extension RemoteEntry {
    /// A file of a work imported from a remote source, by the path its row
    /// keeps: the 115 pickcode, the WebDAV server path, the Drive file id or
    /// the Baidu fs_id.
    public init(file path: String, name: String, of source: ImportedFolder) {
        let kind = source.remoteKind!
        let sourceId = switch kind {
        case .p115: P115Client.sourceId
        case .webdav: source.serverId!
        case .gdrive: GDriveClient.sourceId
        case .baidu: BaiduClient.sourceId
        }
        self.init(
            id: path, path: path, name: name, kind: .init(FileKind(fileName: name)),
            pickcode: kind == .p115 ? path : nil, sourceId: sourceId
        )
    }
}
