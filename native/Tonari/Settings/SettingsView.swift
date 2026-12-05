import SwiftUI
import TonariCore

/// A seal header with the library at a glance, then plain gray symbols. A
/// choice or switch with nothing more to it sits in its row; a value shows on
/// the right only where it's worth a glance (when the last backup and stats
/// refresh ran). Opens as a sheet from the home tab's gear; 消息 sits under
/// the header with the unread count the gear shows too.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @State private var confirmingStats = false
    @State private var unread = 0
    @State private var library = LibrarySummary(works: 0, durationMs: 0, monthListenedMs: 0)
    @AppStorage(Appearance.preferenceKey) private var appearance = Appearance.system
    @AppStorage(PrivacyShield.preferenceKey) private var blur = true
    @AppStorage(Self.statsRefreshedKey) private var statsRefreshedAt = 0.0
    @AppStorage(BackupExport.lastExportedKey) private var lastBackupAt = 0.0

    private static let statsRefreshedKey = "dlsite.statsRefreshedAt"

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.settingsPath) {
            List {
                Section {
                    NavigationLink(value: Route.about) {
                        HStack(spacing: 12) {
                            SealBadge()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tonari").font(.headline)
                                Text("版本 \(AboutView.version) (\(AboutView.build))").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    HStack {
                        summary("作品", Formatting.count(library.works))
                        Divider()
                        summary("总时长", Formatting.hours(ms: library.durationMs))
                        Divider()
                        summary("本月收听", Formatting.hours(ms: library.monthListenedMs))
                    }
                    .padding(.vertical, 2)
                }
                Section {
                    NavigationLink(value: Route.messages) {
                        LabeledContent {
                            if unread > 0 {
                                Text("\(unread)")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.seal, in: .capsule)
                            }
                        } label: {
                            Label { Text("消息") } icon: { SettingsIcon(systemImage: "bell") }
                        }
                    }
                }
                Section("通用") {
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.self) { Label($0.label, systemImage: $0.systemImage) }
                    } label: {
                        Label { Text("外观") } icon: { SettingsIcon(systemImage: "circle.lefthalf.filled") }
                    }
                    .pickerStyle(.menu)
                    .tint(.secondary)
                    row("播放", systemImage: "play", value: nil, route: .playbackSettings)
                    // Hides the app switcher snapshot behind a blur.
                    Toggle(isOn: $blur) {
                        Label { Text("后台模糊") } icon: { SettingsIcon(systemImage: "eye.slash") }
                    }
                }
                Section("账户与服务") {
                    row("网盘", systemImage: "cloud", value: nil, route: .cloudDrives)
                    row("WebDAV", systemImage: "externaldrive.connected.to.line.below", value: nil, route: .webdavServers)
                    row("DLsite", systemImage: "cart", value: nil, route: .dlsiteAccount)
                    row("服务器", systemImage: "server.rack", value: nil, route: .serverSettings)
                    row("翻译", systemImage: "character.bubble", value: nil, route: .translation)
                }
                Section("媒体库") {
                    row("媒体来源", systemImage: "folder", value: nil, route: .mediaSources)
                    row("已移除作品", systemImage: "trash", value: nil, route: .removedWorks)
                    Button { confirmingStats = true } label: {
                        LabeledContent {
                            Text(statsRefreshedAt > 0 ? Date(timeIntervalSince1970: statsRefreshedAt).formatted(.relative(presentation: .named)) : "从未")
                        } label: {
                            Label { Text("更新统计数据") } icon: { SettingsIcon(systemImage: "chart.bar") }
                        }
                    }
                    .tint(.primary)
                    .disabled(model.tasks.isBusy)
                }
                Section("数据") {
                    row(
                        "备份与恢复", systemImage: "externaldrive",
                        value: lastBackupAt > 0 ? Date(timeIntervalSince1970: lastBackupAt).formatted(.relative(presentation: .named)) : nil,
                        route: .backup
                    )
                    row("存储空间", systemImage: "internaldrive", value: nil, route: .storage)
                }
                Section("支持") {
                    row("诊断日志", systemImage: "stethoscope", value: nil, route: .diagnostics)
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("设置")
            .toolbar {
                // Not the confirmation placement: its accent-tinted button would outshine the seal.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成", systemImage: "checkmark") { model.showingSettings = false }
                }
            }
            .appDestinations()
            .safeAreaInset(edge: .bottom) { TaskBanner() }
            .alert("更新统计数据", isPresented: $confirmingStats) {
                Button("取消", role: .cancel) {}
                Button("开始更新", action: refreshAllStats)
            } message: {
                Text("将逐个请求全部作品的售出、评分、收藏、价格和排名（DLsite 作品直连 DLsite，FANZA 作品经服务器），作品多时需要一些时间。确定开始吗？")
            }
            .task {
                await database.observe({ db in
                    (try AppEvents.unreadCount(db), try LibrarySummary.fetch(db))
                }) {
                    unread = $0.0
                    library = $0.1
                }
            }
        }
    }

    private func row(_ title: String, systemImage: String, value: String?, route: Route) -> some View {
        NavigationLink(value: route) {
            LabeledContent {
                if let value { Text(value) }
            } label: {
                Label { Text(title) } icon: { SettingsIcon(systemImage: systemImage) }
            }
        }
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func refreshAllStats() {
        let tasks = model.tasks
        let service = enrichment.service
        Task {
            await tasks.run("更新统计数据", detail: "准备中") {
                let failed = await service.refreshAllStats { done, total in
                    Task { @MainActor in tasks.report("正在更新 \(done)/\(total)…") }
                }
                statsRefreshedAt = Date.now.timeIntervalSince1970
                return failed == 0 ? "统计数据已更新" : "更新完成，\(failed) 个作品失败"
            }
        }
    }
}

/// A plain gray symbol: the seal header carries the page's only color.
struct SettingsIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28)
    }
}

/// The app icon's vermilion seal, drawn from the tab bar glyph.
private struct SealBadge: View {
    var body: some View {
        Image("TabSeal")
            .resizable()
            .padding(6)
            .foregroundStyle(Color.sealInk)
            .frame(width: 52, height: 52)
            .background(.seal, in: .rect(cornerRadius: 12))
    }
}

private nonisolated struct LibrarySummary: Equatable, Sendable {
    let works: Int
    let durationMs: Int
    let monthListenedMs: Int

    static func fetch(_ db: Database) throws -> LibrarySummary {
        let row = try Row.fetchOne(db, sql: """
            SELECT COUNT(DISTINCT w.product_id) AS works, COALESCE(SUM(t.duration_ms), 0) AS duration
            FROM works w LEFT JOIN tracks t ON t.work_id = w.product_id
            WHERE w.is_removed = 0
            """)!
        return LibrarySummary(works: row["works"], durationMs: row["duration"], monthListenedMs: try ListenStats.fetch(db).monthMs)
    }
}
