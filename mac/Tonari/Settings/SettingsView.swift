import SwiftUI
import TonariCore

enum SettingsTab {
    case general, playback, cloud, sources, server, translation, library, storage, backup
}

struct SettingsView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        @Bindable var window = window
        TabView(selection: $window.settingsTab) {
            Tab("通用", systemImage: "gearshape", value: SettingsTab.general) { GeneralSettings() }
            Tab("播放", systemImage: "play", value: SettingsTab.playback) { PlaybackSettings() }
            Tab("网盘", systemImage: "cloud", value: SettingsTab.cloud) { CloudSettings() }
            Tab("来源", systemImage: "folder", value: SettingsTab.sources) { SourceSettings() }
            Tab("服务器", systemImage: "server.rack", value: SettingsTab.server) { ServerSettings() }
            Tab("翻译", systemImage: "character.bubble", value: SettingsTab.translation) { TranslationSettings() }
            Tab("资料", systemImage: "arrow.triangle.2.circlepath", value: SettingsTab.library) { LibrarySettings() }
            Tab("存储", systemImage: "internaldrive", value: SettingsTab.storage) { StorageSettings() }
            Tab("备份", systemImage: "archivebox", value: SettingsTab.backup) { BackupSettings() }
        }
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .top) {
            if window.usesSettings { NoticeBanner(notices: model.notices).animation(.snappy, value: model.notices.current) }
        }
        .onChange(of: appearsActive, initial: true) { window.usesSettings = appearsActive }
        .onDisappear { window.usesSettings = false }
    }
}

private struct GeneralSettings: View {
    @AppStorage(Appearance.preferenceKey) private var appearance = Appearance.system

    var body: some View {
        Form {
            Picker("外观", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.label) }
            }
            DiagnosticSections()
        }
        .formStyle(.grouped)
    }
}

private struct PlaybackSettings: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        @Bindable var prefs = player.prefs
        Form {
            Picker("快进 / 快退步长", selection: $prefs.seekStep) {
                ForEach(PlayerPrefs.seekStepPresets, id: \.self) { Text("\($0) 秒") }
            }
            Toggle("睡眠定时到点后播完当前曲目", isOn: $prefs.sleepFinishCurrentTrack)
        }
        .formStyle(.grouped)
    }
}

/// The Tonari server DLsite is read through (docs/SERVER.md): its address,
/// kept in preferences, and token, kept in the keychain.
private struct ServerSettings: View {
    @Environment(EnrichmentQueue.self) private var enrichment
    @AppStorage(TonariServer.urlKey) private var savedAddress = ""
    @State private var address = ""
    @State private var token = ""
    @State private var hasToken = false

    private var url: URL? {
        URL(string: address.trimmed).flatMap { ["https", "http"].contains($0.scheme) && $0.host() != nil ? $0 : nil }
    }

    private var changed: Bool {
        address.trimmed != savedAddress || !token.trimmed.isEmpty
    }

    var body: some View {
        Form {
            TextField("地址", text: $address, prompt: Text(verbatim: "https://example.com"))
            SecureField("Token", text: $token, prompt: Text(hasToken ? "已保存" : "必填"))
            HStack {
                Spacer()
                Button("保存", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(!changed || url == nil || (!hasToken && token.trimmed.isEmpty))
            }
        }
        .formStyle(.grouped)
        .task {
            address = savedAddress
            // The address is only ever saved along with a token.
            hasToken = !savedAddress.isEmpty
        }
    }

    private func save() {
        if !token.trimmed.isEmpty {
            try! KeychainStore.shared.set(token.trimmed, for: TonariServer.tokenKey)
        }
        savedAddress = url!.absoluteString
        address = savedAddress
        token = ""
        hasToken = true
        // Works imported before the server was set are still waiting.
        Task { await enrichment.runPending(reset: true) }
    }
}
