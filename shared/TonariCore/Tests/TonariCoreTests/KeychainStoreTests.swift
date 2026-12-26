import Foundation
import Testing
@testable import TonariCore

struct KeychainStoreTests {
    @Test func keepsEachCredentialApart() throws {
        let keychain = KeychainStore(service: "com.leo.tonari.tests.\(UUID().uuidString)")
        defer { for key in ["a", "b"] { try? keychain.remove(key) } }
        #expect(try keychain.string(for: "a") == nil)
        try keychain.set("1", for: "a")
        try keychain.set("2", for: "b")
        try keychain.set("3", for: "a")
        #expect(try keychain.all() == ["a": "3", "b": "2"])
        try keychain.remove("a")
        #expect(try keychain.string(for: "a") == nil)
        #expect(try keychain.allKeys() == ["b"])
        try keychain.remove("b")
        #expect(try keychain.all().isEmpty)
    }
}
