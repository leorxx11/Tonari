import AuthenticationServices
import SwiftUI
import TonariCore

/// Google sign-in happens in the system web sheet; this page shows the state
/// and signs in or out. Reached from settings, and from the browse tab when
/// signed out.
struct GDriveSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var state = RemoteLoginState.loggedOut
    @State private var signingIn = false
    @State private var failure: String?
    @State private var confirmingLogout = false

    var body: some View {
        List {
            Section {
                LabeledContent("状态", value: state.label)
                if case .unreadable(let error) = state {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                if state == .loggedIn {
                    Button("退出 Google 登录", role: .destructive) { confirmingLogout = true }
                } else {
                    Button(signingIn ? "正在登录…" : "登录 Google") { Task { await signIn() } }
                        .disabled(signingIn)
                }
            } footer: {
                if state != .loggedIn {
                    Text("只申请只读权限，用来浏览和播放云端硬盘里的文件。登录页提示「Google 尚未验证此应用」时，点「高级」→「转至 Tonari」继续。在中国大陆需要开启代理。")
                }
            }
        }
        .navigationTitle(GDriveClient.sourceName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            state = GDriveClient.shared.loginState
        }
        .alert("登录失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .alert("退出登录", isPresented: $confirmingLogout) {
            Button("取消", role: .cancel) {}
            Button("退出", role: .destructive) {
                try! GDriveAuth().logout()
                BrowseLocation.forget(GDriveClient.sourceId)
                state = GDriveClient.shared.loginState
            }
        } message: {
            Text("将清除本机保存的 Google 登录信息。需要时可重新登录。")
        }
    }

    private func signIn() async {
        signingIn = true
        defer { signingIn = false }
        let request = GDriveAuth.request()
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: request.url, callback: .customScheme(GDriveAuth.callbackScheme), additionalHeaderFields: [:]
            )
            try await GDriveAuth().finish(request, callback: callback)
            DiagnosticLog.shared.write("gdrive", "login_done")
            state = GDriveClient.shared.loginState
            // Signed in from the browse tab: go on to the files.
            if model.tab == .browse && !model.showingSettings { model.openGDrive() }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        } catch {
            DiagnosticLog.shared.write("gdrive", "login_failed", ["error": "\(error)"])
            failure = error.localizedDescription
        }
    }
}
