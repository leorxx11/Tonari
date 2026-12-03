import SafariServices
import SwiftUI
import TonariCore

/// The sources signed in to with an account, as opposed to WebDAV servers.
enum RemoteAccount: Identifiable, CaseIterable {
    case p115, gdrive, baidu

    var id: Self { self }

    var name: String {
        switch self {
        case .p115: P115Client.sourceName
        case .gdrive: GDriveClient.sourceName
        case .baidu: BaiduClient.sourceName
        }
    }

    /// The service's app icon in the asset catalog.
    var logo: String {
        switch self {
        case .p115: "P115Logo"
        case .gdrive: "GDriveLogo"
        case .baidu: "BaiduLogo"
        }
    }

    /// Where it is signed in and out.
    var settingsRoute: Route {
        switch self {
        case .p115: .p115Settings
        case .gdrive: .gdriveSettings
        case .baidu: .baiduSettings
        }
    }

    var sourceId: String {
        switch self {
        case .p115: P115Client.sourceId
        case .gdrive: GDriveClient.sourceId
        case .baidu: BaiduClient.sourceId
        }
    }

    var logoutMessage: String {
        switch self {
        case .p115: "将清除本机保存的 115 登录信息（Cookie）。需要时可重新扫码登录。"
        case .gdrive: "将清除本机保存的 Google 登录信息。需要时可重新登录。"
        case .baidu: "将清除本机保存的百度网盘登录信息，以及授权页里的百度账号登录。需要时可重新登录。"
        }
    }

    /// Signs out and forgets where the source was browsed, since the next
    /// account may not have that folder, and who was signed in.
    func logout() async {
        switch self {
        case .p115: try! P115Auth().logout()
        case .gdrive: try! GDriveAuth().logout()
        case .baidu:
            try! BaiduAuth().logout()
            // The approval page keeps Baidu's web login, which would approve
            // the next sign-in by itself, as the same account.
            await SFSafariViewController.DataStore.default.clearWebsiteData()
        }
        BrowseLocation.forget(sourceId)
        AccountCache.profiles[name] = nil
        DiagnosticLog.shared.write(sourceId, "logout")
    }
}

extension View {
    /// Asks before signing out of the account, then calls `done`.
    func logoutConfirmation(_ account: Binding<RemoteAccount?>, done: @escaping () -> Void) -> some View {
        alert(
            "退出登录",
            isPresented: Binding(get: { account.wrappedValue != nil }, set: { if !$0 { account.wrappedValue = nil } }),
            presenting: account.wrappedValue
        ) { account in
            Button("取消", role: .cancel) {}
            Button("退出", role: .destructive) {
                Task {
                    await account.logout()
                    done()
                }
            }
        } message: { account in
            Text(account.logoutMessage)
        }
    }
}
