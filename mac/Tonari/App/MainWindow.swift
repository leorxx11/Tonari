import Observation
import TonariCore

enum SidebarItem: Hashable {
    case home
    case works, favorites, voiceActors, history
    case collection(String)
}

/// What the main window shows around the pages: the sidebar's choice, the
/// panel beside the page and the picture filling the window. The menus reach
/// it too, so it belongs to the app rather than to a view.
@Observable
final class MainWindow {
    enum Panel { case lyrics, queue }

    var selection = SidebarItem.home
    var panel: Panel?
    var gallery: GallerySelection?
    var pickingFolder = false

    func toggle(_ panel: Panel) {
        self.panel = self.panel == panel ? nil : panel
    }
}
