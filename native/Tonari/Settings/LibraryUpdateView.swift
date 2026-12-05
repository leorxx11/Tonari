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
            Section("资料补全与升级") {
                if counts.pendingTotal > 0 || enrichment.isActive {
                    pendingRow
                }
                if enrichment.isUpgrading {
                    upgradingRow
                } else if counts.outdatedTotal > 0 {
                    outdatedRow
                }
                if !enrichment.isUpgrading && !enrichment.upgradeFailedIds.isEmpty {
                    failedSummaryRow
                }
                if counts.pendingTotal == 0 && counts.outdatedTotal == 0 && !enrichment.isActive && !enrichment.isUpgrading {
                    Label {
                        Text("全部作品资料已是最新")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            }

            Section("统计数据") {
                LabeledContent("上次更新") {
                    Text(statsRefreshedAt > 0 ? Date(timeIntervalSince1970: statsRefreshedAt).formatted(.relative(presentation: .named)) : "从未")
                }
                Button(action: refreshAllStats) {
                    Label("立即更新统计数据", systemImage: "chart.bar")
                }
                .disabled(model.tasks.isBusy || counts.enrichedTotal == 0)
            }

            Section("全量刷新资料") {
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

    private var pendingRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("待补全资料").font(.body.weight(.medium))
                    Text(breakdown(dlsite: counts.pendingDLsite, fanza: counts.pendingFanza))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(enrichment.isActive ? "补全中…" : "立即补全") {
                    Task { await enrichment.runPending(reset: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(enrichment.isActive)
            }
            if enrichment.isActive, let current = enrichment.current {
                ProgressView(value: Double(enrichment.done), total: Double(max(enrichment.total, 1)))
                Text("正在补全 \(current)（\(enrichment.done + 1)/\(enrichment.total)）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }

    private var upgradingRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(enrichment.upgradePausing ? "正在暂停更新…" : "正在更新资料")
                        .font(.body.weight(.medium))
                    if let current = enrichment.upgradeCurrent {
                        Text("\(current) · \(enrichment.upgradeDone)/\(enrichment.upgradeTotal)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer()
                Button("暂停") { enrichment.pauseUpgrade() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(enrichment.upgradePausing)
            }
            ProgressView(value: Double(enrichment.upgradeDone), total: Double(max(enrichment.upgradeTotal, 1)))
        }
        .padding(.vertical, 2)
    }

    private var outdatedRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("待更新资料 · \(counts.outdatedTotal) 部").font(.body.weight(.medium))
                    Text(breakdown(dlsite: counts.outdatedDLsite, fanza: counts.outdatedFanza))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(upgradeButtonTitle) {
                    startOutdatedUpgrade()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.tasks.isBusy)
            }
            Button("忽略剩余项", role: .destructive) { confirmingDismiss = true }
                .font(.caption)
        }
        .padding(.vertical, 2)
    }

    private var failedSummaryRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("上次更新有 \(enrichment.upgradeFailedIds.count) 部失败", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.orange)
            Text(enrichment.upgradeFailedIds.prefix(8).joined(separator: "、") + (enrichment.upgradeFailedIds.count > 8 ? " 等" : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func fullRefreshRow(_ catalog: Catalog, count: Int) -> some View {
        Button {
            if catalog == .fanza, !TonariServer.isConfigured {
                model.notices.show("刷新 FANZA 作品前，请先在「设置 → 服务器」填写地址和 token", .failure)
                return
            }
            confirmingCatalog = catalog
        } label: {
            LabeledContent {
                Text("\(count) 部").foregroundStyle(.secondary)
            } label: {
                Label("刷新全部 \(catalog.label) 资料", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .tint(.primary)
        .disabled(count == 0 || enrichment.isUpgrading || model.tasks.isBusy)
    }

    private var upgradeButtonTitle: String {
        if !enrichment.upgradeFailedIds.isEmpty { return "重试" }
        return enrichment.upgradeDone > 0 ? "继续更新" : "开始更新"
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

    private func breakdown(dlsite: Int, fanza: Int) -> String {
        var parts: [String] = []
        if dlsite > 0 { parts.append("DLsite \(dlsite) 部") }
        if fanza > 0 { parts.append("FANZA \(fanza) 部") }
        return parts.isEmpty ? "共 0 部" : parts.joined(separator: " · ")
    }
}
