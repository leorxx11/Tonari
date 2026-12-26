import SwiftUI
import TonariCore

struct RootView: View {
    @State private var selection: SidebarItem? = .home

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 300)
        } detail: {
            if let selection {
                ContentUnavailableView(selection.title, systemImage: selection.systemImage)
                    .navigationTitle(selection.title)
            }
        }
        .frame(minWidth: 800, minHeight: 500)
    }
}
