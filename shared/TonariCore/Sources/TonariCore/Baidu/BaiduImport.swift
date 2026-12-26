import Foundation

extension RemoteImport {
    public static func baidu(_ database: AppDatabase, client: BaiduClient = .shared) -> RemoteImport {
        RemoteImport(database: database, source: .baidu(
            list: { try await client.list($0) },
            download: { try await client.download($0) }
        ))
    }
}

extension RemoteImport.Source {
    static func baidu(
        list: @escaping @Sendable (String) async throws -> [RemoteEntry],
        download: @escaping @Sendable (String) async throws -> Data
    ) -> Self {
        Self(
            type: RemoteKind.baidu.rawValue, serverId: BaiduClient.sourceId, name: BaiduClient.sourceName, rootPath: BaiduClient.rootPath,
            list: list, download: download,
            failure: { error in
                switch error as? BaiduError {
                case .notConfigured, .notLoggedIn, .authExpired: .auth
                case .unreachable: .unavailable
                case .notFound: .notFound
                default: nil
                }
            },
            categoryHint: { FolderScanner.categoryHint(parentDir: $0, fileName: $1) }
        )
    }
}
