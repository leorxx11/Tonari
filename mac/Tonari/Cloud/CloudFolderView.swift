import SwiftUI
import TonariCore

/// One folder on 115, Baidu or a WebDAV server; folders open as pages of
/// their own. Work folders already in the library show their cover and title,
/// looked up locally so browsing costs no extra requests (115 rate limits
/// them).
struct CloudFolderView: View {
    /// From the source's root, named after it, down to this folder.
    let stack: [RemoteEntry]

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(CloudAccounts.self) private var accounts
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @State private var entries: [RemoteEntry] = []
    @State private var loaded = false
    /// Some folders are works', which may have covers to leave room for.
    @State private var holdsWorks = false
    @State private var error: Error?
    @State private var imported: [String: Work] = [:]
    @State private var keptVideos: Set<String> = []
    @State private var subtitlePreview: SubtitlePreviewSource?
    @State private var textPreview: PreviewFile?
    @State private var documentPreview: PreviewFile?
    @State private var query = ""
    @AppStorage(RemoteSort.preferenceKey) private var sort = RemoteSort.name
    @AppStorage(RemoteSort.ascendingKey) private var ascending = true

    private var current: RemoteEntry { stack.last! }

    /// The folders above are on the stack too when a source opens where it
    /// was left; only the one showing asks the server for its files. Leaving
    /// for another source empties the path before this page is gone.
    private var isShowing: Bool {
        window.selection == .source(current.sourceId) && model.libraryPath.count == stack.count - 1
    }

    /// Matches subfolders by their name on the server, not the titles shown
    /// for imported works, and leaves files out.
    private var shown: [RemoteEntry] {
        let sorted = sort.sorted(entries, ascending: ascending)
        return query.isEmpty ? sorted : sorted.filter { $0.isFolder && $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let shown = shown
        ScrollView {
            if !shown.isEmpty {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(shown) { row($0, among: shown).listRow() }
                    } header: {
                        header
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { overlay(isEmpty: shown.isEmpty) }
        .navigationTitle(current.name)
        .toolbar { toolbar }
        .searchable(text: $query, placement: .toolbar, prompt: "筛选文件夹")
        .sheet(item: $subtitlePreview) { SubtitlePreviewSheet(source: $0) }
        .sheet(item: $textPreview) { TextPreviewSheet(file: $0) }
        .documentPreview($documentPreview)
        .onAppear {
            if !loaded, let kept = window.listing(of: current) { show(kept) }
        }
        .task(id: isShowing) {
            guard isShowing else { return }
            BrowseLocation.save(stack)
            if !loaded { await load() }
        }
        .task(id: entries.map(\.id)) {
            let ids = entries.filter(\.isFolder).compactMap { Catalog.anyId($0.name) }
            let videos = entries.filter { $0.kind == .video }.map { playable($0).id }
            await database.observe({ db in
                (
                    try Work.filter(ids.contains(Column("product_id"))).filter(Column("is_removed") == false).fetchAll(db),
                    try VideoItem.filter(keys: videos).fetchAll(db).map(\.id)
                )
            }) {
                imported = Dictionary(uniqueKeysWithValues: $0.0.map { ($0.productId, $0) })
                keptVideos = Set($0.1)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if stack.count > 1 {
            // The folders above; the title after them names this one.
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 5) {
                    ForEach(Array(stack.dropLast().enumerated()), id: \.offset) { index, folder in
                        Button(folder.name) { model.libraryPath.removeLast(stack.count - 1 - index) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .lineLimit(1)
                .padding(.leading, 6)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItemGroup {
            Button("刷新", systemImage: "arrow.clockwise") { Task { await load() } }
                .keyboardShortcut("r")
            Menu("导入此文件夹", systemImage: "square.and.arrow.down") { importItems(current) }
                .menuIndicator(.hidden)
                .help("导入此文件夹")
                .disabled(!loaded || model.tasks.isBusy)
        }
    }

    // MARK: - Rows

    private var iconWidth: CGFloat { holdsWorks ? 48 : 24 }
    private static let sizeWidth: CGFloat = 84
    private static let dateWidth: CGFloat = 92

    private var header: some View {
        HStack(spacing: 12) {
            sortButton(.name).padding(.leading, iconWidth + 12)
            Spacer(minLength: 0)
            sortButton(.size).frame(width: Self.sizeWidth, alignment: .trailing)
            sortButton(.modifiedAt).frame(width: Self.dateWidth, alignment: .trailing)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.background)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Picking the current field again flips its direction.
    private func sortButton(_ field: RemoteSort) -> some View {
        Button {
            if sort == field {
                ascending.toggle()
            } else {
                sort = field
                ascending = field.defaultAscending
            }
        } label: {
            HStack(spacing: 3) {
                Text(field.label)
                if sort == field { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2) }
            }
            .fontWeight(sort == field ? .semibold : .regular)
            .foregroundStyle(sort == field ? .primary : .secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func row(_ entry: RemoteEntry, among shown: [RemoteEntry]) -> some View {
        let workId = entry.isFolder ? Catalog.anyId(entry.name) : nil
        let label = label(entry, workId: workId)
        switch entry.kind {
        case .other:
            label
        default:
            Button { open(entry, among: shown) } label: { label }
                .buttonStyle(.plain)
                .contextMenu {
                    if entry.isFolder { folderMenu(entry, work: workId.flatMap { imported[$0] }) }
                    if entry.kind == .video { videoMenu(entry) }
                }
        }
    }

    private func label(_ entry: RemoteEntry, workId: String?) -> some View {
        let work = workId.flatMap { imported[$0] }
        let playing = entry.kind == .video ? video.video?.id == playable(entry).id : player.currentFile?.id == entry.id
        return HStack(spacing: 12) {
            if let work {
                LocalImage(path: work.mainImageLocalPath, seed: work.productId)
                    .frame(width: 48, height: 36)
                    .clipShape(.rect(cornerRadius: 5))
            } else {
                Image(systemName: playing ? (entry.kind == .video ? "play.rectangle.fill" : "waveform") : fileIcon(entry.kind.rawValue).0)
                    .font(.title3)
                    .foregroundStyle(playing ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
                    .frame(width: iconWidth)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(work?.displayTitle ?? entry.name).fontWeight(.medium)
                if let work {
                    Text("\(work.productId) · 已导入").font(.subheadline).foregroundStyle(.secondary)
                } else if workId != nil {
                    Text("未导入").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if entry.kind == .video, keptVideos.contains(playable(entry).id) {
                Text("已在视频库").font(.subheadline).foregroundStyle(.secondary)
            }
            Group {
                Text(entry.size.map(Formatting.bytes) ?? "").frame(width: Self.sizeWidth, alignment: .trailing)
                Text(entry.modifiedAt.map(Formatting.date) ?? "").frame(width: Self.dateWidth, alignment: .trailing)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: workId == nil ? 36 : 52)
        .contentShape(.rect)
    }

    @ViewBuilder private func folderMenu(_ folder: RemoteEntry, work: Work?) -> some View {
        if let work {
            Button("打开作品", systemImage: "info.circle") { model.push(.work(work.productId)) }
            Button("重新扫描此作品", systemImage: "arrow.clockwise") { model.rescanWork(work, database: database) }
                .disabled(model.tasks.isBusy)
        } else {
            importItems(folder).disabled(model.tasks.isBusy)
        }
    }

    /// A folder named after a work can only be that catalog's, listed first.
    private func importItems(_ folder: RemoteEntry) -> some View {
        let named = Catalog.anyId(folder.name).map(Catalog.of)
        return ForEach(named == .fanza ? [.fanza, .dlsite] : Catalog.allCases, id: \.self) { catalog in
            Button("导入为 \(catalog.label) 作品", systemImage: catalog.systemImage) { startImport(folder, as: catalog) }
                .disabled(named != nil && named != catalog)
        }
    }

    @ViewBuilder private func videoMenu(_ entry: RemoteEntry) -> some View {
        let playable = playable(entry)
        Button("播放", systemImage: "play") { model.playVideo(playable, origin: stack, with: video) }
        if keptVideos.contains(playable.id) {
            Button("移出视频库", systemImage: "minus.circle") { try! database.removeVideo(playable.id) }
        } else {
            Button("加入视频库", systemImage: "plus.circle") { try! database.addVideo(playable) }
        }
    }

    private func playable(_ entry: RemoteEntry) -> PlayableVideo {
        PlayableVideo(remote: entry, sourceName: stack[0].name)
    }

    // MARK: - Actions

    private func open(_ entry: RemoteEntry, among shown: [RemoteEntry]) {
        switch entry.kind {
        case .folder:
            window.keepListing(nil, of: entry)
            model.push(.remoteFolder(stack + [entry]))
        case .audio:
            let audio = shown.filter { $0.kind == .audio }
            player.play(files: audio, at: audio.firstIndex(of: entry)!, sourceName: stack.first!.name, origin: stack)
        case .image:
            let images = shown.filter { $0.kind == .image }
            window.gallery = GallerySelection(images: images.map { .file(.remote($0)) }, index: images.firstIndex(of: entry)!)
        case .subtitle: subtitlePreview = .file(.remote(entry))
        case .text: textPreview = .remote(entry)
        case .document: documentPreview = .remote(entry)
        case .video: model.playVideo(playable(entry), origin: stack, with: video)
        case .other: break
        }
    }

    private func startImport(_ folder: RemoteEntry, as catalog: Catalog) {
        guard model.canImport(catalog) else { return }
        Task { await model.importRemoteFolder(folder, catalog: catalog, database: database, enrichment: enrichment) }
    }

    private func show(_ listed: [RemoteEntry]) {
        entries = listed
        holdsWorks = listed.contains { $0.isFolder && Catalog.anyId($0.name) != nil }
        loaded = true
    }

    private func load() async {
        error = nil
        do {
            let listed = try await RemoteFiles(database).list(current)
            window.keepListing(listed, of: current)
            show(listed)
        } catch {
            // Moving on to another folder cancels the request under way.
            if Task.isCancelled { return }
            entries = []
            loaded = false
            self.error = error
            DiagnosticLog.shared.write("browse", "list_failed", ["source": current.sourceId, "path": current.path, "error": "\(error)"])
        }
    }

    // MARK: - States

    @ViewBuilder private func overlay(isEmpty: Bool) -> some View {
        if let error {
            ContentUnavailableView {
                Label("加载失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                if error as? P115Error == .authExpired || error as? P115Error == .notLoggedIn {
                    signInButton(.p115)
                } else if error as? BaiduError == .authExpired || error as? BaiduError == .notLoggedIn {
                    signInButton(.baidu)
                } else if error as? WebdavError == .unauthorized {
                    Button("编辑服务器") { window.serverForm = WebdavForm(server: server) }
                } else {
                    Button("重试") { Task { await load() } }
                }
            }
        } else if !loaded {
            ProgressView()
        } else if entries.isEmpty {
            ContentUnavailableView("此目录为空", systemImage: "folder")
        } else if isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func signInButton(_ account: RemoteAccount) -> some View {
        Button("重新登录") {
            model.libraryPath = NavigationPath()
            accounts.signInAgain(account)
        }
    }

    private var server: WebdavServer {
        try! database.reader.read { try WebdavServer.fetchOne($0, key: current.sourceId)! }
    }
}
