import CryptoKit
import Foundation

/// Google sign-in for an iOS OAuth client: the system web sheet opens
/// `Request.url` and hands back the redirect, whose code is traded (with the
/// PKCE verifier, no client secret) for a refresh token kept in the Keychain.
public struct GDriveAuth: Sendable {
    public static let clientId = "304862784533-h6f946v6051lba2q11epsgpgk9ktlbsf.apps.googleusercontent.com"
    /// The client id reversed, which Google accepts as a redirect scheme for
    /// iOS clients.
    public static let callbackScheme = "com.googleusercontent.apps.304862784533-h6f946v6051lba2q11epsgpgk9ktlbsf"
    static let redirectURI = "\(callbackScheme):/oauthredirect"
    static let scope = "https://www.googleapis.com/auth/drive.readonly"
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    public struct Request: Sendable {
        public let url: URL
        let verifier: String
        let state: String
    }

    private let keychain: KeychainStore

    public init(keychain: KeychainStore = .shared) {
        self.keychain = keychain
    }

    public static func request() -> Request {
        request(verifier: randomToken(), state: randomToken())
    }

    static func request(verifier: String, state: String) -> Request {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        return Request(url: components.url!, verifier: verifier, state: state)
    }

    /// Completes a sign-in from the redirect the web sheet returned.
    public func finish(_ request: Request, callback: URL) async throws {
        let code = try Self.code(from: callback, state: request.state)
        let json = try await Self.token([
            "grant_type": "authorization_code", "code": code, "client_id": Self.clientId,
            "redirect_uri": Self.redirectURI, "code_verifier": request.verifier,
        ])
        try keychain.set(json["refresh_token"] as! String, for: GDriveClient.refreshTokenKey)
    }

    public func logout() throws {
        try keychain.remove(GDriveClient.refreshTokenKey)
    }

    static func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)!.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if let error = value("error") {
            throw GDriveError.failed(error == "access_denied" ? "已取消授权" : "Google 登录失败：\(error)")
        }
        guard value("state") == state else { throw GDriveError.failed("登录校验失败，请重新登录") }
        return value("code")!
    }

    /// A call to the token endpoint; a refresh token Google no longer
    /// honours (revoked, or the user changed their password) comes back as
    /// `invalid_grant`.
    static func token(_ form: [String: String], session: URLSession = .shared) async throws -> [String: Any] {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\(formEncode($0.value))" }.joined(separator: "&").utf8)
        let (data, _) = try await GDriveClient.send(request, session: session)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        if let error = json["error"] as? String {
            if error == "invalid_grant" { throw GDriveError.authExpired }
            throw GDriveError.failed("Google 登录失败：\(json["error_description"] ?? error)")
        }
        return json
    }

    static func challenge(_ verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func randomToken() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))!
    }
}
