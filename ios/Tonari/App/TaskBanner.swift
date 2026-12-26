import SwiftUI

/// Progress of the running library task, pinned above the bottom edge.
struct TaskBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment

    var body: some View {
        if let running = model.tasks.running {
            banner(running.title, running.detail)
        } else if let rescan = model.sourceSync.rescan, rescan.isRunning {
            banner(
                rescan.isPausing ? "正在暂停重扫…" : "重扫文件 \(rescan.done + 1)/\(rescan.total)",
                rescan.current ?? rescan.folder.displayName
            )
        } else if let current = enrichment.upgradeCurrent {
            banner(
                enrichment.upgradePausing ? "正在暂停更新…" : "更新资料 \(enrichment.upgradeDone + 1)/\(enrichment.upgradeTotal)",
                current
            )
        } else if let current = enrichment.current {
            banner("补全资料 \(enrichment.done + 1)/\(enrichment.total)", current)
        }
    }

    private func banner(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}
