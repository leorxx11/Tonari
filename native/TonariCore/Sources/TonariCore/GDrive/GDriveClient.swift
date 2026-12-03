import Foundation

public enum GDriveError: LocalizedError, Equatable {
    case notLoggedIn
    case authExpired
    /// No answer from Google; from mainland China it takes a proxy.
    case unreachable
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notLoggedIn: "尚未登录 Google 云端硬盘"
        case .authExpired: "Google 登录已失效，请重新登录"
        case .unreachable: "连不上 Google，请检查网络或代理"
        case .failed(let message): message
        }
    }
}

/// Google Drive v3 with the read-only scope. Folders and files go by their
/// ids, `root` being My Drive. The hour-long access token is refreshed from
/// the Keychain's refresh token and kept in memory only, tied to the refresh
/// token it came from, so signing out or in as someone else drops it.
public actor GDriveClient {
    public static let shared = GDriveClient()
    public static let sourceId = "gdrive"
    public static let sourceName = "Google 云端硬盘"
    public static let rootId = "root"
    static let refreshTokenKey = "gdrive_refresh_token"
    static let folderType = "application/vnd.google-apps.folder"
    static let api = "https://www.googleapis.com/drive/v3/files"
    static let about = "https://www.googleapis.com/drive/v3/about"

    private let keychain: KeychainStore
    private let session: URLSession
    private var token: (refreshToken: String, value: String, expiresAt: Date)?

    public init(keychain: KeychainStore = .shared) {
        self.keychain = keychain
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    public nonisolated var loginState: RemoteLoginState {
        do {
            return try keychain.string(for: Self.refreshTokenKey) == nil ? .loggedOut : .loggedIn
        } catch {
            DiagnosticLog.shared.write("gdrive", "token_unreadable", ["error": "\(error)"])
            return .unreadable("\(error)")
        }
    }

    /// A folder's entries, folders first, each group by name. A shortcut
    /// stands for its target; Google Docs and other native files, which have
    /// no bytes to download, are left out.
    public func list(_ folderId: String) async throws -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        var pageToken: String?
        repeat {
            var components = URLComponents(string: Self.api)!
            components.queryItems = [
                URLQueryItem(name: "q", value: "'\(folderId)' in parents and trashed = false"),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,mimeType,size,modifiedTime,shortcutDetails)"),
                URLQueryItem(name: "pageSize", value: "1000"),
                URLQueryItem(name: "supportsAllDrives", value: "true"),
                URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
            ] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let data = try await authorized(URLRequest(url: components.url!))
            let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            entries += try Self.entries(json)
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return RemoteSort.name.sorted(entries, ascending: true)
    }

    /// The file streamed with the access token in a header; the link lasts
    /// as long as the token.
    public func media(_ fileId: String) async throws -> ResolvedMedia {
        let token = try await accessToken()
        return ResolvedMedia(url: Self.mediaURL(fileId), headers: [("Authorization", "Bearer \(token.value)")], expiresAt: token.expiresAt)
    }

    public func download(_ fileId: String) async throws -> Data {
        try await authorized(URLRequest(url: Self.mediaURL(fileId)))
    }

    /// The account's name, email address and storage quota.
    public func profile() async throws -> AccountProfile {
        var components = URLComponents(string: Self.about)!
        components.queryItems = [URLQueryItem(name: "fields", value: "user(displayName,emailAddress,photoLink),storageQuota(limit,usage)")]
        let data = try await authorized(URLRequest(url: components.url!))
        return Self.profile(try JSONSerialization.jsonObject(with: data) as! [String: Any])
    }

    /// Byte counts come as strings; `limit` is left out for unlimited storage.
    static func profile(_ json: [String: Any]) -> AccountProfile {
        let user = json["user"] as! [String: Any]
        let quota = json["storageQuota"] as! [String: Any]
        return AccountProfile(
            name: user["displayName"] as! String, detail: user["emailAddress"] as! String,
            avatar: (user["photoLink"] as? String).map { URL(string: $0)! },
            storage: .init(used: Int(quota["usage"] as! String)!, total: (quota["limit"] as? String).map { Int($0)! })
        )
    }

    static func mediaURL(_ fileId: String) -> URL {
        URL(string: "\(api)/\(fileId)?alt=media&supportsAllDrives=true")!
    }

    static func entries(_ json: [String: Any]) throws -> [RemoteEntry] {
        try (json["files"] as! [[String: Any]]).compactMap { item in
            let shortcut = item["shortcutDetails"] as? [String: Any]
            let id = (shortcut?["targetId"] ?? item["id"]) as! String
            let mimeType = (shortcut?["targetMimeType"] ?? item["mimeType"]) as! String
            let name = item["name"] as! String
            let modifiedAt = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(item["modifiedTime"] as! String)
            if mimeType == folderType {
                return RemoteEntry(id: id, path: id, name: name, kind: .folder, modifiedAt: modifiedAt, sourceId: sourceId)
            }
            if mimeType.hasPrefix("application/vnd.google-apps.") { return nil }
            return RemoteEntry(
                id: id, path: id, name: name, kind: .init(FileKind(fileName: name)),
                size: (item["size"] as? String).map { Int($0)! }, modifiedAt: modifiedAt, sourceId: sourceId
            )
        }
    }

    // MARK: - Requests

    private func authorized(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue("Bearer \(try await accessToken().value)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.send(request, session: session)
        guard (200..<300).contains(response.statusCode) else { throw Self.apiError(data, status: response.statusCode) }
        return data
    }

    /// Kept five minutes short of expiry, so a link handed to a player still
    /// has time on it.
    private func accessToken() async throws -> (value: String, expiresAt: Date) {
        guard let refreshToken = try keychain.string(for: Self.refreshTokenKey) else { throw GDriveError.notLoggedIn }
        if let token, token.refreshToken == refreshToken, token.expiresAt > .now.addingTimeInterval(300) {
            return (token.value, token.expiresAt)
        }
        let json = try await GDriveAuth.token(
            ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": GDriveAuth.clientId], session: session
        )
        let fresh = (refreshToken: refreshToken, value: json["access_token"] as! String, expiresAt: Date.now.addingTimeInterval(TimeInterval(json["expires_in"] as! Int)))
        token = fresh
        DiagnosticLog.shared.write("gdrive", "token_refreshed")
        return (fresh.value, fresh.expiresAt)
    }

    /// Google answers errors with `{"error": {"code", "message"}}`; a 401 on a
    /// fresh token means access was withdrawn.
    static func apiError(_ data: Data, status: Int) -> GDriveError {
        if status == 401 { return .authExpired }
        let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
        return .failed("Google 云端硬盘返回 \(status)\(error.map { "：\($0["message"]!)" } ?? "")")
    }

    /// Every Drive and token request goes through here, so one that gets no
    /// answer reads as Google being out of reach rather than a raw URLError.
    static func send(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, response as! HTTPURLResponse)
        } catch let error as URLError where error.code != .cancelled {
            throw GDriveError.unreachable
        }
    }
}
