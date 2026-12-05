import SwiftUI
import TonariCore

/// Imported sources with per-source incremental check ("检查新增"), pausable
/// batch file rescan ("重扫全部作品文件"), and deletion.
struct MediaSourcesView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @State private var sources: [SourceQueries.Source] = []
    @State private var deleting: SourceQueries.Source?
    @State private var rescanning: SourceQueries.Source?

    private var sync: SourceSyncController { model.sourceSync }

    var body: some View {
        List {
            if let rescan = sync.rescan {
                Section("文件重扫") {
                    rescanCard(rescan)
                }
            }
            if !sources.isEmpty {
                Section {
                    ForEach(sources) { source in
                        sourceRow(source)
                    }
                }
            }
        }
        .overlay {
            if sources.isEmpty {
                ContentUnavailableView("还没有导入任何来源", systemImage: "folder")
            }
        }
        .navigationTitle("媒体来源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !sources.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全部检查") {
                        Task { await sync.syncSources(sources.map(\.folder), tasks: model.tasks, enrichment: enrichment) }
                    }
                    .disabled(model.tasks.isBusy || sync.isRescanRunning)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { TaskBanner() }
        .alert("重扫全部作品文件", isPresented: Binding(get: { rescanning != nil }, set: { if !$0 { rescanning = nil } })) {
            Button("取消", role: .cancel) {}
            Button("开始重扫") {
                let source = rescanning!
                rescanning = nil
                sync.startRescan(of: source.folder)
            }
        } message: {
            if let rescanning {
                Text("将逐部重新读取「\(rescanning.folder.displayName)」下 \(rescanning.workCount) 个作品内的文件（适用于网盘文件改名或增删文件），过程中可随时暂停并继续。确定开始吗？")
            }
        }
        .alert("删除来源", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if sync.rescan?.folder.id == deleting!.id { sync.cancelRescan() }
                try! database.deleteSource(deleting!.id)
            }
        } message: {
            if let deleting {
                Text(deleting.workCount == 0
                    ? "将移除来源「\(deleting.folder.displayName)」。确定？"
                    : "将移除来源「\(deleting.folder.displayName)」及其下 \(deleting.workCount) 个作品（含播放记录、收藏），不可恢复。确定？")
            }
        }
        .sheet(isPresented: Binding(
            get: { !sync.pendingMissingWorks.isEmpty },
            set: { if !$0 { sync.pendingMissingWorks = [] } }
        )) {
            MissingWorksSheet(works: sync.pendingMissingWorks)
        }
        .task {
            await database.observe(SourceQueries.all) { sources = $0 }
        }
    }

    private func sourceRow(_ source: SourceQueries.Source) -> some View {
        let busy = model.tasks.isBusy || sync.isRescanRunning
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Label(source.folder.displayName, systemImage: source.folder.type == "local" ? "folder" : "icloud")
                Text(subtitle(source))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                Button("检查新增", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await sync.syncSources([source.folder], tasks: model.tasks, enrichment: enrichment) }
                }
                .disabled(busy)
                Button("重扫全部作品文件", systemImage: "arrow.clockwise") {
                    rescanning = source
                }
                .disabled(busy || source.workCount == 0)
                Divider()
                Button("删除来源", systemImage: "trash", role: .destructive) { deleting = source }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .swipeActions(edge: .leading) {
            Button("检查新增", systemImage: "arrow.triangle.2.circlepath") {
                Task { await sync.syncSources([source.folder], tasks: model.tasks, enrichment: enrichment) }
            }
            .tint(.blue)
            .disabled(busy)
        }
        .swipeActions(edge: .trailing) {
            Button("删除", systemImage: "trash", role: .destructive) { deleting = source }
        }
        .contextMenu {
            Button("检查新增", systemImage: "arrow.triangle.2.circlepath") {
                Task { await sync.syncSources([source.folder], tasks: model.tasks, enrichment: enrichment) }
            }
            .disabled(busy)
            Button("重扫全部作品文件", systemImage: "arrow.clockwise") {
                rescanning = source
            }
            .disabled(busy || source.workCount == 0)
            Divider()
            Button("删除来源", systemImage: "trash", role: .destructive) { deleting = source }
        }
    }

    private func rescanCard(_ rescan: SourceSyncController.RescanState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rescan.folder.displayName).font(.body.weight(.medium)).lineLimit(1)
                    if rescan.isRunning {
                        let status = rescan.isPausing
                            ? "正在暂停…"
                            : "\(rescan.current ?? "准备中") · \(rescan.done)/\(rescan.total)"
                        Text(status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text("\(rescan.pauseReason ?? "已暂停") · \(rescan.done)/\(rescan.total)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }
                }
                Spacer()
                if rescan.isRunning {
                    Button("暂停") { sync.pauseRescan() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(rescan.isPausing)
                } else {
                    HStack(spacing: 8) {
                        Button("取消", role: .destructive) { sync.cancelRescan() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("继续") { sync.resumeRescan() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(model.tasks.isBusy)
                    }
                }
            }
            ProgressView(value: Double(rescan.done), total: Double(max(rescan.total, 1)))
        }
        .padding(.vertical, 2)
    }

    private func subtitle(_ source: SourceQueries.Source) -> String {
        var parts = [Self.label(source.folder.type), source.folder.catalog.label, "\(source.workCount) 部"]
        if let scanned = source.folder.lastScannedAt {
            parts.append("上次扫描 \(scanned.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }

    static func label(_ type: String) -> String {
        switch type {
        case "local": "本地"
        case "webdav": "WebDAV"
        case "p115": "115 网盘"
        case "gdrive": GDriveClient.sourceName
        case "baidu": BaiduClient.sourceName
        default: type
        }
    }
}

/// Shown after a source check or batch rescan finds works that are no longer
/// present in their source; lets the user pick which ones to remove.
private struct MissingWorksSheet: View {
    let works: [Work]

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>

    init(works: [Work]) {
        self.works = works
        _selected = State(initialValue: Set(works.map(\.productId)))
    }

    var body: some View {
        NavigationStack {
            List(works) { work in
                Button {
                    if selected.contains(work.productId) {
                        selected.remove(work.productId)
                    } else {
                        selected.insert(work.productId)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected.contains(work.productId) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(work.productId) ? Color.seal : .secondary)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(work.displayTitle).lineLimit(2)
                            Text(work.productId).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("已不在原位置（\(works.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部保留") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("移除所选 (\(selected.count))", role: .destructive) {
                        for id in selected {
                            try! database.removeWork(id)
                        }
                        model.notices.show("已从媒体库移除 \(selected.count) 部作品")
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }
}

/// Tombstoned works: reimport brings one back; deleting forgets it so the
/// next import adds it as new.
struct RemovedWorksView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var works: [Work] = []
    @State private var forgetting: Work?

    var body: some View {
        List(works) { work in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(work.displayTitle).lineLimit(2)
                    Text("\(work.productId) · 快照已清除").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新导入", systemImage: "arrow.clockwise") {
                    Task {
                        await model.tasks.run("重新导入作品", detail: work.productId) {
                            _ = try await model.reimport(work, database: database)
                            return "已重新导入 \(work.displayTitle)"
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(model.tasks.isBusy)
                Button("彻底移除", systemImage: "trash", role: .destructive) { forgetting = work }
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        }
        .overlay {
            if works.isEmpty {
                ContentUnavailableView("没有已移除作品", systemImage: "trash")
            }
        }
        .safeAreaInset(edge: .bottom) { TaskBanner() }
        .navigationTitle("已移除作品")
        .navigationBarTitleDisplayMode(.inline)
        .alert("彻底移除", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("取消", role: .cancel) {}
            Button("彻底移除", role: .destructive) {
                try! database.deleteWorkPermanently(forgetting!.productId)
            }
        } message: {
            if let forgetting {
                Text("将永久删除「\(forgetting.displayTitle)」的移除记录。下次导入会作为新作品加入。确定？")
            }
        }
        .task {
            await database.observe(SourceQueries.removedWorks) { works = $0 }
        }
    }
}
