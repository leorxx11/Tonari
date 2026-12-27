import SwiftUI
import TonariCore

/// The sidebar's page with the pages opened from it, going back and forward
/// the way a browser does. The stack itself only knows how to go back.
struct PageStack: View {
    let root: SidebarItem

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    /// Where going back came from, the nearest last.
    @State private var forward: [NavigationPath] = []

    var body: some View {
        // The stack being replaced empties the path on its way out, by then
        // the next one's.
        let path = Binding(get: { model.libraryPath }, set: { if window.selection == root { model.libraryPath = $0 } })
        NavigationStack(path: path) {
            page(root)
                .modifier(ScrollMemory(root: root, route: nil))
                .modifier(PageChrome(forward: $forward))
                .navigationDestination(for: Route.self) { route in
                    page(route)
                        .modifier(ScrollMemory(root: root, route: route))
                        .navigationBarBackButtonHidden()
                        .modifier(PageChrome(forward: $forward))
                        // Else a page keeps what it loaded for the one that
                        // was as deep in the stack before.
                        .id([AnyHashable(root), AnyHashable(route)])
                }
        }
        .onChange(of: model.libraryPath) { old, new in
            if new.count < old.count {
                forward.append(old)
            } else if new == forward.last {
                forward.removeLast()
            } else {
                forward = []
            }
        }
    }

    @ViewBuilder private func page(_ item: SidebarItem) -> some View {
        switch item {
        case .search: SearchView()
        case .home: HomeView()
        case .messages: MessagesView()
        case .discover(let site): DiscoverView(site: site)
        case .wishlist: WishlistView()
        case .works(let catalog): WorksView(catalog: catalog)
        case .videos: VideoLibraryView()
        case .favorites: CollectionDetailView(collectionId: nil)
        case .downloads: DownloadsView()
        case .voiceActors: VoiceActorsView()
        case .actresses: ActressesView()
        case .history: PlayHistoryView()
        case .stats: ListenStatsView()
        case .account(let account): CloudAccountView(account: account)
        case .server(let id): CloudServerView(serverId: id)
        case .collection(let id): CollectionDetailView(collectionId: id)
        }
    }

    @ViewBuilder private func page(_ route: Route) -> some View {
        switch route {
        case .work(let id): workPage(id)
        case .files(let id, let folder, let highlight): WorkFilesView(productId: id, path: folder, highlight: highlight)
        case .chip(let chip): ChipWorksView(chip: chip)
        case .shelf(let shelf): ShelfWorksView(shelf: shelf)
        case .playHistory: PlayHistoryView()
        case .remoteFolder(let stack): CloudFolderView(stack: stack)
        default: sitePage(route)
        }
    }

    /// What's read live from DLsite or FANZA, and the last of the pages built
    /// so far; nothing here links to the others.
    @ViewBuilder private func sitePage(_ route: Route) -> some View {
        switch route {
        case .fanzaReviews(let productId, let cid): FanzaReviewsView(productId: productId, cid: cid)
        case .catalog(let query): CatalogListView(query: query)
        case .onlineWork(let id): OnlineWorkView(productId: id)
        case .fanzaList(let list): FanzaListView(list: list)
        case .fanzaOnlineWork(let ref): FanzaOnlineWorkView(ref: ref)
        case .voiceActor(let name): VoiceActorView(name: name)
        case .fanzaActress(let actress): FanzaActressView(actress: actress)
        default: fatalError("No page for \(route)")
        }
    }

    @ViewBuilder private func workPage(_ id: String) -> some View {
        switch Catalog.of(id) {
        case .dlsite: WorkDetailView(productId: id)
        case .fanza: FanzaDetailView(productId: id)
        }
    }
}

/// Notes how far a page is scrolled, and takes it back there when its sidebar
/// page is reopened, once what it shows has loaded.
private struct ScrollMemory: ViewModifier {
    let root: SidebarItem
    let route: Route?

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @State private var position = ScrollPosition()
    @State private var depth: Int?
    @State private var target: CGFloat?

    private struct Extent: Equatable {
        let offset: CGFloat
        let limit: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Extent.self) {
                let insets = $0.contentInsets.top + $0.contentInsets.bottom
                return Extent(offset: $0.contentOffset.y + $0.contentInsets.top, limit: $0.contentSize.height + insets - $0.containerSize.height)
            } action: { _, extent in
                if let target {
                    guard extent.limit >= target else { return }
                    self.target = nil
                    position.scrollTo(y: target)
                } else if let depth {
                    window.noteScroll(PageScroll(offset: extent.offset, depth: depth), of: route, under: root)
                }
            }
            // Scrolled by hand before it all loaded: that's the place now.
            .onScrollPhaseChange { _, phase in if phase == .interacting { target = nil } }
            .onAppear {
                guard depth == nil else { return }
                let scroll = window.takeScroll(of: route)
                depth = scroll?.depth ?? (route == nil ? 0 : model.libraryPath.count)
                target = scroll?.offset
            }
    }
}

/// The back and forward buttons, and the player bar floating over the bottom.
/// Each page carries the bar: a pushed page covers whatever is laid over the
/// stack.
private struct PageChrome: ViewModifier {
    @Binding var forward: [NavigationPath]

    @Environment(AppModel.self) private var model
    @Environment(NowPlaying.self) private var nowPlaying

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if nowPlaying.hasCurrent { PlayerBar() }
            }
            .toolbar {
                if !model.libraryPath.isEmpty || !forward.isEmpty {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("后退", systemImage: "chevron.left") { model.libraryPath.removeLast() }
                            .keyboardShortcut("[")
                            .disabled(model.libraryPath.isEmpty)
                        Button("前进", systemImage: "chevron.right") { model.libraryPath = forward.last! }
                            .keyboardShortcut("]")
                            .disabled(forward.isEmpty)
                    }
                }
            }
    }
}
