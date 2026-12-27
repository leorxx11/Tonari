import SwiftUI
import TonariCore

/// 115's QR login: scan with the 115 app and confirm there. The Mac signs in
/// as another device than the phone, which 115 would sign out otherwise.
struct P115LoginView: View {
    let done: () -> Void

    @State private var token: P115Auth.Token?
    @State private var status = "用 115 App 扫码"
    @State private var stopped = false
    @State private var attempt = 0

    private let auth = P115Auth(device: .appleTV)

    var body: some View {
        LoginPanel(code: token?.imageURL, stopped: stopped) {
            Text(status).font(.title3.weight(.semibold))
            if stopped {
                Button("刷新二维码") { attempt += 1 }.buttonStyle(PillButtonStyle(kind: .solid))
            } else {
                Text("在手机上确认后自动登录").foregroundStyle(.secondary)
            }
        }
        .task(id: attempt) { await login() }
    }

    private func login() async {
        stopped = false
        token = nil
        status = "用 115 App 扫码"
        do {
            let token = try await auth.token()
            self.token = token
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                switch try await auth.status(of: token) {
                case .waiting: break
                case .scanned: status = "已扫码，请在手机上确认"
                case .confirmed:
                    try await auth.finish(token)
                    DiagnosticLog.shared.write("p115", "login_done")
                    return done()
                case .expired: return stop("二维码已过期")
                case .canceled: return stop("已取消登录")
                }
            }
        } catch {
            // Leaving the page cancels the request under way.
            if Task.isCancelled { return }
            DiagnosticLog.shared.write("p115", "login_failed", ["error": "\(error)"])
            stop(error.localizedDescription)
        }
    }

    private func stop(_ reason: String) {
        status = reason
        stopped = true
    }
}

/// Baidu's device-code login: approve in the browser, where Baidu may be
/// signed in already, or scan the code with a phone.
struct BaiduLoginView: View {
    let done: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var code: BaiduAuth.DeviceCode?
    @State private var failure: String?
    @State private var attempt = 0

    private let auth = BaiduAuth()

    var body: some View {
        LoginPanel(code: code?.qrcodeURL, stopped: failure != nil) {
            if let failure {
                Text(failure).font(.title3.weight(.semibold))
                Button("刷新授权码") { attempt += 1 }.buttonStyle(PillButtonStyle(kind: .solid))
            } else {
                Text(code?.userCode ?? " ").font(.title2.monospaced().weight(.semibold)).textSelection(.enabled)
                Button("在浏览器中授权") { openURL(code!.pageURL) }
                    .buttonStyle(PillButtonStyle(kind: .solid))
                    .disabled(code == nil)
                Text("也可以用手机扫码授权，完成后自动登录").foregroundStyle(.secondary)
            }
        }
        .task(id: attempt) { await login() }
    }

    private func login() async {
        failure = nil
        code = nil
        do {
            let code = try await auth.deviceCode()
            self.code = code
            while Date.now < code.expiresAt {
                try await Task.sleep(for: code.interval)
                if try await auth.poll(code) {
                    DiagnosticLog.shared.write("baidu", "login_done")
                    return done()
                }
            }
            failure = "授权码已过期"
        } catch {
            if Task.isCancelled { return }
            DiagnosticLog.shared.write("baidu", "login_failed", ["error": "\(error)"])
            failure = error.localizedDescription
        }
    }
}

private struct LoginPanel<Content: View>: View {
    let code: URL?
    /// The code no longer works.
    let stopped: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 14) {
            AsyncImage(url: code) { image in
                image.resizable().interpolation(.none).scaledToFit().padding(14)
            } placeholder: {
                ProgressView().controlSize(.small)
            }
            .opacity(stopped ? 0.15 : 1)
            .frame(width: 200, height: 200)
            .background(.white, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
            .environment(\.colorScheme, .light)
            content()
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}
