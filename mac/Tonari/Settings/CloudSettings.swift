import SwiftUI
import TonariCore

/// The cloud drive accounts and WebDAV servers. Signing in happens on the
/// source's own page in the main window.
struct CloudSettings: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(CloudAccounts.self) private var accounts
    @Environment(\.appDatabase) private var database
    @Environment(\.openWindow) private var openWindow
    @State private var servers: [WebdavServer] = []
    @State private var signingOut: RemoteAccount?
    @State private var form: WebdavForm?
    @State private var deleting: WebdavServer?

    var body: some View {
        Form {
            Section {
                ForEach(RemoteAccount.allCases) { account in
                    LabeledContent {
                        if accounts.states[account] == .loggedIn {
                            Button("退出登录…") { signingOut = account }
                        } else {
                            Button("登录") { signIn(account) }
                        }
                    } label: {
                        Label {
                            Text(account.name)
                        } icon: {
                            Image(account.logo).resizable().frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 5))
                        }
                    }
                }
            }
            Section("WebDAV") {
                ForEach(servers) { server in
                    LabeledContent {
                        Button("编辑…") { form = WebdavForm(server: server) }
                        Button("删除…") { deleting = server }
                    } label: {
                        Text(server.name)
                        Text(verbatim: server.address)
                    }
                }
                Button("添加服务器…") { form = WebdavForm(server: nil) }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $form) { WebdavFormSheet(server: $0.server) }
        .confirmingDeletion(of: $deleting) { server in
            if window.selection == .server(server.id) {
                model.libraryPath = NavigationPath()
                window.selection = .home
            }
        }
        .alert(
            "退出\(signingOut?.name ?? "")？",
            isPresented: Binding(get: { signingOut != nil }, set: { if !$0 { signingOut = nil } }), presenting: signingOut
        ) { account in
            Button("退出登录", role: .destructive) {
                if window.selection == .account(account) { model.libraryPath = NavigationPath() }
                accounts.signOut(account)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只清除这台 Mac 上的登录信息，手机不受影响。")
        }
        .onAppear { RemoteAccount.allCases.forEach(accounts.refresh) }
        .task {
            await database.observe(WebdavServers.all) { servers = $0 }
        }
    }

    private func signIn(_ account: RemoteAccount) {
        model.libraryPath = NavigationPath()
        window.selection = .account(account)
        openWindow(id: "main")
    }
}
