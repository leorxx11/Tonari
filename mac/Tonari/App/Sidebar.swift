import SwiftUI
import TonariCore

struct Sidebar: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(CloudAccounts.self) private var accounts
    @Environment(\.appDatabase) private var database
    @State private var servers: [WebdavServer] = []
    @State private var deletingServer: WebdavServer?
    @State private var collections: [LibraryCollection] = []
    @State private var renaming: LibraryCollection?
    @State private var newName = ""
    @State private var deleting: LibraryCollection?
    @AppStorage(CollectionSort.preferenceKey) private var sort = CollectionSort.createdAt

    var body: some View {
        List(selection: Binding(get: { window.selection }, set: { if let item = $0 { select(item) } })) {
            row(.search, "搜索", "magnifyingglass")
            row(.home, "首页", "house")
            Section("发现") {
                ForEach(Catalog.allCases, id: \.self) { row(.discover($0), $0.label, $0.systemImage) }
                row(.wishlist, "心愿单", "bookmark")
            }
            Section("资料库") {
                ForEach(Catalog.allCases, id: \.self) { row(.works($0), $0.label, $0.systemImage) }
                row(.videos, "视频", "film")
                row(.favorites, "收藏", "heart")
                row(.voiceActors, "声优", "music.mic")
                row(.actresses, "女优", "person.crop.circle")
                row(.history, "播放历史", "clock.arrow.circlepath")
            }
            Section {
                ForEach(RemoteAccount.allCases) { account in
                    Label {
                        Text(account.name)
                    } icon: {
                        Image(account.logo).resizable().frame(width: 18, height: 18).clipShape(.rect(cornerRadius: 4))
                    }
                    .tag(SidebarItem.account(account))
                }
                ForEach(servers) { server in
                    row(.server(server.id), server.name, "externaldrive.connected.to.line.below")
                        .contextMenu {
                            Button("编辑…") { window.serverForm = WebdavForm(server: server) }
                            Button("删除服务器…", role: .destructive) { deletingServer = server }
                        }
                }
            } header: {
                HStack {
                    Text("网盘")
                    Spacer()
                    Button("添加 WebDAV 服务器", systemImage: "plus") { window.serverForm = WebdavForm(server: nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .help("添加 WebDAV 服务器")
                }
            }
            // The header folds the section when clicked, the button in it too.
            .collapsible(false)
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
                if window.selection == .collection(collection.id) { select(.home) }
                try! database.deleteCollection(collection.id)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("分组里的作品仍留在资料库。")
        }
        .confirmingDeletion(of: $deletingServer) { server in
            if window.selection == .server(server.id) { select(.home) }
        }
        .task {
            await database.observe(WebdavServers.all) { servers = $0 }
        }
        .task(id: sort) {
            await database.observe(CollectionQueries.summaries) { collections = sort.sorted($0).map(\.collection) }
        }
    }

    /// Cloud sources open where they were left.
    private func select(_ item: SidebarItem) {
        model.libraryPath = switch item {
        case .account(let account): lastPath(account)
        case .server(let id): window.lastPath(under: servers.first { $0.id == id }!.root)
        default: NavigationPath()
        }
        window.selection = item
    }

    private func lastPath(_ account: RemoteAccount) -> NavigationPath {
        if accounts.states[account] == nil { accounts.refresh(account) }
        return accounts.states[account] == .loggedIn ? window.lastPath(under: account.root) : NavigationPath()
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
