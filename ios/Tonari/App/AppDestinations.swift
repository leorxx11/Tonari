import SwiftUI
import TonariCore

extension View {
    /// Destinations reachable from any tab's navigation stack.
    func appDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .remoteFolder(let stack): RemoteBrowserView(stack: stack)
            case .cloudDrives: CloudDrivesView()
            case .p115Login: P115LoginView()
            case .p115Settings: P115SettingsView()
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
            case .serverSettings: ServerSettingsView()
            case .fanzaReviews(let productId, let cid): FanzaReviewsView(productId: productId, cid: cid)
            case .fanzaList(let list): FanzaListView(list: list)
            case .fanzaOnlineWork(let ref): FanzaOnlineWorkView(ref: ref)
            case .voiceActor(let name): VoiceActorView(name: name)
            case .fanzaActress(let actress): FanzaActressView(actress: actress)
            }
        }
    }
}
