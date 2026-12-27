import SwiftUI
import TonariCore

/// Every work of a catalog in the library.
struct WorksView: View {
    let catalog: Catalog

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    var body: some View {
        WorkList(key: sort.preference, fetch: { [sort, catalog] db in
            try WorkQueries.library(sort: sort, source: .all, catalog: catalog).fetchAll(db)
        }) {
            ImportPrompt(catalog: catalog)
        }
        .navigationTitle(catalog.label)
        .toolbar {
            ToolbarItem {
                Button("随机来一部", systemImage: "dice") { model.openRandomWork(in: catalog, database: database) }
            }
            ToolbarSpacer(.fixed)
            ToolbarItem { ViewModePicker() }
            ToolbarSpacer(.fixed)
            ToolbarItem { sortMenu }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("导入文件夹", systemImage: "plus") { window.pickFiles(for: .works(catalog)) }
                    .disabled(model.tasks.isBusy)
            }
        }
    }

    private var sort: WorkSort { catalog == .fanza ? model.fanzaSort : model.sort }

    private func select(_ field: WorkSortField) {
        if catalog == .fanza { model.fanzaSort = sort.selecting(field) } else { model.sort = sort.selecting(field) }
    }

    private var sortMenu: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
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
        .menuIndicator(.hidden)
    }
}

/// What an empty library says instead.
struct ImportPrompt: View {
    var catalog = Catalog.dlsite

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("还没有作品", systemImage: catalog.systemImage)
        } description: {
            Text(catalog == .dlsite ? "把名字含 RJ 编号的文件夹拖进来" : "把名字含番号的文件夹拖进来")
        } actions: {
            Button("选择文件夹…") { window.pickFiles(for: .works(catalog)) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(model.tasks.isBusy)
        }
    }
}

/// Works sharing a voice actor, circle, series, tag or creator.
struct ChipWorksView: View {
    let chip: WorkChip

    var body: some View {
        WorkList(key: "", fetch: { [chip] db in
            try WorkQueries.library(sort: WorkSortField.fallback, source: .all, catalog: nil).fetchAll(db).filter(chip.matches)
        }) {
            ContentUnavailableView("没有作品", systemImage: "headphones")
        }
        .navigationTitle(chip.value)
        .toolbar { ViewModePicker() }
    }
}

/// A home shelf in full.
struct ShelfWorksView: View {
    let shelf: HomeShelf

    var body: some View {
        WorkList(key: "", fetch: { [shelf] db in try shelf.works(db) }) {
            ContentUnavailableView("作品都播放过了", systemImage: "checkmark.circle")
        }
        .navigationTitle(shelf.title)
        .toolbar { ViewModePicker() }
    }
}

/// A group's works and videos, or every favorite when `collectionId` is nil.
struct CollectionDetailView: View {
    let collectionId: String?

    @Environment(\.appDatabase) private var database
    @State private var name = ""
    @State private var hasWorks = true
    @State private var videos: [VideoItem] = []
    @State private var pickedVideos = false
    @AppStorage(CollectionWorkSort.preferenceKey) private var sort = CollectionWorkSort.addedAt

    private var showsVideos: Bool { !videos.isEmpty && (pickedVideos || !hasWorks) }

    var body: some View {
        Group {
            if showsVideos {
                VideoWall(items: videos, collectionId: collectionId).navigationSubtitle("\(videos.count) 个视频")
            } else {
                works
            }
        }
        .navigationTitle(collectionId == nil ? "收藏" : name)
        .toolbar {
            if hasWorks && !videos.isEmpty {
                ToolbarItem {
                    Picker("类型", selection: $pickedVideos) {
                        Text("作品").tag(false)
                        Text("视频").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarSpacer(.fixed)
            }
            ToolbarItem {
                if showsVideos { VideoViewModePicker() } else { ViewModePicker() }
            }
            if !showsVideos {
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Menu("排序", systemImage: "arrow.up.arrow.down") {
                        Picker("排序", selection: $sort) {
                            ForEach(CollectionWorkSort.allCases, id: \.self) { Text($0.label) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .menuIndicator(.hidden)
                }
            }
        }
        .task {
            await database.observe({ [collectionId] db in
                (
                    try collectionId.flatMap { try LibraryCollection.fetchOne(db, key: $0)?.name } ?? "",
                    try !(collectionId.map { try CollectionQueries.works(in: $0, db) } ?? CollectionQueries.favoriteWorks(db)).isEmpty,
                    try collectionId.map { try CollectionQueries.videos(in: $0, db) } ?? CollectionQueries.favoriteVideos(db)
                )
            }) {
                name = $0.0
                hasWorks = $0.1
                videos = $0.2
            }
        }
    }

    private var works: some View {
        WorkList(key: sort.rawValue, collectionId: collectionId, fetch: { [collectionId, sort] db in
            try collectionId.map { try CollectionQueries.works(in: $0, sort: sort, db) } ?? CollectionQueries.favoriteWorks(sort: sort, db)
        }) {
            if collectionId == nil {
                ContentUnavailableView("还没有收藏", systemImage: "heart", description: Text("在作品上点右键即可收藏"))
            } else {
                ContentUnavailableView("分组还是空的", systemImage: "square.stack", description: Text("在作品上点右键即可加入分组"))
            }
        }
    }
}
