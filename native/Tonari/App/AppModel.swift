import Observation
import SwiftUI
import TonariCore

enum AppTab: Hashable {
    case home, discover, library, browse, search
}

enum Route: Hashable {
    /// From a source's root down to the folder shown.
    case remoteFolder([RemoteEntry])
    /// The cloud drive accounts, from settings.
    case cloudDrives
    case p115Login
    case p115Settings
    case gdriveSettings
    case baiduLogin
    case baiduSettings
    case webdavServers
    /// Nil adds a new server.
    case webdavServer(String?)
    case playbackSettings
    case playHistory
    case listenStats
    case mediaSources
    case libraryUpdate
    case removedWorks
    case backup
    case messages
    case translation
    /// Nil adds a new service.
    case llmProvider(String?)
    case diagnostics
    case storage
    case offlineDownloads
    case about
    case work(String)
    case files(String, folder: [String] = [], highlight: String? = nil)
    /// Works sharing a voice actor, circle, series or tag.
    case chip(WorkChip)
    case favoriteItems
    case collection(String)
    /// A catalog's work wall from the library tab; nil walls both, for
    /// 最近添加 on the home page.
    case works(Catalog?)
    case videos
    /// 好久没播放 or 还没播放过 in full.
    case shelf(HomeShelf)
    /// Every voice actor, circle or tag among a catalog's works.
    case categories(WorkChip.Kind, Catalog)
    /// A DLsite list: a ranking, new releases, a creator's works…
    case catalog(CatalogQuery)
    /// A work read live from DLsite, in the library or not.
    case onlineWork(String)
    /// The local 心愿单 list (DLsite and FANZA works to add later).
    case wishlist
    case catalogSearch
    case serverSettings
    /// A FANZA work's reviews, page after page.
    case fanzaReviews(productId: String, cid: String)
    /// A FANZA ranking, new releases or sales in full.
    case fanzaList(FanzaList)
    case fanzaSearch
    /// A FANZA work read live, in the library or not.
    case fanzaOnlineWork(FanzaWorkRef)
    /// A voice actor's works in the library and on DLsite.
    case voiceActor(String)
    /// An actress's works in the library and on FANZA.
    case fanzaActress(FanzaActress)
}

/// App-wide navigation plus the library's filter and display preferences,
/// shared so a CV / tag / circle tapped anywhere can reopen the library
/// filtered by it.
@Observable
final class AppModel {
    enum ViewMode: String, CaseIterable {
        case grid, list, cover

        var label: String {
            switch self {
            case .grid: "网格"
            case .list: "列表"
            case .cover: "大封面"
            }
        }

        var systemImage: String {
            switch self {
            case .grid: "square.grid.2x2"
            case .list: "list.bullet"
            case .cover: "rectangle.grid.1x2"
            }
        }
    }

    static let viewModeKey = "library.view.works"
    static let fanzaSortKey = "library.sort.fanza"
    static let videoViewModeKey = "library.view.videos"

    var tab = AppTab.home
    /// The search tab's field is active; tapping the tab again while on it
    /// raises the field.
    var searchPresented = false
    var showingPlayer = false
    var showingSettings = false
    var showingVideo = false
    /// The work or video whose group membership sheet is showing.
    var collectionPicker: CollectionMember?
    /// Work awaiting confirmation to be removed from the library.
    var removingWork: Work?
    /// Work whose single-work rescan found its folder missing or empty.
    var missingRescanWork: Work?
    let tasks: LibraryTasks
    let sourceSync: SourceSyncController
    let notices: Notices
    let discover = DiscoverStore()
    let fanzaDiscover = FanzaDiscoverStore()
    var homePath = NavigationPath()
    var discoverPath = NavigationPath()
    var libraryPath = NavigationPath()
    var browsePath = NavigationPath()
    var searchPath = NavigationPath()
    var settingsPath = NavigationPath()

    var source = SourceFilter.all
    /// The DLsite wall's sort, also the one for walls of both catalogs.
    var sort: WorkSort {
        didSet { UserDefaults.standard.set(sort.preference, forKey: WorkSort.preferenceKey) }
    }
    /// FANZA's wall sorts on its own: it lacks DLsite's sales field.
    var fanzaSort: WorkSort {
        didSet { UserDefaults.standard.set(fanzaSort.preference, forKey: Self.fanzaSortKey) }
    }
    var viewMode: ViewMode {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: Self.viewModeKey) }
    }
    var videoSource = SourceFilter.all
    var videoSort: VideoSort {
        didSet { UserDefaults.standard.set(videoSort.preference, forKey: VideoSort.preferenceKey) }
    }
    var videoViewMode: ViewMode {
        didSet { UserDefaults.standard.set(videoViewMode.rawValue, forKey: Self.videoViewModeKey) }
    }

    init(database: AppDatabase) {
        let notices = Notices()
        self.notices = notices
        tasks = LibraryTasks(database: database, notices: notices)
        sourceSync = SourceSyncController(database: database, notices: notices)
        let defaults = UserDefaults.standard
        sort = WorkSort(preference: defaults.string(forKey: WorkSort.preferenceKey))
        fanzaSort = WorkSort(preference: defaults.string(forKey: Self.fanzaSortKey))
        viewMode = ViewMode(rawValue: defaults.string(forKey: Self.viewModeKey) ?? "") ?? .grid
        videoSort = VideoSort(preference: defaults.string(forKey: VideoSort.preferenceKey))
        videoViewMode = ViewMode(rawValue: defaults.string(forKey: Self.videoViewModeKey) ?? "") ?? .grid
    }

    /// Opens 115 where the user left off, or its login when signed out.
    func openP115() {
        browsePath = NavigationPath(
            P115Client.shared.loginState == .loggedIn ? BrowseLocation.routes(BrowseLocation.p115Root) : [Route.p115Login]
        )
        tab = .browse
    }

    /// Opens Google Drive where the user left off, or its sign-in when
    /// signed out.
    func openGDrive() {
        browsePath = NavigationPath(
            GDriveClient.shared.loginState == .loggedIn ? BrowseLocation.routes(BrowseLocation.gdriveRoot) : [Route.gdriveSettings]
        )
        tab = .browse
    }

    /// Opens Baidu Netdisk where the user left off, or its login when
    /// signed out.
    func openBaidu() {
        browsePath = NavigationPath(
            BaiduClient.shared.loginState == .loggedIn ? BrowseLocation.routes(BrowseLocation.baiduRoot) : [Route.baiduLogin]
        )
        tab = .browse
    }

    /// Opens a WebDAV server where the user left off.
    func openWebdav(_ server: WebdavServer) {
        browsePath = NavigationPath(BrowseLocation.routes(server.root))
        tab = .browse
    }

    /// Pushes onto whichever stack is showing (the settings sheet over a
    /// tab), for links inside views that are themselves links, like the
    /// chips on a library card.
    func push(_ route: Route) {
        if showingSettings { return settingsPath.append(route) }
        switch tab {
        case .home: homePath.append(route)
        case .discover: discoverPath.append(route)
        case .library: libraryPath.append(route)
        case .browse: browsePath.append(route)
        case .search: searchPath.append(route)
        }
    }

    /// Starts a video and opens its player over everything.
    func playVideo(_ playable: PlayableVideo, origin: [RemoteEntry]? = nil, fromStart: Bool = false, with video: VideoController) {
        video.play(playable, origin: origin, fromStart: fromStart)
        showingVideo = true
    }

    /// Pops `count` pages off whichever stack is showing.
    func pop(_ count: Int) {
        if showingSettings { return settingsPath.removeLast(count) }
        switch tab {
        case .home: homePath.removeLast(count)
        case .discover: discoverPath.removeLast(count)
        case .library: libraryPath.removeLast(count)
        case .browse: browsePath.removeLast(count)
        case .search: searchPath.removeLast(count)
        }
    }

    func openWork(_ productId: String) {
        showingSettings = false
        showingPlayer = false
        libraryPath = NavigationPath([Route.work(productId)])
        tab = .library
    }

    /// Shows a folder in 浏览, with the folders above it to go back through.
    func openFolder(_ path: [RemoteEntry]) {
        showingSettings = false
        showingPlayer = false
        browsePath = NavigationPath(path.indices.map { Route.remoteFolder(Array(path.prefix($0 + 1))) })
        tab = .browse
    }

    func openMessages() {
        showingPlayer = false
        settingsPath = NavigationPath([Route.messages])
        showingSettings = true
    }

    func openServerSettings() {
        settingsPath = NavigationPath([Route.serverSettings])
        showingSettings = true
    }

    /// Opens a random work of `catalog` (nil: either) on the stack showing,
    /// or says there's none.
    func openRandomWork(in catalog: Catalog?, tagged tags: Set<String> = [], database: AppDatabase) {
        let work = try! database.reader.read { db in
            tags.isEmpty ? try WorkQueries.random(in: catalog, db) : try HomeQueries.random(tagged: tags, db)
        }
        if let work {
            push(.work(work.productId))
        } else {
            notices.show(!tags.isEmpty ? "没有同时带这些标签的作品" : catalog.map { "还没有 \($0.label) 作品" } ?? "资料库还是空的", .info)
        }
    }
}

extension View {
    /// Destinations reachable from any tab's navigation stack.
    func appDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .remoteFolder(let stack): RemoteBrowserView(stack: stack)
            case .cloudDrives: CloudDrivesView()
            case .p115Login: P115LoginView()
            case .p115Settings: P115SettingsView()
            case .gdriveSettings: GDriveSettingsView()
            case .baiduLogin: BaiduLoginView()
            case .baiduSettings: BaiduSettingsView()
            case .webdavServers: WebdavServersView()
            case .webdavServer(let id): WebdavServerEditView(serverId: id)
            case .playbackSettings: PlaybackSettingsView()
            case .playHistory: PlayHistoryView()
            case .listenStats: ListenStatsView()
            case .mediaSources: MediaSourcesView()
            case .libraryUpdate: LibraryUpdateView()
            case .removedWorks: RemovedWorksView()
            case .backup: BackupView()
            case .messages: MessagesView()
            case .translation: TranslationSettingsView()
            case .llmProvider(let id): LlmProviderEditView(providerId: id)
            case .diagnostics: DiagnosticLogView()
            case .storage: StorageView()
            case .offlineDownloads: OfflineDownloadsView()
            case .about: AboutView()
            case .work(let id):
                switch Catalog.of(id) {
                case .dlsite: WorkDetailView(productId: id)
                case .fanza: FanzaWorkDetailView(productId: id)
                }
            case .files(let id, let folder, let highlight): WorkFilesView(productId: id, path: folder, highlight: highlight)
            case .chip(let chip): ChipWorksView(chip: chip)
            case .favoriteItems: CollectionDetailView(collectionId: nil)
            case .collection(let id): CollectionDetailView(collectionId: id)
            case .works(let catalog): WorksView(catalog: catalog)
            case .videos: VideoLibraryView()
            case .shelf(let shelf): ShelfWorksView(shelf: shelf)
            case .categories(let kind, let catalog): CategoryBrowseView(kind: kind, catalog: catalog)
            case .catalog(let query): CatalogListView(query: query)
            case .onlineWork(let id): OnlineWorkView(productId: id)
            case .wishlist: WishlistView()
            case .catalogSearch: CatalogSearchView()
            case .serverSettings: ServerSettingsView()
            case .fanzaReviews(let productId, let cid): FanzaReviewsView(productId: productId, cid: cid)
            case .fanzaList(let list): FanzaListView(list: list)
            case .fanzaSearch: FanzaSearchView()
            case .fanzaOnlineWork(let ref): FanzaOnlineWorkView(ref: ref)
            case .voiceActor(let name): VoiceActorView(name: name)
            case .fanzaActress(let actress): FanzaActressView(actress: actress)
            }
        }
    }
}
