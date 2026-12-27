import Foundation

/// The open platform app's keys, which Info.plist takes from the gitignored
/// Secrets.xcconfig; a build made without that file has them empty.
public struct BaiduKeys: Sendable {
    let appKey: String
    let secretKey: String

    public static let main = BaiduKeys(
        appKey: Bundle.main.object(forInfoDictionaryKey: "BaiduAppKey") as! String,
        secretKey: Bundle.main.object(forInfoDictionaryKey: "BaiduSecretKey") as! String
    )

    func checked() throws -> Self {
        if appKey.isEmpty { throw BaiduError.notConfigured }
        return self
    }
}

/// The token pair, kept in the Keychain as JSON.
struct BaiduToken: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date

    init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// From a token endpoint answer.
    init(_ json: [String: Any], now: Date = .now) {
        accessToken = json["access_token"] as! String
        refreshToken = json["refresh_token"] as! String
        expiresAt = now.addingTimeInterval(TimeInterval(json["expires_in"] as! Int))
    }

    init(stored: String) throws {
        self = try JSONDecoder().decode(Self.self, from: Data(stored.utf8))
    }

    var stored: String {
        String(decoding: try! JSONEncoder().encode(self), as: UTF8.self)
    }
}

/// Baidu's device-code sign-in: open the approval page (or scan its QR code
/// on another device), poll until the user approves, then keep the token
/// pair in the Keychain.
public struct BaiduAuth: Sendable {
    public struct DeviceCode: Sendable, Equatable {
        let deviceCode: String
        public let userCode: String
        public let qrcodeURL: URL
        public let interval: Duration
        public let expiresAt: Date

        /// The approval page with the code filled in, which is what the QR
        /// code holds.
        public var pageURL: URL {
            URL(string: "https://openapi.baidu.com/device?display=mobile&code=\(userCode)")!
        }
    }

    static let oauth = "https://openapi.baidu.com/oauth/2.0"

    private let keys: BaiduKeys
    private let keychain: KeychainStore
    private let session = BaiduClient.session()

    public init(keys: BaiduKeys = .main, keychain: KeychainStore = .shared) {
        self.keys = keys
        self.keychain = keychain
    }

    public func deviceCode() async throws -> DeviceCode {
        let json = try await Self.oauth("device/code", [
            ("response_type", "device_code"), ("client_id", keys.checked().appKey), ("scope", "basic,netdisk"),
        ], session: session)
        if let error = json["error"] as? String { throw Self.failure(error, json) }
        return Self.deviceCode(json)
    }

    static func deviceCode(_ json: [String: Any], now: Date = .now) -> DeviceCode {
        DeviceCode(
            deviceCode: json["device_code"] as! String, userCode: json["user_code"] as! String,
            qrcodeURL: URL(string: json["qrcode_url"] as! String)!, interval: .seconds(json["interval"] as! Int),
            expiresAt: now.addingTimeInterval(TimeInterval(json["expires_in"] as! Int))
        )
    }

    /// One poll; true once the user has approved and the token is stored.
    public func poll(_ code: DeviceCode) async throws -> Bool {
        let json = try await Self.oauth("token", [
            ("grant_type", "device_token"), ("code", code.deviceCode), ("client_id", keys.appKey), ("client_secret", keys.secretKey),
        ], session: session)
        switch json["error"] as? String {
        case nil:
            try keychain.set(BaiduToken(json).stored, for: BaiduClient.tokenKey)
            return true
        case "authorization_pending", "slow_down":
            return false
        case let error?:
            throw Self.failure(error, json)
        }
    }

    public static func logout(keychain: KeychainStore = .shared) throws {
        try keychain.remove(BaiduClient.tokenKey)
    }

    /// Baidu hands out a new refresh token with each access token; one it no
    /// longer honours (authorization withdrawn) comes back as `invalid_grant`
    /// or `expired_token`.
    static func refresh(_ token: BaiduToken, keys: BaiduKeys, session: URLSession) async throws -> BaiduToken {
        let json = try await oauth("token", [
            ("grant_type", "refresh_token"), ("refresh_token", token.refreshToken),
            ("client_id", keys.checked().appKey), ("client_secret", keys.secretKey),
        ], session: session)
        switch json["error"] as? String {
        case nil: return BaiduToken(json)
        case "invalid_grant", "expired_token": throw BaiduError.authExpired
        case let error?: throw failure(error, json)
        }
    }

    /// The OAuth endpoints answer errors with a 4xx and `{"error", "error_description"}`.
    private static func oauth(_ endpoint: String, _ query: [(String, String)], session: URLSession) async throws -> [String: Any] {
        let url = URL(string: "\(oauth)/\(endpoint)?\(BaiduClient.query(query))")!
        let (data, response) = try await BaiduClient.send(URLRequest(url: url), session: session)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BaiduError.failed("百度登录返回 \(response.statusCode)")
        }
        return json
    }

    private static func failure(_ error: String, _ json: [String: Any]) -> BaiduError {
        .failed("百度登录失败：\(json["error_description"] as? String ?? error)")
    }
}
