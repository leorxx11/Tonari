import SafariServices
import SwiftUI
import TonariCore

extension RemoteAccount {
    /// Where it is signed in and out.
    var settingsRoute: Route {
        switch self {
        case .p115: .p115Settings
        case .baidu: .baiduSettings
        }
    }

    var logoutMessage: String {
        switch self {
        case .p115: "将清除本机保存的 115 登录信息（Cookie）。需要时可重新扫码登录。"
        case .baidu: "将清除本机保存的百度网盘登录信息，以及授权页里的百度账号登录。需要时可重新登录。"
        }
    }

    /// Signs out and forgets who was signed in.
    func logout() async {
        forgetLogin()
        if self == .baidu {
            // The approval page keeps Baidu's web login, which would approve
            // the next sign-in by itself, as the same account.
            await SFSafariViewController.DataStore.default.clearWebsiteData()
        }
        AccountCache.profiles[name] = nil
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
