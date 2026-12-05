import SwiftUI
import TonariCore

/// A catalog's works as a wall, reached from the library tab's DLsite or
/// FANZA row (both catalogs from home's 最近添加): three layouts, sort,
/// source filter, random and imports.
struct WorksView: View {
    let catalog: Catalog?

    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    /// Saved only along with a token, so it alone tells the server is set.
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""
    @State private var works: [Work] = []
    @State private var trackCounts: [String: Int] = [:]
    @State private var remoteIds: Set<String> = []
    @State private var pickingFolder = false
    @State private var importCatalog = Catalog.dlsite
    @State private var confirmingRefresh = false

    var body: some View {
        WorkCollectionView(works: works, trackCounts: trackCounts, remoteIds: remoteIds, posters: catalog == .fanza)
            .overlay { emptyState }
            .navigationTitle(catalog?.label ?? "作品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                Task { await model.importLocalFolder(url, catalog: importCatalog, database: database, enrichment: enrichment) }
            }
            .safeAreaInset(edge: .bottom) { TaskBanner() }
            .alert("刷新全部作品的资料", isPresented: $confirmingRefresh) {
                Button("取消", role: .cancel) {}
                Button("开始刷新") { refreshAll(catalog!) }
            } message: {
                Text("将逐个重新获取这面墙上 \(works.count) 部作品的资料（\(catalog == .fanza ? "经服务器" : "直连 DLsite")），图片地址变了的会重新下载图片；简介或标题变了的译文会清掉。作品多时需要一些时间，确定开始吗？")
            }
            .task(id: QueryKey(sort: sort, source: model.source)) {
                let request = WorkQueries.library(sort: sort, source: model.source, catalog: catalog)
                await database.observe({ try request.fetchAll($0) }) { works = $0 }
            }
            .task {
                await database.observe({ db in
                    (try WorkQueries.trackCounts(db), try WorkQueries.remoteFolderIds(db))
                }) {
                    trackCounts = $0.0
                    remoteIds = $0.1
                }
            }
    }

    /// FANZA's own; DLsite's also orders the wall of both.
    private var sort: WorkSort {
        catalog == .fanza ? model.fanzaSort : model.sort
    }

    private func select(_ field: WorkSortField) {
        if catalog == .fanza {
            model.fanzaSort = model.fanzaSort.selecting(field)
        } else {
            model.sort = model.sort.selecting(field)
        }
    }

    /// Works still missing metadata or their cover.
    private var pendingEnrichment: Int {
        works.count { MetadataEnrichment.needsEnrichment($0, documents: .documentsDirectory) }
    }

    private struct QueryKey: Equatable {
        let sort: WorkSort
        let source: SourceFilter
    }

    @ViewBuilder private var emptyState: some View {
        if works.isEmpty {
            switch catalog {
            case .dlsite:
                ContentUnavailableView {
                    Label("还没有 DLsite 作品", systemImage: "headphones")
                } description: {
                    Text("导入文件夹名含 RJ 编号的文件夹，例如 RJ01234567")
                } actions: {
                    importButton(.dlsite)
                }
            case .fanza:
                ContentUnavailableView {
                    Label("还没有 FANZA 作品", systemImage: "film.stack")
                } description: {
                    Text(serverAddress.isEmpty ? "FANZA 作品的资料经服务器查询，先填写服务器地址和 token" : "导入文件夹名含番号的文件夹，例如 SSIS-001")
                } actions: {
                    if serverAddress.isEmpty {
                        Button("设置服务器") { model.openServerSettings() }.buttonStyle(.borderedProminent)
                    } else {
                        importButton(.fanza)
                    }
                }
            case nil:
                ContentUnavailableView {
                    Label("还没有作品", systemImage: "music.note")
                } description: {
                    Text("导入文件夹名含 RJ 编号或番号的文件夹开始使用")
                } actions: {
                    LocalImportMenu(pickFolder: pickFolder)
                        .labelStyle(.titleOnly)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    /// A wall imports its own catalog without asking which.
    private func importButton(_ catalog: Catalog) -> some View {
        Button("从「文件」导入", systemImage: "iphone") {
            if model.canImport(catalog) { pickFolder(catalog) }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.tasks.isBusy)
    }

    private func pickFolder(_ catalog: Catalog) {
        importCatalog = catalog
        pickingFolder = true
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("随机来一部", systemImage: "dice", action: pickRandom)
            Menu("更多", systemImage: "ellipsis") {
                Section("导入") {
                    if let catalog {
                        Button("从「文件」导入", systemImage: "iphone") {
                            if model.canImport(catalog) { pickFolder(catalog) }
                        }
                        .disabled(model.tasks.isBusy)
                    } else {
                        LocalImportMenu(pickFolder: pickFolder)
                            .disabled(model.tasks.isBusy)
                    }
                    Button("从 115 导入", systemImage: "icloud.and.arrow.down") {
                        model.openP115()
                    }
                    Button("从 Google 云端硬盘导入", systemImage: "cloud") { model.openGDrive() }
                    Button("从百度网盘导入", systemImage: "externaldrive.badge.icloud") { model.openBaidu() }
                    if pendingEnrichment > 0 && !enrichment.isActive {
                        Button("补全 \(pendingEnrichment) 个作品的资料", systemImage: "arrow.down.circle") {
                            Task { await enrichment.runPending(reset: true) }
                        }
                    }
                }
                if catalog != nil {
                    Button("刷新全部作品的资料", systemImage: "arrow.triangle.2.circlepath") { confirmingRefresh = true }
                        .disabled(works.isEmpty || model.tasks.isBusy)
                }
                Section("排序") {
                    ForEach(WorkSortField.fields(for: catalog), id: \.self) { field in
                        Button {
                            select(field)
                        } label: {
                            if sort.field == field {
                                Label(field.label(catalog), systemImage: sort.descending ? "arrow.down" : "arrow.up")
                            } else {
                                Text(field.label(catalog))
                            }
                        }
                    }
                }
                Section("视图") {
                    Picker("视图", selection: $model.viewMode) {
                        ForEach(AppModel.ViewMode.allCases, id: \.self) {
                            Label($0.label, systemImage: $0.systemImage)
                        }
                    }
                }
                Section("来源") {
                    Picker("来源", selection: $model.source) {
                        ForEach(SourceFilter.allCases, id: \.self) { Text($0.label) }
                    }
                }
            }
        }
    }

    private func pickRandom() {
        model.openRandomWork(in: catalog, database: database)
    }

    private func refreshAll(_ catalog: Catalog) {
        let tasks = model.tasks
        let service = enrichment.service
        Task {
            await tasks.run("刷新\(catalog.label)作品资料", detail: "准备中") {
                let failed = await service.refreshAllMetadata(of: catalog) { done, total in
                    Task { @MainActor in tasks.report("正在刷新 \(done)/\(total)…") }
                }
                return failed == 0 ? "\(catalog.label) 作品的资料已刷新" : "刷新完成，\(failed) 个作品失败"
            }
        }
    }
}

/// Works in the chosen layout: a cover grid, compact rows or one full-width
/// cover per row. FANZA's own wall shows upright posters instead, three to a
/// row, or two in the large layout.
struct WorkCollectionView: View {
    let works: [Work]
    let trackCounts: [String: Int]
    let remoteIds: Set<String>
    var posters = false

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    var body: some View {
        switch model.viewMode {
        case .grid:
            ScrollView {
                LazyVGrid(columns: posters ? columns(3) : [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
                    ForEach(works) { work in
                        link(work) { WorkGridCell(work: work, isRemote: isRemote(work), shape: shape) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        case .list:
            List(works) { work in
                NavigationLink(value: Route.work(work.productId)) {
                    WorkListRow(work: work, isRemote: isRemote(work), trackCount: trackCounts[work.productId] ?? 0, shape: shape)
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .workContextMenu(work, trackCount: trackCounts[work.productId] ?? 0)
                .swipeActions(edge: .leading) {
                    Button(work.isFavorite ? "取消收藏" : "收藏", systemImage: work.isFavorite ? "heart.slash" : "heart") {
                        try! database.setFavorite(work.productId, !work.isFavorite)
                    }
                    .tint(.pink)
                }
                .swipeActions(edge: .trailing) {
                    Button("移除", systemImage: "trash", role: .destructive) { model.removingWork = work }
                }
            }
            .listStyle(.plain)
        case .cover:
            ScrollView {
                LazyVGrid(columns: posters ? columns(2) : [GridItem(.flexible())], spacing: 24) {
                    ForEach(works) { work in
                        link(work) { WorkCoverCell(work: work, isRemote: isRemote(work), shape: shape) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private var shape: CoverShape { posters ? .poster : .landscape }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    private func link(_ work: Work, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: Route.work(work.productId), label: label)
            .buttonStyle(.plain)
            .workContextMenu(work, trackCount: trackCounts[work.productId] ?? 0)
    }

    private func isRemote(_ work: Work) -> Bool {
        work.importedFolderId.map(remoteIds.contains) ?? false
    }
}
