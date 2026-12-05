import SwiftUI
import TonariCore

/// One folder on 115, a WebDAV server or Google Drive. Each level is its own page on the
/// navigation stack, so back steps up a single folder and the title names
/// the current one. Work folders already in the library show their cover and
/// title, looked up locally so browsing costs no extra requests (115 rate
/// limits them); subfolders show no summary for the same reason.
struct RemoteBrowserView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    /// From the source's root, named after it, down to this folder.
    let stack: [RemoteEntry]
    @State private var entries: [RemoteEntry] = []
    @State private var loaded = false
    @State private var loading = false
    @State private var error: Error?
    @State private var imported: [String: Work] = [:]
    /// Ids of this folder's videos that are in the video library.
    @State private var keptVideos: Set<String> = []
    @State private var subtitlePreview: SubtitlePreviewSource?
    @State private var textPreview: PreviewFile?
    @State private var documentPreview: PreviewFile?
    @State private var gallery: GallerySelection?
    @AppStorage(RemoteSort.preferenceKey) private var sort = RemoteSort.name
    @AppStorage(RemoteSort.ascendingKey) private var ascending = true
    @State private var query = ""
    @Namespace private var galleryZoom

    private var current: RemoteEntry { stack.last! }
    private var sourceName: String { stack.first!.name }

    /// Searching matches subfolders by their name on the server, not the
    /// titles shown for imported works, and leaves files out.
    private var shown: [RemoteEntry] {
        let sorted = sort.sorted(entries, ascending: ascending)
        return query.isEmpty ? sorted : sorted.filter { $0.isFolder && $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if loaded && !entries.isEmpty { rows }
        }
        .listStyle(.plain)
        .searchable(text: $query, placement: .navigationBarDrawer, prompt: "搜索文件夹名")
        .overlay { overlay }
        .safeAreaInset(edge: .bottom) { TaskBanner() }
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        // The folder name sits beside the back button and stays put while
        // scrolling; the title is kept for the back button's history menu.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // The bar sizes an item once from what it reports; without an
                // ideal width of its own a short name can end up truncated.
                Text(current.name)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
                    .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                sortMenu
                // Kept out of the list, where it was easy to hit by accident.
                Menu("导入此文件夹", systemImage: "square.and.arrow.down") { currentFolderImports }
                    .disabled(!loaded || model.tasks.isBusy)
                if stack.count > 1 {
                    Button("回到浏览首页", systemImage: "house") {
                        model.browsePath = NavigationPath()
                    }
                }
            }
        }
        .sheet(item: $subtitlePreview) { SubtitlePreviewSheet(source: $0) }
        .sheet(item: $textPreview) { TextPreviewSheet(file: $0) }
        .documentPreview($documentPreview)
        .fullScreenCover(item: $gallery) { GalleryView(selection: $0, namespace: galleryZoom) }
        .refreshable { await load() }
        // Coming back from a subfolder keeps the listing instead of spending
        // another (on 115, rate-limited) request on it.
        .task { if !loaded { await load() } }
        .task(id: entries.map(\.id)) {
            let ids = entries.filter(\.isFolder).compactMap { Catalog.anyId($0.name) }
            let videoIds = entries.filter { $0.kind == .video }.map(PlaybackStore.historyId)
            await database.observe({ db in
                (
                    try Work.filter(ids.contains(Column("product_id"))).filter(Column("is_removed") == false).fetchAll(db),
                    try Set(String.fetchAll(db, VideoItem.filter(keys: videoIds).select(Column("id"))))
                )
            }) {
                imported = Dictionary(uniqueKeysWithValues: $0.0.map { ($0.productId, $0) })
                keptVideos = $0.1
            }
        }
        .onAppear { BrowseLocation.save(stack) }
    }

    /// After the Files app: the current field carries its direction, and
    /// picking it again flips it.
    private var sortMenu: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
            ForEach(RemoteSort.allCases, id: \.self) { field in
                Toggle(isOn: Binding(get: { sort == field }, set: { _ in pickSort(field) })) {
                    if sort == field {
                        Label(field.label, systemImage: ascending ? "chevron.up" : "chevron.down")
                    } else {
                        Text(field.label)
                    }
                }
            }
        }
    }

    private func pickSort(_ field: RemoteSort) {
        if sort == field {
            ascending.toggle()
        } else {
            sort = field
            ascending = field.defaultAscending
        }
    }

    @ViewBuilder private var rows: some View {
        let shown = shown
        let audio = shown.filter { $0.kind == .audio }
        let images = shown.filter { $0.kind == .image }
        if !audio.isEmpty {
            Button {
                player.play(files: audio, at: 0, sourceName: sourceName)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill")
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 34, height: 34)
                        .background(Color.primary, in: .circle)
                    Text("播放本文件夹").fontWeight(.semibold)
                    Spacer()
                    Text("\(audio.count) 首").foregroundStyle(.secondary)
                }
            }
            .tint(.primary)
        }
        ForEach(shown) { entry in
            if entry.isFolder {
                folderRow(entry)
            } else {
                fileRow(entry, audio: audio, images: images)
            }
        }
    }

    @ViewBuilder private func folderRow(_ entry: RemoteEntry) -> some View {
        let workId = Catalog.anyId(entry.name)
        let work = workId.flatMap { imported[$0] }
        NavigationLink(value: Route.remoteFolder(stack + [entry])) {
            if let work {
                HStack(spacing: 12) {
                    WorkArtwork(work: work)
                        .frame(width: 64, height: 48)
                        .clipShape(.rect(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(work.displayTitle).font(.subheadline).lineLimit(2)
                        Text("\(work.productId) · 已导入").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                FileRow(icon: "folder.fill", tint: .blue, title: entry.name, detail: workId.map { "\($0) · 未导入" } ?? "文件夹")
            }
        }
        .contextMenu {
            if let work {
                Button("打开作品", systemImage: "music.note.list") { model.browsePath.append(Route.work(work.productId)) }
                Button("重新扫描此作品", systemImage: "arrow.clockwise") { rescan(work) }
                    .disabled(model.tasks.isBusy)
            } else {
                Section("导入「\(workId ?? entry.name)」") {
                    ForEach(Self.catalogs(first: workId.map(Catalog.of)), id: \.self) { catalog in
                        Button { startImport(entry, catalog: catalog) } label: {
                            Label("按 \(catalog.label) 作品导入", systemImage: catalog.systemImage)
                            Text(workId.map { Catalog.of($0) == catalog ? "认出 \($0)" : "名字里没有\(catalog.idName)" } ?? "找里面带\(catalog.idName)的文件夹")
                        }
                        .disabled(model.tasks.isBusy || workId.map { Catalog.of($0) != catalog } == true)
                    }
                }
            }
        }
    }

    /// The current folder's imports, with how many works each would find
    /// one level down; a folder that is itself a work offers its catalog.
    @ViewBuilder private var currentFolderImports: some View {
        let own = Catalog.anyId(current.name)
        let ids = entries.filter(\.isFolder).compactMap { Catalog.anyId($0.name) }
        let counts = Dictionary(grouping: ids, by: Catalog.of)
        Section("导入「\(own ?? current.name)」") {
            ForEach(Self.catalogs(first: own.map(Catalog.of) ?? counts.max { $0.value.count < $1.value.count }?.key), id: \.self) { catalog in
                Button { startImport(current, catalog: catalog) } label: {
                    Label("按 \(catalog.label) 作品导入", systemImage: catalog.systemImage)
                    if let own {
                        Text(Catalog.of(own) == catalog ? "认出 \(own)" : "名字里没有\(catalog.idName)")
                    } else if let found = counts[catalog] {
                        Text("\(found.count) 个\(catalog.idName)文件夹，已导入 \(found.count { imported[$0] != nil }) 个")
                    } else {
                        Text("这一层没有\(catalog.idName)文件夹，会再找下一层")
                    }
                }
                .disabled(own.map { Catalog.of($0) != catalog } == true)
            }
        }
    }

    /// `first` leads, the other follows.
    private static func catalogs(first: Catalog?) -> [Catalog] {
        first.map { lead in [lead] + Catalog.allCases.filter { $0 != lead } } ?? Catalog.allCases
    }

    private func rescan(_ work: Work) {
        Task {
            await model.tasks.run("重新扫描作品", detail: work.productId) {
                let summary = try await model.reimport(work, database: database)
                return "作品已重新扫描：\(summary.tracksTotal) 个音轨"
            }
        }
    }

    @ViewBuilder private func fileRow(_ entry: RemoteEntry, audio: [RemoteEntry], images: [RemoteEntry]) -> some View {
        let (icon, tint) = fileIcon(entry.kind.rawValue)
        let size = entry.size.map(Formatting.bytes) ?? ""
        switch entry.kind {
        case .audio:
            let playing = player.currentFile?.id == entry.id
            Button {
                player.play(files: audio, at: audio.firstIndex(of: entry)!, sourceName: sourceName)
            } label: {
                FileRow(icon: playing ? "waveform" : icon, tint: tint, title: entry.name, detail: playing ? "正在播放 · \(size)" : size)
            }
            .tint(.primary)
        case .subtitle:
            Button { subtitlePreview = .file(.remote(entry)) } label: {
                FileRow(icon: icon, tint: tint, title: entry.name, detail: size)
            }
            .tint(.primary)
        case .image:
            Button {
                gallery = GallerySelection(images: images.map { .file(.remote($0)) }, index: images.firstIndex(of: entry)!)
            } label: {
                FileRow(icon: icon, tint: tint, title: entry.name, detail: size)
            }
            .tint(.primary)
            .matchedTransitionSource(id: entry.id, in: galleryZoom)
        case .text:
            Button { textPreview = .remote(entry) } label: {
                FileRow(icon: icon, tint: tint, title: entry.name, detail: size)
            }
            .tint(.primary)
        case .document:
            Button { documentPreview = .remote(entry) } label: {
                FileRow(icon: icon, tint: tint, title: entry.name, detail: size)
            }
            .tint(.primary)
        case .video:
            let playable = PlayableVideo(remote: entry, sourceName: sourceName)
            let kept = keptVideos.contains(playable.id)
            Button {
                model.playVideo(playable, origin: stack, with: video)
            } label: {
                FileRow(icon: video.video?.id == playable.id ? "play.rectangle.fill" : icon, tint: tint, title: entry.name, detail: kept ? "\(size) · 已在视频库" : size)
            }
            .tint(.primary)
            .contextMenu {
                Button("播放", systemImage: "play") { model.playVideo(playable, origin: stack, with: video) }
                if kept {
                    Button("移出视频库", systemImage: "minus.circle") { try! database.removeVideo(playable.id) }
                } else {
                    Button("加入视频库", systemImage: "plus.circle") { try! database.addVideo(playable) }
                }
            }
        case .folder, .other:
            FileRow(icon: icon, tint: tint, title: entry.name, detail: size)
        }
    }

    @ViewBuilder private var overlay: some View {
        if let error {
            ContentUnavailableView {
                Label("加载失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                if error as? P115Error == .authExpired || error as? P115Error == .notLoggedIn {
                    NavigationLink("重新登录", value: Route.p115Login)
                } else if error as? GDriveError == .authExpired || error as? GDriveError == .notLoggedIn {
                    NavigationLink("重新登录", value: Route.gdriveSettings)
                } else if error as? BaiduError == .authExpired || error as? BaiduError == .notLoggedIn {
                    NavigationLink("重新登录", value: Route.baiduLogin)
                } else if error as? WebdavError == .unauthorized {
                    NavigationLink("编辑服务器", value: Route.webdavServer(current.sourceId))
                } else {
                    Button("重试") { Task { await load() } }
                }
            }
        } else if loading && entries.isEmpty {
            ProgressView()
        } else if !loading && loaded && entries.isEmpty {
            ContentUnavailableView("此目录为空", systemImage: "folder")
        } else if !query.isEmpty && shown.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            entries = try await RemoteFiles(database).list(current)
            loaded = true
        } catch is CancellationError {
        } catch {
            self.error = error
            DiagnosticLog.shared.write("browse", "list_failed", ["source": current.sourceId, "path": current.path, "error": "\(error)"])
        }
        loading = false
    }

    private func startImport(_ folder: RemoteEntry, catalog: Catalog) {
        guard model.canImport(catalog) else { return }
        Task { await model.importRemoteFolder(folder, catalog: catalog, database: database, enrichment: enrichment) }
    }
}

/// The folder stack last browsed per source, as the Flutter build stored it
/// under `browse_stack_<sourceId>`: `[{id, path, name, sourceId}]`.
enum BrowseLocation {
    static let p115Root = RemoteEntry(id: "0", path: "0", name: P115Client.sourceName, kind: .folder, sourceId: P115Client.sourceId)
    static let gdriveRoot = RemoteEntry(
        id: GDriveClient.rootId, path: GDriveClient.rootId, name: GDriveClient.sourceName, kind: .folder, sourceId: GDriveClient.sourceId
    )
    static let baiduRoot = RemoteEntry(
        id: BaiduClient.rootPath, path: BaiduClient.rootPath, name: BaiduClient.sourceName, kind: .folder, sourceId: BaiduClient.sourceId
    )

    private struct Stored: Codable {
        let id: String
        let path: String
        let name: String
        let sourceId: String
    }

    static func load(_ sourceId: String) -> [RemoteEntry]? {
        guard let raw = UserDefaults.standard.string(forKey: key(sourceId)),
              let stored = try? JSONDecoder().decode([Stored].self, from: Data(raw.utf8)), !stored.isEmpty
        else { return nil }
        return stored.map { RemoteEntry(id: $0.id, path: $0.path, name: $0.name, kind: .folder, sourceId: $0.sourceId) }
    }

    /// The stack last browsed under `root`, or the root alone. One left
    /// under a WebDAV base path since edited starts over.
    static func stack(_ root: RemoteEntry) -> [RemoteEntry] {
        let stored = load(root.sourceId)
        return stored?.first?.path == root.path ? [root] + stored!.dropFirst() : [root]
    }

    /// A page per level of the stack last browsed.
    static func routes(_ root: RemoteEntry) -> [Route] {
        let stack = stack(root)
        return stack.indices.map { .remoteFolder(Array(stack.prefix($0 + 1))) }
    }

    static func save(_ stack: [RemoteEntry]) {
        let stored = stack.map { Stored(id: $0.id, path: $0.path, name: $0.name, sourceId: $0.sourceId) }
        UserDefaults.standard.set(String(decoding: try! JSONEncoder().encode(stored), as: UTF8.self), forKey: key(stack[0].sourceId))
    }

    static func forget(_ sourceId: String) {
        UserDefaults.standard.removeObject(forKey: key(sourceId))
    }

    private static func key(_ sourceId: String) -> String { "browse_stack_\(sourceId)" }
}
