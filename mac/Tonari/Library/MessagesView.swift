import SwiftUI
import TonariCore

/// Background failures and finished jobs, newest first, each with its
/// shortcut when there is one. Opening it marks everything read.
struct MessagesView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(CloudAccounts.self) private var accounts
    @Environment(OfflineDownloads.self) private var offline
    @Environment(\.appDatabase) private var database
    @Environment(\.openSettings) private var openSettings
    @State private var events: [AppEvent] = []

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(events) { event in
                    row(event)
                        .contextMenu {
                            Button("删除", systemImage: "trash") { try! database.dismissEvent(event.id) }
                        }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if events.isEmpty { ContentUnavailableView("暂无消息", systemImage: "bell") }
        }
        .navigationTitle("消息")
        .toolbar {
            Button("清空消息", systemImage: "trash") { try! database.clearEvents() }.disabled(events.isEmpty)
        }
        .onAppear { try! database.markEventsRead() }
        .onDisappear { try! database.markEventsRead() }
        .task {
            await database.observe(AppEvents.all) { events = $0 }
        }
    }

    private func row(_ event: AppEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            severityIcon(event.severity)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.count > 1 ? "\(event.title) ×\(event.count)" : event.title).fontWeight(.medium)
                if !event.detail.isEmpty {
                    Text(event.detail).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                }
                Text(([event.workTitle, event.sourceName].compactMap(\.self) + [event.lastAt.formatted(.relative(presentation: .named))]).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let action = event.actionKey.flatMap(AppEvents.Action.init) { actionButton(action) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .listRow()
        .contentShape(.rect)
    }

    @ViewBuilder private func severityIcon(_ severity: String) -> some View {
        switch AppEvents.Severity(rawValue: severity)! {
        case .error: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.secondary)
        case .info: Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func actionButton(_ action: AppEvents.Action) -> some View {
        switch action {
        case .enrich:
            Button(enrichment.isActive ? "补全中…" : "补全资料") {
                if model.hasServer(for: "补全资料") { Task { await enrichment.runPending(reset: true) } }
            }
            .disabled(enrichment.isActive)
        case .reauth: Button("重新登录") { signIn(.p115) }
        case .baiduReauth: Button("重新登录") { signIn(.baidu) }
        case .backup: Button("去备份") { open(.backup) }
        case .crashReports: Button("查看报告") { open(.general) }
        case .resumeDownloads:
            if offline.paused { Button("继续下载", action: offline.resume) }
        case .libraryUpdate: Button("打开资料更新") { open(.library) }
        }
    }

    private func signIn(_ account: RemoteAccount) {
        accounts.signInAgain(account)
        window.open(.account(account), in: model)
    }

    private func open(_ tab: SettingsTab) {
        window.settingsTab = tab
        openSettings()
    }
}
