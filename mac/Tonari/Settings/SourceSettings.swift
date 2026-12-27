import SwiftUI
import TonariCore

/// Imported sources: checking them for new works, rescanning the files of
/// every work, and removing one.
struct SourceSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @State private var sources: [SourceQueries.Source] = []
    @State private var rescanning: SourceQueries.Source?
    @State private var deleting: SourceQueries.Source?

    private var sync: SourceSyncController { model.sourceSync }
    private var isBusy: Bool { model.tasks.isBusy || sync.isRescanRunning }

    var body: some View {
        Form {
            if let rescan = sync.rescan { rescanSection(rescan) }
            Section {
                ForEach(sources) { source in
                    LabeledContent {
                        Text("\(source.workCount) 部作品").monospacedDigit()
                        Menu("操作", systemImage: "ellipsis") { actions(source) }
                            .labelStyle(.iconOnly)
                            .menuStyle(.button)
                            .buttonStyle(.borderless)
                            .menuIndicator(.hidden)
                            .fixedSize()
                    } label: {
                        Label(source.folder.displayName, systemImage: source.folder.isRemote ? "cloud" : "folder")
                    }
                    .contextMenu { actions(source) }
                }
            } footer: {
                if !sources.isEmpty {
                    HStack(spacing: 10) {
                        RunningTask()
                        Spacer(minLength: 0)
                        Button("全部检查新增") { check(sources) }.disabled(isBusy)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 380)
        .overlay {
            if sources.isEmpty { ContentUnavailableView("还没有导入任何来源", systemImage: "folder") }
        }
        .alert(
            "重扫「\(rescanning?.folder.displayName ?? "")」？",
            isPresented: Binding(get: { rescanning != nil }, set: { if !$0 { rescanning = nil } }), presenting: rescanning
        ) { source in
            Button("开始重扫") { sync.startRescan(of: source.folder) }
            Button("取消", role: .cancel) {}
        } message: { source in
            Text("重新读取 \(source.workCount) 个作品里的文件，适合文件改名或增删之后用。可以随时暂停。")
        }
        .alert(
            "删除来源「\(deleting?.folder.displayName ?? "")」？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { source in
            Button("删除", role: .destructive) {
                if sync.rescan?.folder.id == source.id { sync.cancelRescan() }
                try! database.deleteSource(source.id)
                Task { await WorkImages.prune(database) }
            }
            Button("取消", role: .cancel) {}
        } message: { source in
            Text(source.workCount == 0 ? "原文件不受影响。" : "\(source.workCount) 个作品（含播放记录、收藏）会一起移除，不可恢复。原文件不受影响。")
        }
        .sheet(isPresented: Binding(
            get: { !sync.pendingMissingWorks.isEmpty }, set: { if !$0 { sync.pendingMissingWorks = [] } }
        )) {
            MissingWorksSheet(works: sync.pendingMissingWorks)
        }
        .task {
            await database.observe(SourceQueries.all) { sources = $0 }
        }
    }

    private func rescanSection(_ rescan: SourceSyncController.RescanState) -> some View {
        Section {
            ProgressView(value: Double(rescan.done), total: Double(rescan.total)) {
                Text(rescan.isRunning ? "正在重扫「\(rescan.folder.displayName)」" : "重扫已暂停")
            } currentValueLabel: {
                Text("\(rescan.done) / \(rescan.total)").monospacedDigit()
            }
            HStack {
                Spacer()
                if rescan.isRunning {
                    Button(rescan.isPausing ? "正在暂停…" : "暂停") { sync.pauseRescan() }.disabled(rescan.isPausing)
                } else {
                    Button("取消重扫") { sync.cancelRescan() }
                    Button("继续") { sync.resumeRescan() }.disabled(model.tasks.isBusy)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ source: SourceQueries.Source) -> some View {
        Button("检查新增", systemImage: "arrow.triangle.2.circlepath") { check([source]) }.disabled(isBusy)
        Button("重扫全部作品文件…", systemImage: "arrow.clockwise") { rescanning = source }
            .disabled(isBusy || source.workCount == 0)
        Divider()
        Button("删除来源…", systemImage: "trash", role: .destructive) { deleting = source }
    }

    private func check(_ sources: [SourceQueries.Source]) {
        Task { await sync.syncSources(sources.map(\.folder), tasks: model.tasks, enrichment: enrichment) }
    }
}

/// What the task running now is at, for pages whose buttons start one.
struct RunningTask: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let running = model.tasks.running {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(running.detail).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Works a check or rescan no longer found in their source, to pick which to
/// remove.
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
        VStack(spacing: 0) {
            Text("\(works.count) 部作品已不在原位置").font(.headline).padding(14)
            Divider()
            List(works) { work in
                Toggle(isOn: Binding(get: { selected.contains(work.productId) }, set: { on in
                    if on { selected.insert(work.productId) } else { selected.remove(work.productId) }
                })) {
                    Text(work.displayTitle).lineLimit(1)
                    Text(work.productId)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("全部保留", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("移除所选（\(selected.count)）", role: .destructive) {
                    for id in selected { try! database.removeWork(id) }
                    model.notices.show("已移除 \(selected.count) 部作品")
                    dismiss()
                }
                .disabled(selected.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460, height: 400)
    }
}
