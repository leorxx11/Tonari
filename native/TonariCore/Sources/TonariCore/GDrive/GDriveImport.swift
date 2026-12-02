import Foundation

extension RemoteImport {
    public static func gdrive(_ database: AppDatabase, client: GDriveClient = .shared) -> RemoteImport {
        RemoteImport(database: database, source: .gdrive(
            list: { try await client.list($0) },
            download: { try await client.download($0) }
        ))
    }
}

extension RemoteImport.Source {
    static func gdrive(
        list: @escaping @Sendable (String) async throws -> [RemoteEntry],
        download: @escaping @Sendable (String) async throws -> Data
    ) -> Self {
        Self(
            type: RemoteKind.gdrive.rawValue, serverId: GDriveClient.sourceId, name: GDriveClient.sourceName, rootPath: GDriveClient.rootId,
            list: list, download: download,
            failure: { error in
                switch error as? GDriveError {
                case .notLoggedIn, .authExpired: .auth
                case .unreachable: .unavailable
                default: nil
                }
            },
            categoryHint: { FolderScanner.categoryHint(parentDir: $0, fileName: $1) }
        )
    }
}
