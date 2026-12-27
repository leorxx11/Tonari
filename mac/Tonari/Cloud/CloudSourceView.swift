import SwiftUI
import TonariCore

/// A cloud drive's page in the sidebar: its files, or the way to sign in.
struct CloudAccountView: View {
    let account: RemoteAccount

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(CloudAccounts.self) private var accounts

    var body: some View {
        Group {
            switch accounts.states[account] {
            case .loggedIn:
                CloudFolderView(stack: [account.root])
            case .loggedOut:
                Group {
                    switch account {
                    case .p115: P115LoginView(done: signedIn)
                    case .baidu: BaiduLoginView(done: signedIn)
                    }
                }
                .navigationTitle(account.name)
            case .unreadable(let failure):
                ContentUnavailableView {
                    Label("无法读取登录信息", systemImage: "key.slash")
                } description: {
                    Text(failure)
                } actions: {
                    Button("重试") { accounts.refresh(account) }
                }
                .navigationTitle(account.name)
            case nil:
                Color.clear.navigationTitle(account.name)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if accounts.states[account] == nil { accounts.refresh(account) }
        }
    }

    private func signedIn() {
        accounts.refresh(account)
        window.forget(.account(account))
        model.libraryPath = window.lastPath(under: account.root)
    }
}

/// A WebDAV server's page in the sidebar, starting over once it is edited.
struct CloudServerView: View {
    let serverId: String

    @Environment(\.appDatabase) private var database
    @State private var server: WebdavServer?

    var body: some View {
        Group {
            if let server {
                CloudFolderView(stack: [server.root]).id(server)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await database.observe({ [serverId] in try WebdavServer.fetchOne($0, key: serverId) }) { server = $0 }
        }
    }
}
