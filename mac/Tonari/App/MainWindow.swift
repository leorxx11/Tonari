import Observation
import SwiftUI
import TonariCore

enum SidebarItem: Hashable {
    case search, home
    /// What's new on a site.
    case discover(Catalog)
    case wishlist
    case works(Catalog)
    case videos, favorites, voiceActors, actresses, history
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

/// What the main window shows around the pages: the sidebar's choice, the
/// panel beside the page and the picture filling the window. The menus reach
/// it too, so it belongs to the app rather than to a view.
@Observable
final class MainWindow {
    enum Panel { case lyrics, queue }

    var selection = SidebarItem.home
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
        showsPlayer = false
        gallery = nil
        model.libraryPath = NavigationPath()
        selection = .search
        searchRequests += 1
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
        model.libraryPath = NavigationPath(stack.indices.dropFirst().map { Route.remoteFolder(Array(stack.prefix($0 + 1))) })
        selection = .source(stack[0].sourceId)
    }
}
