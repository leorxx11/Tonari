import Foundation

public enum BaiduError: LocalizedError, Equatable {
    /// A build made without the open platform keys.
    case notConfigured
    case notLoggedIn
    case authExpired
    case unreachable
    case notFound
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "这个版本没有配置百度网盘密钥"
        case .notLoggedIn: "尚未登录百度网盘"
        case .authExpired: "百度网盘登录已失效，请重新登录"
        case .unreachable: "连不上百度网盘，请检查网络"
        case .notFound: "百度网盘里找不到这个文件或文件夹"
        case .failed(let message): message
        }
    }
}

/// Baidu Netdisk through its open platform (xpan). Folders go by path, files
/// by fs_id, which survives renames and moves. The token pair lives in the
/// Keychain; the month-long access token is renewed a day before it lapses.
public actor BaiduClient {
    public static let shared = BaiduClient()
    public static let sourceId = "baidu"
    public static let sourceName = "百度网盘"
    public static let rootPath = "/"
    public static let tokenKey = "baidu_token"
    /// Baidu asks API callers for this User-Agent, and signs a download
    /// link's CDN redirect for the User-Agent that asked for it, so every
    /// request, the player's included, sends this one.
    static let userAgent = "pan.baidu.com"
    static let api = "https://pan.baidu.com/rest/2.0/xpan"
    static let quota = "https://pan.baidu.com/api/quota"
    static let pageSize = 1000
    /// A download link and its CDN redirect carry `expires=8h`.
    static let linkLifetime: TimeInterval = 8 * 3600

    private let keys: BaiduKeys
    private let keychain: KeychainStore
    private let session = BaiduClient.session()
    private var refreshing: Task<BaiduToken, Error>?

    public init(keys: BaiduKeys = .main, keychain: KeychainStore = .shared) {
        self.keys = keys
        self.keychain = keychain
    }

    public nonisolated var loginState: RemoteLoginState {
        do {
            return try keychain.string(for: Self.tokenKey) == nil ? .loggedOut : .loggedIn
        } catch {
            DiagnosticLog.shared.write("baidu", "token_unreadable", ["error": "\(error)"])
            return .unreadable("\(error)")
        }
    }

    /// A folder's entries, folders first, each group by name.
    public func list(_ dir: String) async throws -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        var start = 0
        while true {
            let json = try await call("\(Self.api)/file", [
                ("method", "list"), ("dir", dir), ("order", "name"), ("start", "\(start)"), ("limit", "\(Self.pageSize)"),
            ])
            let page = json["list"] as! [[String: Any]]
            entries += Self.entries(page)
            if page.count < Self.pageSize { break }
            start += Self.pageSize
        }
        return RemoteSort.name.sorted(entries, ascending: true)
    }

    /// The CDN link a file's download link redirects to, looked up here so
    /// the players get a direct link and only need to send the User-Agent.
    public func media(_ fsId: String) async throws -> ResolvedMedia {
        let json = try await call("\(Self.api)/multimedia", [("method", "filemetas"), ("fsids", "[\(fsId)]"), ("dlink", "1")])
        guard let dlink = (json["list"] as! [[String: Any]]).first?["dlink"] as? String else {
            throw BaiduError.failed("百度网盘里找不到这个文件")
        }
        var request = URLRequest(url: URL(string: "\(dlink)&access_token=\(try await accessToken())")!)
        request.httpMethod = "HEAD"
        let (_, response) = try await Self.send(request, session: session, delegate: NoRedirect())
        guard response.statusCode == 302, let location = response.value(forHTTPHeaderField: "Location") else {
            throw BaiduError.failed("百度网盘下载链接返回 \(response.statusCode)")
        }
        DiagnosticLog.shared.write("baidu", "resolved", ["host": URL(string: location)!.host() ?? ""])
        return ResolvedMedia(
            url: URL(string: location)!, headers: [("User-Agent", Self.userAgent)],
            expiresAt: .now.addingTimeInterval(Self.linkLifetime)
        )
    }

    public func download(_ fsId: String) async throws -> Data {
        let (data, response) = try await Self.send(URLRequest(url: try await media(fsId).url), session: session)
        guard response.statusCode == 200 else { throw BaiduError.failed("百度网盘下载返回 \(response.statusCode)") }
        return data
    }

    /// The netdisk nickname, membership and quota.
    public func profile() async throws -> AccountProfile {
        let user = try await call("\(Self.api)/nas", [("method", "uinfo")])
        return Self.profile(user: user, quota: try await call(Self.quota, []))
    }

    static func profile(user: [String: Any], quota: [String: Any]) -> AccountProfile {
        let membership = switch user["vip_type"] as! Int {
        case 1: "普通会员"
        case 2: "超级会员"
        default: "普通用户"
        }
        return AccountProfile(
            name: user["netdisk_name"] as! String, detail: membership, avatar: URL(string: user["avatar_url"] as! String),
            storage: .init(used: quota["used"] as! Int, total: quota["total"] as! Int)
        )
    }

    static func entries(_ list: [[String: Any]]) -> [RemoteEntry] {
        list.map { item in
            let name = item["server_filename"] as! String
            let modifiedAt = Date(timeIntervalSince1970: TimeInterval(item["server_mtime"] as! Int))
            if item["isdir"] as! Int == 1 {
                let path = item["path"] as! String
                return RemoteEntry(id: path, path: path, name: name, kind: .folder, modifiedAt: modifiedAt, sourceId: sourceId)
            }
            let fsId = "\(item["fs_id"] as! Int)"
            return RemoteEntry(
                id: fsId, path: fsId, name: name, kind: .init(FileKind(fileName: name)),
                size: item["size"] as? Int, modifiedAt: modifiedAt, sourceId: sourceId
            )
        }
    }

    // MARK: - Requests

    private func call(_ endpoint: String, _ query: [(String, String)]) async throws -> [String: Any] {
        let url = URL(string: "\(endpoint)?\(Self.query(query + [("access_token", try await accessToken())]))")!
        let (data, response) = try await Self.send(URLRequest(url: url), session: session)
        return try Self.checked(data, status: response.statusCode)
    }

    private func accessToken() async throws -> String {
        guard let stored = try keychain.string(for: Self.tokenKey) else { throw BaiduError.notLoggedIn }
        let token = try BaiduToken(stored: stored)
        if token.expiresAt > .now.addingTimeInterval(86400) { return token.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { try await refresh(token) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.accessToken
    }

    private func refresh(_ token: BaiduToken) async throws -> BaiduToken {
        let fresh = try await BaiduAuth.refresh(token, keys: keys, session: session)
        try keychain.set(fresh.stored, for: Self.tokenKey)
        DiagnosticLog.shared.write("baidu", "token_refreshed")
        return fresh
    }

    /// xpan answers most failures with HTTP 200 and a nonzero `errno`; -6 is
    /// a token it no longer takes.
    static func checked(_ data: Data, status: Int) throws -> [String: Any] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let errno = json["errno"] as? Int else {
            throw BaiduError.failed("百度网盘返回 \(status)")
        }
        switch errno {
        case 0: return json
        case -6: throw BaiduError.authExpired
        case -7, -9: throw BaiduError.notFound
        default: throw BaiduError.failed("百度网盘返回错误 \(errno)")
        }
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Encoded by hand: URLComponents leaves `+` alone, which Baidu reads as
    /// a space.
    static func query(_ items: [(String, String)]) -> String {
        items.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: unreserved)!)" }.joined(separator: "&")
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: config)
    }

    /// Every Baidu request goes through here, so one that gets no answer
    /// reads as Baidu being out of reach rather than a raw URLError.
    static func send(_ request: URLRequest, session: URLSession, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request, delegate: delegate)
            return (data, response as! HTTPURLResponse)
        } catch let error as URLError where error.code != .cancelled {
            throw BaiduError.unreachable
        }
    }
}

/// Hands a redirect back instead of following it.
private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
