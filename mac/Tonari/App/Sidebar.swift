import SwiftUI
import TonariCore

struct Sidebar: View {
    @Binding var selection: SidebarItem

    @Environment(\.appDatabase) private var database
    @State private var collections: [LibraryCollection] = []
    @State private var renaming: LibraryCollection?
    @State private var newName = ""
    @State private var deleting: LibraryCollection?
    @AppStorage(CollectionSort.preferenceKey) private var sort = CollectionSort.createdAt

    var body: some View {
        List(selection: Binding(get: { selection }, set: { if let item = $0 { selection = item } })) {
            row(.home, "首页", "house")
            Section("资料库") {
                row(.works, "DLsite", "headphones")
                row(.favorites, "收藏", "heart")
                row(.voiceActors, "声优", "music.mic")
                row(.history, "播放历史", "clock.arrow.circlepath")
            }
            if !collections.isEmpty {
                Section("分组") {
                    ForEach(collections) { collection in
                        row(.collection(collection.id), collection.name, "square.stack")
                            .contextMenu {
                                Button("重命名…") {
                                    newName = collection.name
                                    renaming = collection
                                }
                                Button("删除分组…", role: .destructive) { deleting = collection }
                            }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { TaskStatus() }
        .alert("重命名分组", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { collection in
            TextField("分组名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("重命名") { try! database.renameCollection(collection.id, to: newName.trimmed) }
                .disabled(newName.trimmed.isEmpty)
        }
        .alert(
            "删除分组「\(deleting?.name ?? "")」？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { collection in
            Button("删除", role: .destructive) {
                if selection == .collection(collection.id) { selection = .home }
                try! database.deleteCollection(collection.id)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("分组里的作品仍留在资料库。")
        }
        .task(id: sort) {
            await database.observe(CollectionQueries.summaries) { collections = sort.sorted($0).map(\.collection) }
        }
    }

    private func row(_ item: SidebarItem, _ title: String, _ systemImage: String) -> some View {
        Label(title, systemImage: systemImage).listItemTint(.monochrome).tag(item)
    }
}

/// Progress of the import, rescan or metadata work running now.
private struct TaskStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment

    var body: some View {
        if let running = model.tasks.running {
            status(running.title, running.detail)
        } else if let current = enrichment.current {
            status("补全资料 \(enrichment.done + 1)/\(enrichment.total)", current)
        }
    }

    private func status(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Divider().padding(.horizontal, 10) }
    }
}
