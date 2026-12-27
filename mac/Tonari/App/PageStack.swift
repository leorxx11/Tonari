import SwiftUI
import TonariCore

/// The sidebar's page with the pages opened from it, going back and forward
/// the way a browser does. The stack itself only knows how to go back.
struct PageStack: View {
    let root: SidebarItem

    @Environment(AppModel.self) private var model
    /// Where going back came from, the nearest last.
    @State private var forward: [NavigationPath] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.libraryPath) {
            page(root)
                .modifier(PageChrome(forward: $forward))
                .navigationDestination(for: Route.self) { route in
                    page(route)
                        .navigationBarBackButtonHidden()
                        .modifier(PageChrome(forward: $forward))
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
        case .home: HomeView()
        case .works: WorksView()
        case .favorites: CollectionDetailView(collectionId: nil)
        case .voiceActors: VoiceActorsView()
        case .history: PlayHistoryView()
        case .account(let account): CloudAccountView(account: account)
        case .server(let id): CloudServerView(serverId: id)
        case .collection(let id): CollectionDetailView(collectionId: id)
        }
    }

    /// Only the pages built so far; nothing here links to the others.
    @ViewBuilder private func page(_ route: Route) -> some View {
        switch route {
        case .work(let id): WorkDetailView(productId: id)
        case .files(let id, let folder, let highlight): WorkFilesView(productId: id, path: folder, highlight: highlight)
        case .chip(let chip): ChipWorksView(chip: chip)
        case .shelf(let shelf): ShelfWorksView(shelf: shelf)
        case .playHistory: PlayHistoryView()
        case .remoteFolder(let stack): CloudFolderView(stack: stack)
        default: fatalError("No page for \(route)")
        }
    }
}

/// The back and forward buttons, and the player bar floating over the bottom.
/// Each page carries the bar: a pushed page covers whatever is laid over the
/// stack.
private struct PageChrome: ViewModifier {
    @Binding var forward: [NavigationPath]

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.hasCurrent { PlayerBar() }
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
