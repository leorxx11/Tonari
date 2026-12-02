import SafariServices
import SwiftUI
import TonariCore

/// Device-code login: approve on Baidu's page in Safari's in-app browser, or
/// scan the code with another device. Polling carries on meanwhile, and once
/// the code is approved closes the browser and finishes the login.
struct BaiduLoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var code: BaiduAuth.DeviceCode?
    @State private var status = "正在获取授权码…"
    @State private var expired = false
    @State private var attempt = 0
    @State private var showingPage = false

    private let auth = BaiduAuth()

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground))
                if let code {
                    AsyncImage(url: code.qrcodeURL) { image in
                        image.resizable().interpolation(.none).scaledToFit().padding(16)
                    } placeholder: {
                        ProgressView()
                    }
                    .opacity(expired ? 0.2 : 1)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 200, height: 200)
            Text(status).font(.headline)
            if expired {
                Button("刷新授权码") { attempt += 1 }
                    .buttonStyle(.borderedProminent)
            } else if let code {
                Text(code.userCode).font(.title2.monospaced()).textSelection(.enabled)
                Button("在本机授权") { showingPage = true }
                    .buttonStyle(.borderedProminent)
            }
            Text("点「在本机授权」，登录百度账号后同意授权；也可以用另一台设备扫码授权。授权后会自动完成登录。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .padding(.top, 40)
        .navigationTitle("登录百度网盘")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await login() }
        .sheet(isPresented: $showingPage) {
            SafariView(url: code!.pageURL) { showingPage = false }
                .ignoresSafeArea()
        }
    }

    private func login() async {
        expired = false
        code = nil
        status = "正在获取授权码…"
        do {
            let code = try await auth.deviceCode()
            self.code = code
            status = "等待授权"
            while Date.now < code.expiresAt {
                try await Task.sleep(for: code.interval)
                if try await auth.poll(code) {
                    DiagnosticLog.shared.write("baidu", "login_done")
                    showingPage = false
                    finished()
                    return
                }
            }
            status = "授权码已过期，请刷新"
            expired = true
        } catch is CancellationError {
        } catch {
            status = error.localizedDescription
            expired = true
            DiagnosticLog.shared.write("baidu", "login_failed", ["error": "\(error)"])
        }
    }

    /// From the browse tab, go on to the file browser; elsewhere (settings
    /// included, even over the browse tab), go back.
    private func finished() {
        if model.tab == .browse && !model.showingSettings {
            model.openBaidu()
        } else {
            dismiss()
        }
    }
}

/// Reached from settings, whose stack navigates by value like every other.
struct BaiduSettingsView: View {
    @State private var state = RemoteLoginState.loggedOut
    @State private var loggingOut: RemoteAccount?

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
                    Button("退出百度网盘登录", role: .destructive) { loggingOut = .baidu }
                } else {
                    NavigationLink("登录百度网盘", value: Route.baiduLogin)
                }
            }
        }
        .navigationTitle(BaiduClient.sourceName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            state = BaiduClient.shared.loginState
        }
        .logoutConfirmation($loggingOut) {
            state = BaiduClient.shared.loginState
        }
    }
}

/// Safari's in-app browser. Its Done button dismisses it from UIKit, so the
/// sheet's binding is reset through the delegate.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDone: onDone)
    }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDone: () -> Void

        init(onDone: @escaping () -> Void) {
            self.onDone = onDone
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onDone()
        }
    }
}
