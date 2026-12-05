import SwiftUI
import TonariCore

/// Unified update hub for library metadata and fast-changing stats:
/// pending first-time enrichment, pausable/resumable parser-version upgrades,
/// batched stats refresh, and per-catalog full metadata refresh.
struct LibraryUpdateView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @AppStorage(LibraryUpdate.statsRefreshedKey) private var statsRefreshedAt = 0.0
    @State private var counts = LibraryUpdateCounts()
    @State private var confirmingCatalog: Catalog?
    @State private var confirmingDismiss = false

    var body: some View {
        List {
            if hasMetadataWork {
                Section("资料") {
                    if enrichment.isActive {
                        ProgressRow("正在补全", done: enrichment.done, total: enrichment.total)
                    } else if counts.pendingTotal > 0 {
                        ActionRow("补全资料", value: "\(counts.pendingTotal) 部") {
                            Task { await enrichment.runPending(reset: true) }
                        }
                    }
                    if enrichment.isUpgrading {
                        ProgressRow("正在更新", done: enrichment.upgradeDone, total: enrichment.upgradeTotal)
                        ActionRow(enrichment.upgradePausing ? "正在暂停…" : "暂停") { enrichment.pauseUpgrade() }
                            .disabled(enrichment.upgradePausing)
                    } else if counts.outdatedTotal > 0 {
                        ActionRow(enrichment.upgradeDone > 0 ? "继续更新" : "更新到新版解析", value: "\(counts.outdatedTotal) 部") {
                            startOutdatedUpgrade()
                        }
                        .disabled(model.tasks.isBusy)
                        .contextMenu {
                            Button("忽略剩余", systemImage: "xmark", role: .destructive) { confirmingDismiss = true }
                        }
                    }
                }
            }
            if !enrichment.isUpgrading && !enrichment.upgradeFailedIds.isEmpty {
                Section {
                    NavigationLink {
                        UpgradeFailuresView(ids: enrichment.upgradeFailedIds, retry: startOutdatedUpgrade) { confirmingDismiss = true }
                    } label: {
                        LabeledContent("失败", value: "\(enrichment.upgradeFailedIds.count) 部")
                    }
                }
            }
            Section("统计数据") {
                ActionRow(
                    "更新统计数据",
                    value: statsRefreshedAt > 0 ? Date(timeIntervalSince1970: statsRefreshedAt).formatted(.relative(presentation: .named)) : "从未",
                    action: refreshAllStats
                )
                .disabled(model.tasks.isBusy || counts.enrichedTotal == 0)
            }
            Section("全部刷新") {
                fullRefreshRow(.dlsite, count: counts.enrichedDLsite)
                fullRefreshRow(.fanza, count: counts.enrichedFanza)
            }
        }
        .navigationTitle("资料更新")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { TaskBanner() }
        .alert(
            confirmingCatalog.map { "刷新全部 \($0.label) 作品资料" } ?? "",
            isPresented: Binding(get: { confirmingCatalog != nil }, set: { if !$0 { confirmingCatalog = nil } })
        ) {
            Button("取消", role: .cancel) {}
            Button("开始刷新") {
                guard let catalog = confirmingCatalog else { return }
                confirmingCatalog = nil
                enrichment.startFullRefresh(catalog: catalog, notices: model.notices)
            }
        } message: {
            if let catalog = confirmingCatalog {
                let count = catalog == .dlsite ? counts.enrichedDLsite : counts.enrichedFanza
                Text("将重新获取 \(count) 部 \(catalog.label) 作品的资料（\(catalog == .fanza ? "经服务器" : "直连 DLsite")），图片地址变了会自动重下图片，标题或简介变了会清掉对应译文。随时可暂停并在之后续传。")
            }
        }
        .alert("忽略剩余待更新作品", isPresented: $confirmingDismiss) {
            Button("取消", role: .cancel) {}
            Button("忽略", role: .destructive) { enrichment.dismissOutdated() }
        } message: {
            Text("将剩余 \(counts.outdatedTotal) 部作品标记为当前版本。若作品已在站点下架，忽略后不会再反复重试。")
        }
        .task {
            await database.observe({ try LibraryUpdateCounts.fetch($0, documents: .documentsDirectory) }) {
                counts = $0
            }
        }
    }

    /// Something to fill in or bring up to date, or under way.
    private var hasMetadataWork: Bool {
        counts.pendingTotal > 0 || counts.outdatedTotal > 0 || enrichment.isActive || enrichment.isUpgrading
    }

    private func fullRefreshRow(_ catalog: Catalog, count: Int) -> some View {
        ActionRow("刷新 \(catalog.label) 资料", value: "\(count) 部") {
            if catalog == .fanza, !TonariServer.isConfigured {
                model.notices.show("刷新 FANZA 作品前，请先在「设置 → 服务器」填写地址和 token", .failure)
                return
            }
            confirmingCatalog = catalog
        }
        .disabled(count == 0 || enrichment.isUpgrading || model.tasks.isBusy)
    }

    private func startOutdatedUpgrade() {
        if counts.outdatedFanza > 0 && counts.outdatedDLsite == 0 && !TonariServer.isConfigured {
            model.notices.show("更新 FANZA 作品前，请先在「设置 → 服务器」填写地址和 token", .failure)
            return
        }
        enrichment.startUpgrade(notices: model.notices)
    }

    private func refreshAllStats() {
        let tasks = model.tasks
        let service = enrichment.service
        Task {
            await tasks.run("更新统计数据", detail: "准备中") {
                let result = await service.refreshAllStats { done, total in
                    Task { @MainActor in tasks.report("正在批量更新 \(done)/\(total)…") }
                }
                if result.updated > 0 {
                    statsRefreshedAt = Date.now.timeIntervalSince1970
                }
                if result.total == 0 { return "没有可更新统计数据的作品" }
                return result.failed == 0
                    ? "已更新 \(result.updated) 部作品的统计数据"
                    : "已更新 \(result.updated)/\(result.total) 部，\(result.failed) 部失败"
            }
        }
    }
}

/// The works the last update couldn't bring up to date: retry them, or let
/// them be.
private struct UpgradeFailuresView: View {
    let ids: [String]
    let retry: () -> Void
    let dismiss: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                ForEach(ids, id: \.self) { Text($0).monospacedDigit() }
            }
            Section {
                ActionRow("重试", action: retry)
                    .disabled(model.tasks.isBusy)
                Button("忽略", role: .destructive) { dismiss() }
            }
        }
        .navigationTitle("失败")
        .navigationBarTitleDisplayMode(.inline)
    }
}
