import Foundation
import Security
import Synchronization

/// Credentials (115 cookie, WebDAV passwords, Baidu token pair, LLM API
/// keys) as generic passwords. Keys match the
/// Flutter build: `p115_cookie`, `webdav_password:<serverId>`,
/// `llm_provider_key:<providerId>`; `baidu_token` is native only.
///
/// On the Mac they share one item: after an update the system asks for the
/// login password before each item an earlier build stored can be read.
public struct KeychainStore: Sendable {
    public static let shared = KeychainStore(service: "com.leo.tonari.secrets")

    public struct Failure: Error, CustomStringConvertible {
        public let status: OSStatus

        public var description: String {
            "OSStatus \(status)：\(SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "未知错误")"
        }
    }

    let service: String

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    private func item(_ key: String) throws -> Data? {
        var query = base
        query[kSecAttrAccount as String] = key
        query[kSecReturnData as String] = true
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return (result as! Data)
    }

    private func setItem(_ value: Data, for key: String) throws {
        var query = base
        query[kSecAttrAccount as String] = key
        let attributes: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    private func removeItem(_ key: String) throws {
        var query = base
        query[kSecAttrAccount as String] = key
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    #if os(macOS)
    private static let account = "credentials"
    /// Held across a read and the write that follows it.
    private static let access = Mutex(())

    public func string(for key: String) throws -> String? {
        try all()[key]
    }

    public func set(_ value: String, for key: String) throws {
        try change { $0[key] = value }
    }

    public func remove(_ key: String) throws {
        try change { $0[key] = nil }
    }

    public func allKeys() throws -> [String] {
        try Array(all().keys)
    }

    /// Every credential by key.
    public func all() throws -> [String: String] {
        try Self.access.withLock { _ in try read() }
    }

    private func read() throws -> [String: String] {
        guard let data = try item(Self.account) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private func change(_ body: (inout [String: String]) -> Void) throws {
        try Self.access.withLock { _ in
            var credentials = try read()
            body(&credentials)
            if credentials.isEmpty {
                try removeItem(Self.account)
            } else {
                try setItem(JSONEncoder().encode(credentials), for: Self.account)
            }
        }
    }
    #else
    public func string(for key: String) throws -> String? {
        try item(key).map { String(decoding: $0, as: UTF8.self) }
    }

    public func set(_ value: String, for key: String) throws {
        try setItem(Data(value.utf8), for: key)
    }

    public func remove(_ key: String) throws {
        try removeItem(key)
    }

    public func allKeys() throws -> [String] {
        var query = base
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return (result as! [[String: Any]]).map { $0[kSecAttrAccount as String] as! String }
    }

    /// Every credential by key, for a backup.
    public func all() throws -> [String: String] {
        var query = base
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return Dictionary(uniqueKeysWithValues: (result as! [[String: Any]]).map {
            ($0[kSecAttrAccount as String] as! String, String(decoding: $0[kSecValueData as String] as! Data, as: UTF8.self))
        })
    }
    #endif
}
