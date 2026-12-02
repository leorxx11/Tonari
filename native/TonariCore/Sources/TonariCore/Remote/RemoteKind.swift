import Foundation

/// The kinds of remote source; the raw value is what `imported_folders.type`
/// and history rows record. 115 and Google Drive hold one account each, so
/// their source id is fixed; any other source id names a WebDAV server.
public enum RemoteKind: String, Sendable {
    case p115, webdav, gdrive

    public init(sourceId: String) {
        self = switch sourceId {
        case P115Client.sourceId: .p115
        case GDriveClient.sourceId: .gdrive
        default: .webdav
        }
    }
}

/// Whether an account source is signed in.
public enum RemoteLoginState: Equatable, Sendable {
    case loggedIn, loggedOut
    /// The Keychain could not be read.
    case unreadable(String)
}

extension RemoteEntry {
    public var remoteKind: RemoteKind { RemoteKind(sourceId: sourceId) }
}

extension ImportedFolder {
    /// Nil for a local folder.
    public var remoteKind: RemoteKind? { RemoteKind(rawValue: type) }
    public var isRemote: Bool { remoteKind != nil }
}
