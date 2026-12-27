import SwiftUI
import TonariCore

struct RootView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @State private var dropping = false

    var body: some View {
        @Bindable var window = window
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 300)
        } detail: {
            PageStack(root: window.selection)
                .id(window.selection)
        }
        .inspector(isPresented: Binding(get: { window.panel != nil }, set: { if !$0 { window.panel = nil } })) {
            PlayerPanel(panel: window.panel)
                .inspectorColumnWidth(min: 260, ideal: 310, max: 420)
        }
        .frame(minWidth: 800, minHeight: 500)
        .toolbarVisibility(window.gallery == nil && !window.showsPlayer ? .automatic : .hidden, for: .windowToolbar)
        .overlay {
            ZStack {
                if window.showsPlayer { FullPlayer().transition(.move(edge: .bottom)) }
            }
            .animation(.spring(duration: 0.45), value: window.showsPlayer)
        }
        .onChange(of: player.hasCurrent) { _, hasCurrent in if !hasCurrent { window.showsPlayer = false } }
        .overlay {
            if let selection = window.gallery {
                GalleryView(selection: selection) { window.gallery = nil }
            }
        }
        .overlay {
            if dropping { DropHint() }
        }
        .overlay(alignment: .top) {
            NoticeBanner(notices: model.notices).animation(.snappy, value: model.notices.current)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let folders = urls.filter(\.hasDirectoryPath)
            guard !folders.isEmpty, !model.tasks.isBusy else { return false }
            importFolders(folders)
            return true
        } isTargeted: { dropping = $0 }
        .fileImporter(isPresented: $window.pickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFolders(urls) }
        }
        .sheet(item: $window.serverForm) { WebdavFormSheet(server: $0.server) }
        .modifier(WorkPrompts())
    }

    private func importFolders(_ urls: [URL]) {
        Task { await model.importLocalFolders(urls, catalog: .dlsite, database: database, enrichment: enrichment) }
    }
}

private struct DropHint: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down").font(.system(size: 40)).foregroundStyle(Color.seal)
            Text("导入到 DLsite").font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.opacity(0.86), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Color.seal, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
        }
        .padding(12)
        .allowsHitTesting(false)
    }
}

/// Adding a work to a group, removing it and failed playback, asked from
/// wherever in the window they came up.
private struct WorkPrompts: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(item: $model.collectionPicker) { CollectionPickerSheet(member: $0) }
            .alert(
                "移除「\(model.removingWork?.displayTitle ?? "")」？",
                isPresented: Binding(get: { model.removingWork != nil }, set: { if !$0 { model.removingWork = nil } }),
                presenting: model.removingWork
            ) { work in
                Button("移除", role: .destructive) { try! database.removeWork(work.productId) }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("只清除 App 里的记录，原文件不受影响。重新导入可找回。")
            }
            .alert(
                "未找到作品文件",
                isPresented: Binding(get: { model.missingRescanWork != nil }, set: { if !$0 { model.missingRescanWork = nil } }),
                presenting: model.missingRescanWork
            ) { work in
                Button("移除", role: .destructive) {
                    try! database.removeWork(work.productId)
                    model.notices.show("已移除作品")
                }
                Button("保留", role: .cancel) {}
            } message: { work in
                Text("原始位置已找不到「\(work.displayTitle)」的文件夹或文件，是否移除？")
            }
            .alert(
                "无法播放",
                isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })
            ) {} message: {
                Text(player.errorMessage ?? "")
            }
    }
}
