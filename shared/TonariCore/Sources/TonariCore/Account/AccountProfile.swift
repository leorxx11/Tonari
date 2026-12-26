import Foundation

/// Who is signed in to a service, for its account page.
public struct AccountProfile: Sendable, Equatable {
    public let name: String
    /// What tells the account apart: its membership.
    public let detail: String
    public let avatar: URL?
    /// Nil for a service that stores nothing.
    public let storage: Storage?

    public struct Storage: Sendable, Equatable {
        public let used: Int
        public let total: Int

        public init(used: Int, total: Int) {
            self.used = used
            self.total = total
        }
    }

    public init(name: String, detail: String, avatar: URL?, storage: Storage?) {
        self.name = name
        self.detail = detail
        self.avatar = avatar
        self.storage = storage
    }
}
