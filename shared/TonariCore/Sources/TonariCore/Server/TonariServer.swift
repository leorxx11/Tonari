import Foundation

/// The user's Tonari server (`server/`, docs/SERVER.md), which does site
/// lookups that need a Japanese IP or would break with each site redesign:
/// everything the app shows from DLsite and FANZA, images and previews aside.
/// The address lives in preferences and the token in the keychain, so both
/// travel with a backup.
public struct TonariServer: Sendable {
    public static let urlKey = "server.url"
    public static let tokenKey = "tonari_server_token"
    public static let statsBatchLimit = 20
    public static let dlsiteStatsBatchLimit = 30

    public enum Failure: LocalizedError, Equatable {
        case notConfigured
        case unreachable(String)
        case unauthorized
        case notFound
        case badRequest(String)
        case upstream(String)
        case status(Int)

        public var errorDescription: String? {
            switch self {
            case .notConfigured: "还没有配置服务器，请在「设置 → 服务器」填写地址和 token"
            case .unreachable(let reason): "连不上服务器：\(reason)"
            case .unauthorized: "服务器拒绝了 token，请在「设置 → 服务器」检查"
            case .notFound: "站点上没有这部作品或预览"
            case .badRequest(let message): "服务器不接受这个请求：\(message)"
            case .upstream(let message): "服务器请求站点失败：\(message)"
            case .status(let code): "服务器返回 HTTP \(code)"
            }
        }
    }

    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let baseURL: URL
    let token: String
    let fetch: Fetch

    public init(baseURL: URL, token: String, fetch: @escaping Fetch = { try await URLSession.shared.data(for: $0) }) {
        self.baseURL = baseURL
        self.token = token
        self.fetch = fetch
    }

    /// The server set in settings; read on every use so a change applies at once.
    public static func configured(keychain: KeychainStore = .shared, defaults: UserDefaults = .standard) throws -> TonariServer {
        guard let address = defaults.string(forKey: urlKey), let url = URL(string: address),
              let token = try keychain.string(for: tokenKey)
        else { throw Failure.notConfigured }
        return TonariServer(baseURL: url, token: token)
    }

    public static var isConfigured: Bool {
        (try? configured()) != nil
    }

    /// What FANZA's search finds for `number`; no candidates when FANZA has
    /// no digital edition.
    public func match(_ number: String) async throws -> FanzaMatch {
        try await get("v1/fanza/match", ["number": number], as: FanzaMatch.self)
    }

    /// Passing `fresh: true` bypasses the server's 24h cache for manual refreshes.
    public func work(_ cid: String, fresh: Bool = false) async throws -> FanzaWork {
        try await get("v1/fanza/works/\(cid)", fresh ? ["fresh": "1"] : [:], as: FanzaWork.self)
    }

    /// Rating, wishlist and rankings for up to `statsBatchLimit` works in one request.
    public func batchStats(_ cids: [String]) async throws -> [FanzaWorkStats] {
        guard !cids.isEmpty else { return [] }
        struct Body: Encodable { let cids: [String] }
        return try await post("v1/fanza/stats/batch", body: Body(cids: cids), as: FanzaStatsBatch.self).items
    }

    /// Ten reviews a page; `page` starts at 1.
    public func reviews(_ cid: String, sort: FanzaReviewSort, page: Int) async throws -> FanzaReviewPage {
        try await get("v1/fanza/works/\(cid)/reviews", ["sort": sort.rawValue, "page": "\(page)"], as: FanzaReviewPage.self)
    }

    /// Twenty works of `list` a page; `page` starts at 1.
    public func list(_ list: FanzaList, page: Int) async throws -> FanzaListPage {
        try await get(list.path, list.query.merging(["page": "\(page)"]) { $1 }, as: FanzaListPage.self)
    }

    /// A signed mp4 link, fresh on every call; it plays only from a Japanese IP.
    public func sampleURL(_ cid: String) async throws -> URL {
        try await get("v1/fanza/works/\(cid)/sample", as: FanzaSample.self).url
    }

    // MARK: - DLsite

    /// Passing `fresh: true` bypasses the server's 24h cache for manual refreshes.
    public func dlsiteWork(_ productId: String, fresh: Bool = false) async throws -> DLsiteWork {
        try await get("v1/dlsite/works/\(productId)", fresh ? ["fresh": "1"] : [:], as: DLsiteWork.self)
    }

    /// Sales, rating, price and ranks for up to `dlsiteStatsBatchLimit`
    /// works in one request; works DLsite has no numbers for are left out.
    public func dlsiteStats(_ productIds: [String]) async throws -> [DLsiteStats] {
        struct Body: Encodable { let productIds: [String] }
        return try await post("v1/dlsite/stats/batch", body: Body(productIds: productIds), as: DLsiteStatsBatch.self).items
    }

    /// Empty when the work has no preview.
    public func dlsiteSample(_ productId: String) async throws -> ChobitSample {
        try await get("v1/dlsite/works/\(productId)/sample", as: ChobitSample.self)
    }

    /// Thirty works of `query` a page, or a whole ranking; `page` starts at 1.
    public func dlsiteList(_ query: CatalogQuery, floor: DLsiteFloor, page: Int) async throws -> CatalogPage {
        let (path, parameters) = query.request
        return try await get(path, parameters.merging(["floor": floor.rawValue, "page": "\(page)"]) { $1 }, as: CatalogPage.self)
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:], as type: T.Type) async throws -> T {
        var url = baseURL.appending(path: path)
        if !query.isEmpty {
            // A literal "+" would reach the server as a space.
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.percentEncodedQuery = components.percentEncodedQuery!.replacing("+", with: "%2B")
            url = components.url!
        }
        return try await send(URLRequest(url: url), as: type)
    }

    private func post<Body: Encodable, T: Decodable>(_ path: String, body: Body, as type: T.Type) async throws -> T {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request, as: type)
    }

    private func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch let error as URLError {
            throw Failure.unreachable(error.localizedDescription)
        }
        let status = (response as! HTTPURLResponse).statusCode
        guard status == 200 else { throw Self.failure(status, data) }
        return try Self.decoder.decode(T.self, from: data)
    }

    /// The server's `{"error": {"code", "message"}}`, or the bare status when
    /// something in front of it (the reverse proxy) answered instead.
    static func failure(_ status: Int, _ data: Data) -> Failure {
        struct Envelope: Decodable {
            struct Body: Decodable {
                let code: String
                let message: String
            }
            let error: Body
        }
        guard let body = try? JSONDecoder().decode(Envelope.self, from: data).error else { return .status(status) }
        return switch body.code {
        case "unauthorized": .unauthorized
        case "not_found": .notFound
        case "bad_request": .badRequest(body.message)
        case "upstream": .upstream(body.message)
        default: .status(status)
        }
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
