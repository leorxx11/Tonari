import Observation
import SwiftUI
import TonariCore

enum SidebarItem: Hashable {
    case search, home, messages
    /// What's new on a site.
    case discover(Catalog)
    case wishlist
    case works(Catalog)
    case videos, favorites, downloads, voiceActors, actresses, history, stats
    case account(RemoteAccount)
    /// A WebDAV server, by id.
    case server(String)
    case collection(String)

    /// The item of the cloud source a remote file belongs to.
    static func source(_ sourceId: String) -> SidebarItem {
        RemoteAccount.allCases.first { $0.sourceId == sourceId }.map(SidebarItem.account) ?? .server(sourceId)
    }
}

/// What the file picker adds to the library.
enum ImportKind: Equatable {
    case works(Catalog)
    case videos
}

/// The pages opened from a sidebar page and how far each is scrolled.
private struct PagePlace {
    var path = NavigationPath()
    /// By the page's route, nil for the sidebar's own.
    var scrolls: [Route?: PageScroll] = [:]
}

struct PageScroll {
    var offset: CGFloat
    /// How many pages it is above the sidebar's.
    let depth: Int
}

/// What the main window shows around the pages: the sidebar's choice, the
/// panel beside the page and the picture filling the window. The menus reach
/// it too, so it belongs to the app rather than to a view.
@Observable
final class MainWindow {
    enum Panel { case lyrics, queue }

    private(set) var selection = SidebarItem.home
    /// Where the other sidebar pages were left, until the app quits.
    @ObservationIgnored private var left: [SidebarItem: PagePlace] = [:]
    /// How far the pages open now are scrolled, and how far those reopened
    /// were but have yet to go back to.
    @ObservationIgnored private var scrolls: [Route?: PageScroll] = [:]
    @ObservationIgnored private var unrestored: [Route?: PageScroll] = [:]
    /// The files read in each cloud folder, by source and path, so going back
    /// to one doesn't ask the server again.
    @ObservationIgnored private var listings: [String: [String: [RemoteEntry]]] = [:]
    var searching = SearchState()
    /// The settings window is the one in use, so notices show there.
    var usesSettings = false
    var panel: Panel?
    /// The player fills the window, with a panel of its own.
    var showsPlayer = false
    var playerPanel: Panel? = .lyrics
    var gallery: GallerySelection?
    /// A trailer or preview video, in a window of its own.
    var preview: PreviewVideo?
    /// The video's window is open.
    var showsVideo = false
    var isImporting = false
    private(set) var importKind = ImportKind.works(.dlsite)
    var serverForm: WebdavForm?
    var settingsTab = SettingsTab.general
    /// Bumped to put the cursor in the search field.
    private(set) var searchRequests = 0

    /// The panel on screen, in the player or beside the page.
    var shownPanel: Panel? {
        get { showsPlayer ? playerPanel : panel }
        set { if showsPlayer { playerPanel = newValue } else { panel = newValue } }
    }

    func pickFiles(for kind: ImportKind) {
        importKind = kind
        isImporting = true
    }

    func toggle(_ panel: Panel) {
        shownPanel = shownPanel == panel ? nil : panel
    }

    /// Opens the search page, whatever is over it.
    func search(in model: AppModel) {
        open(.search, in: model)
        searchRequests += 1
    }

    /// Opens one of the sidebar's pages, whatever is over it.
    func open(_ item: SidebarItem, in model: AppModel) {
        showsPlayer = false
        gallery = nil
        show(item, at: PagePlace(), in: model)
    }

    /// Goes back to one of the sidebar's pages as it was left, or to `first`
    /// when it hasn't been open yet.
    func select(_ item: SidebarItem, first: NavigationPath = NavigationPath(), in model: AppModel) {
        guard item != selection else { return }
        show(item, at: left[item] ?? PagePlace(path: first), in: model)
    }

    /// Has a page start over the next time it is selected.
    func forget(_ item: SidebarItem) {
        left[item] = nil
        listings = listings.filter { SidebarItem.source($0.key) != item }
    }

    func listing(of folder: RemoteEntry) -> [RemoteEntry]? {
        listings[folder.sourceId]?[folder.path]
    }

    /// Nil has the folder read anew when it is opened next.
    func keepListing(_ entries: [RemoteEntry]?, of folder: RemoteEntry) {
        listings[folder.sourceId, default: [:]][folder.path] = entries
    }

    private func show(_ item: SidebarItem, at place: PagePlace, in model: AppModel) {
        let depth = model.libraryPath.count
        left[selection] = PagePlace(
            path: model.libraryPath,
            scrolls: scrolls.merging(unrestored) { $1 }.filter { $0.value.depth <= depth }
        )
        scrolls = [:]
        unrestored = place.scrolls
        model.libraryPath = place.path
        selection = item
    }

    /// Where a page appearing now was scrolled to when its sidebar page was
    /// left; nil for one newly opened.
    func takeScroll(of route: Route?) -> PageScroll? {
        unrestored.removeValue(forKey: route)
    }

    func noteScroll(_ scroll: PageScroll, of route: Route?, under root: SidebarItem) {
        if selection == root { scrolls[route] = scroll }
    }

    /// Shows a work, unless its page is already the one open.
    func openWork(_ productId: String, in model: AppModel) {
        showsPlayer = false
        var path = model.libraryPath
        if !path.isEmpty { path.removeLast() }
        path.append(Route.work(productId))
        if path != model.libraryPath { model.push(.work(productId)) }
    }

    /// The pages down to where a cloud source was left, its root aside.
    func lastPath(under root: RemoteEntry) -> NavigationPath {
        NavigationPath(Array(BrowseLocation.routes(root).dropFirst()))
    }

    /// Shows a folder of a cloud source, with the folders above it to go
    /// back through.
    func openFolder(_ stack: [RemoteEntry], in model: AppModel) {
        showsPlayer = false
        keepListing(nil, of: stack.last!)
        let path = NavigationPath(stack.indices.dropFirst().map { Route.remoteFolder(Array(stack.prefix($0 + 1))) })
        show(.source(stack[0].sourceId), at: PagePlace(path: path), in: model)
    }
}
