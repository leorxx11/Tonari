import SwiftUI
import TonariCore

/// Bringing the library's metadata and numbers up to date, and the works
/// removed from it.
struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @AppStorage(LibraryUpdate.statsRefreshedKey) private var statsRefreshedAt = 0.0
    @State private var counts = LibraryUpdateCounts()
    @State private var refreshing: Catalog?
    @State private var confirmingDismiss = false
    @State private var removed: [Work] = []
    @State private var forgetting: Work?

    var body: some View {
        Form {
            if hasMetadataWork { metadataSection }
            Section {
                LabeledContent {
                    Button("更新") { model.refreshAllStats(with: enrichment) }
                        .disabled(model.tasks.isBusy || counts.enrichedTotal == 0)
                } label: {
                    Text("评分、销量和排名")
                    Text(statsRefreshedAt > 0 ? "\(Date(timeIntervalSince1970: statsRefreshedAt).formatted(.relative(presentation: .named)))更新" : "还没有更新过")
                }
                refreshRow(.dlsite, count: counts.enrichedDLsite)
                refreshRow(.fanza, count: counts.enrichedFanza)
            } footer: {
                RunningTask().frame(maxWidth: .infinity, alignment: .leading)
            }
            if !removed.isEmpty {
                Section("已移除的作品") {
                    ForEach(removed) { work in
                        LabeledContent {
                            Button("重新导入") { reimport(work) }.disabled(model.tasks.isBusy)
                            Button("彻底移除…") { forgetting = work }
                        } label: {
                            Text(work.displayTitle).lineLimit(1)
                            Text(work.productId)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: removed.isEmpty ? nil : 420)
        .alert(
            "刷新全部 \(refreshing?.label ?? "") 作品资料？",
            isPresented: Binding(get: { refreshing != nil }, set: { if !$0 { refreshing = nil } }), presenting: refreshing
        ) { catalog in
            Button("开始刷新") { enrichment.startFullRefresh(catalog: catalog, notices: model.notices) }
            Button("取消", role: .cancel) {}
        } message: { catalog in
            let count = catalog == .dlsite ? counts.enrichedDLsite : counts.enrichedFanza
            Text("将重新获取 \(count) 部作品的资料，标题或简介变了会清掉对应译文。可以随时暂停。")
        }
        .alert("忽略剩余待更新作品？", isPresented: $confirmingDismiss) {
            Button("忽略", role: .destructive) { enrichment.dismissOutdated() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("剩余 \(counts.outdatedTotal) 部作品保留现有资料，不再重试。")
        }
        .alert(
            "彻底移除「\(forgetting?.displayTitle ?? "")」？",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting
        ) { work in
            Button("彻底移除", role: .destructive) {
                try! database.deleteWorkPermanently(work.productId)
                Task { await WorkImages.prune(database) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("会永久删除它的移除记录，下次导入会作为新作品加入。")
        }
        .task {
            await database.observe({ try LibraryUpdateCounts.fetch($0, documents: .appData) }) { counts = $0 }
        }
        .task {
            await database.observe(SourceQueries.removedWorks) { removed = $0 }
        }
    }

    /// Something to fill in or bring up to date, or under way.
    private var hasMetadataWork: Bool {
        counts.pendingTotal > 0 || counts.outdatedTotal > 0 || enrichment.isActive || enrichment.isUpgrading
    }

    private var metadataSection: some View {
        Section {
            if enrichment.isActive {
                progress("正在补全资料", done: enrichment.done, total: enrichment.total)
            } else if counts.pendingTotal > 0 {
                LabeledContent("\(counts.pendingTotal) 部作品还没有资料") {
                    Button("补全") {
                        if model.hasServer(for: "补全资料") { Task { await enrichment.runPending(reset: true) } }
                    }
                }
            }
            if enrichment.isUpgrading {
                progress("正在更新资料", done: enrichment.upgradeDone, total: enrichment.upgradeTotal)
                HStack {
                    Spacer()
                    Button(enrichment.upgradePausing ? "正在暂停…" : "暂停") { enrichment.pauseUpgrade() }
                        .disabled(enrichment.upgradePausing)
                }
            } else if counts.outdatedTotal > 0 {
                LabeledContent {
                    Button("忽略…") { confirmingDismiss = true }
                    Button(enrichment.upgradeFailedIds.isEmpty ? "更新" : "重试") {
                        if model.hasServer(for: "更新资料") { enrichment.startUpgrade(notices: model.notices) }
                    }
                    .disabled(model.tasks.isBusy)
                } label: {
                    Text("\(counts.outdatedTotal) 部作品的资料可以更新")
                    if !enrichment.upgradeFailedIds.isEmpty {
                        Text("上次失败：\(enrichment.upgradeFailedIds.joined(separator: "、"))").textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func progress(_ title: String, done: Int, total: Int) -> some View {
        ProgressView(value: Double(done), total: Double(max(total, 1))) {
            Text(title)
        } currentValueLabel: {
            Text("\(done) / \(total)").monospacedDigit()
        }
    }

    private func refreshRow(_ catalog: Catalog, count: Int) -> some View {
        LabeledContent {
            Button("刷新…") {
                if model.hasServer(for: "刷新资料") { refreshing = catalog }
            }
            .disabled(count == 0 || enrichment.isUpgrading || model.tasks.isBusy)
        } label: {
            Text("全部 \(catalog.label) 资料")
            Text("\(count) 部")
        }
    }

    private func reimport(_ work: Work) {
        Task {
            await model.tasks.run("重新导入作品", detail: work.productId) {
                _ = try await model.reimport(work, database: database)
                return "已重新导入 \(work.displayTitle)"
            }
        }
    }
}
