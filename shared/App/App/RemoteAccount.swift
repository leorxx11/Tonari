import TonariCore

/// The sources signed in to with an account, as opposed to WebDAV servers.
enum RemoteAccount: Identifiable, CaseIterable {
    case p115, baidu

    var id: Self { self }

    var name: String {
        switch self {
        case .p115: P115Client.sourceName
        case .baidu: BaiduClient.sourceName
        }
    }

    /// The service's app icon in the asset catalog.
    var logo: String {
        switch self {
        case .p115: "P115Logo"
        case .baidu: "BaiduLogo"
        }
    }

    var sourceId: String {
        switch self {
        case .p115: P115Client.sourceId
        case .baidu: BaiduClient.sourceId
        }
    }

    var root: RemoteEntry {
        switch self {
        case .p115: BrowseLocation.p115Root
        case .baidu: BrowseLocation.baiduRoot
        }
    }

    var loginState: RemoteLoginState {
        switch self {
        case .p115: P115Client.shared.loginState
        case .baidu: BaiduClient.shared.loginState
        }
    }

    /// Forgets the login kept here, and where the source was browsed, since
    /// the next account may not have that folder.
    func forgetLogin() {
        switch self {
        case .p115: try! P115Auth.logout()
        case .baidu: try! BaiduAuth.logout()
        }
        BrowseLocation.forget(sourceId)
        DiagnosticLog.shared.write(sourceId, "logout")
    }
}
