import SwiftUI
import TonariCore

/// Every DLsite work in the library.
struct WorksView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    var body: some View {
        WorkList(key: model.sort.preference, fetch: { [sort = model.sort] db in
            try WorkQueries.library(sort: sort, source: .all, catalog: .dlsite).fetchAll(db)
        }) {
            ImportPrompt()
        }
        .navigationTitle("DLsite")
        .toolbar {
            ToolbarItem {
                Button("随机来一部", systemImage: "dice") { model.openRandomWork(in: .dlsite, database: database) }
            }
            ToolbarSpacer(.fixed)
            ToolbarItem { ViewModePicker() }
            ToolbarSpacer(.fixed)
            ToolbarItem { sortMenu }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("导入文件夹", systemImage: "plus") { window.pickingFolder = true }
                    .disabled(model.tasks.isBusy)
            }
        }
    }

    private var sortMenu: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
            ForEach(WorkSortField.fields(for: .dlsite), id: \.self) { field in
                Button {
                    model.sort = model.sort.selecting(field)
                } label: {
                    if model.sort.field == field {
                        Label(field.label, systemImage: model.sort.descending ? "arrow.down" : "arrow.up")
                    } else {
                        Text(field.label)
                    }
                }
            }
        }
        .menuIndicator(.hidden)
    }
}

/// What an empty library says instead.
struct ImportPrompt: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("还没有作品", systemImage: "headphones")
        } description: {
            Text("把名字含 RJ 编号的文件夹拖进来")
        } actions: {
            Button("选择文件夹…") { window.pickingFolder = true }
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

/// A group's works, or every favorite when `collectionId` is nil.
struct CollectionDetailView: View {
    let collectionId: String?

    @Environment(\.appDatabase) private var database
    @State private var name = ""
    @AppStorage(CollectionWorkSort.preferenceKey) private var sort = CollectionWorkSort.addedAt

    var body: some View {
        WorkList(key: sort.rawValue, collectionId: collectionId, fetch: { [collectionId, sort] db in
            try collectionId.map { try CollectionQueries.works(in: $0, sort: sort, db) } ?? CollectionQueries.favoriteWorks(sort: sort, db)
        }) {
            if collectionId == nil {
                ContentUnavailableView("还没有收藏", systemImage: "heart", description: Text("在作品上点右键即可收藏"))
            } else {
                ContentUnavailableView("分组还是空的", systemImage: "square.stack", description: Text("在作品上点右键即可加入分组"))
            }
        }
        .navigationTitle(collectionId == nil ? "收藏" : name)
        .toolbar {
            ToolbarItem { ViewModePicker() }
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
        .task {
            guard let collectionId else { return }
            await database.observe({ db in try LibraryCollection.fetchOne(db, key: collectionId)?.name }) { name = $0 ?? "" }
        }
    }
}
