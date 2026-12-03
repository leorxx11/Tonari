import AuthenticationServices
import SwiftUI
import TonariCore

/// Google sign-in happens in the system web sheet, started from this page.
/// Reached from settings, and from the browse tab when signed out.
struct GDriveSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var state = RemoteLoginState.loggedOut
    @State private var signingIn = false
    @State private var failure: String?
    @State private var loggingOut: RemoteAccount?

    var body: some View {
        AccountPage(
            title: GDriveClient.sourceName, logo: RemoteAccount.gdrive.logo, signedIn: state == .loggedIn, hasStorage: true,
            purpose: "登录后可以浏览、导入和播放云端硬盘里的作品。",
            signedInNote: "Tonari 只申请只读权限，不会修改或上传文件。",
            signedOutNote: state.failure ?? "只申请只读权限。登录页提示「Google 尚未验证此应用」时，点「高级」→「转至 Tonari」继续。在中国大陆需要开启代理。",
            profile: { try await GDriveClient.shared.profile() },
            logout: { loggingOut = .gdrive }
        ) {
            Button(signingIn ? "正在登录…" : "登录 Google") { Task { await signIn() } }
                .disabled(signingIn)
        }
        .onAppear {
            state = GDriveClient.shared.loginState
        }
        .alert("登录失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .logoutConfirmation($loggingOut) {
            state = GDriveClient.shared.loginState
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
