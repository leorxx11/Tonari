import SwiftUI
import TonariCore

/// The Tonari server FANZA works are looked up through (docs/SERVER.md):
/// its address, kept in preferences, and token, kept in the keychain.
struct ServerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = UserDefaults.standard.string(forKey: TonariServer.urlKey) ?? ""
    @State private var token = ""
    @State private var hasToken = false

    private var url: URL? {
        URL(string: address.trimmed).flatMap { ["https", "http"].contains($0.scheme) && $0.host() != nil ? $0 : nil }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("地址") {
                    TextField("https://example.com", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("Token") {
                    SecureField(hasToken ? "已保存（留空保留）" : "必填", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } footer: {
                Text("FANZA 作品的番号匹配、资料、评价、预览链接，以及发现页的排行、新作、特价、搜索，都向这台服务器请求；发送的是番号、作品编号、女优编号和搜索词。部署方法见使用说明。")
            }
            .multilineTextAlignment(.trailing)
        }
        .navigationTitle("服务器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("保存", action: save).disabled(url == nil || (!hasToken && token.trimmed.isEmpty))
        }
        .task { hasToken = try! KeychainStore.shared.string(for: TonariServer.tokenKey) != nil }
    }

    private func save() {
        UserDefaults.standard.set(url!.absoluteString, forKey: TonariServer.urlKey)
        if !token.trimmed.isEmpty {
            try! KeychainStore.shared.set(token.trimmed, for: TonariServer.tokenKey)
        }
        dismiss()
    }
}
