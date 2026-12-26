import Foundation
import TonariCore

/// The folder stack last browsed per source, as the Flutter build stored it
/// under `browse_stack_<sourceId>`: `[{id, path, name, sourceId}]`.
enum BrowseLocation {
    static let p115Root = RemoteEntry(id: "0", path: "0", name: P115Client.sourceName, kind: .folder, sourceId: P115Client.sourceId)
    static let baiduRoot = RemoteEntry(
        id: BaiduClient.rootPath, path: BaiduClient.rootPath, name: BaiduClient.sourceName, kind: .folder, sourceId: BaiduClient.sourceId
    )

    private struct Stored: Codable {
        let id: String
        let path: String
        let name: String
        let sourceId: String
    }

    static func load(_ sourceId: String) -> [RemoteEntry]? {
        guard let raw = UserDefaults.standard.string(forKey: key(sourceId)),
              let stored = try? JSONDecoder().decode([Stored].self, from: Data(raw.utf8)), !stored.isEmpty
        else { return nil }
        return stored.map { RemoteEntry(id: $0.id, path: $0.path, name: $0.name, kind: .folder, sourceId: $0.sourceId) }
    }

    /// The stack last browsed under `root`, or the root alone. One left
    /// under a WebDAV base path since edited starts over.
    static func stack(_ root: RemoteEntry) -> [RemoteEntry] {
        let stored = load(root.sourceId)
        return stored?.first?.path == root.path ? [root] + stored!.dropFirst() : [root]
    }

    /// A page per level of the stack last browsed.
    static func routes(_ root: RemoteEntry) -> [Route] {
        let stack = stack(root)
        return stack.indices.map { .remoteFolder(Array(stack.prefix($0 + 1))) }
    }

    static func save(_ stack: [RemoteEntry]) {
        let stored = stack.map { Stored(id: $0.id, path: $0.path, name: $0.name, sourceId: $0.sourceId) }
        UserDefaults.standard.set(String(decoding: try! JSONEncoder().encode(stored), as: UTF8.self), forKey: key(stack[0].sourceId))
    }

    static func forget(_ sourceId: String) {
        UserDefaults.standard.removeObject(forKey: key(sourceId))
    }

    private static func key(_ sourceId: String) -> String { "browse_stack_\(sourceId)" }
}
