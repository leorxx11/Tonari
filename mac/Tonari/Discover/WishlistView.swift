import SwiftUI
import TonariCore

/// Local 心愿单: works noted on DLsite and FANZA to add to the library
/// later, newest first under each site.
struct WishlistView: View {
    @Environment(\.appDatabase) private var database
    @State private var entries: [WantedWorks.Entry] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(Catalog.allCases, id: \.self) { site in
                    let entries = entries.filter { Catalog.of($0.id) == site }
                    if !entries.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(site.label).font(.title3.bold())
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: site == .fanza ? 122 : 160), spacing: 18, alignment: .top)], spacing: 22) {
                                ForEach(entries) { WantedTile(entry: $0, site: site) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if loaded && entries.isEmpty {
                ContentUnavailableView(
                    "心愿单是空的", systemImage: "bookmark", description: Text("在发现里点书签，记下之后要放进资料库的作品")
                )
            }
        }
        .navigationTitle("心愿单")
        .toolbar {
            if entries.contains(where: \.imported) {
                Button("清除已入库") { try! database.clearImportedWanted() }
            }
        }
        .task {
            await database.observe(WantedWorks.all) {
                entries = $0
                loaded = true
            }
        }
    }
}

/// One the library already has fades, with a tick.
private struct WantedTile: View {
    let entry: WantedWorks.Entry
    let site: Catalog

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    private var route: Route {
        entry.imported ? .work(entry.id) : site == .fanza ? .fanzaOnlineWork(.number(entry.id)) : .onlineWork(entry.id)
    }

    var body: some View {
        Button { model.push(route) } label: {
            VStack(alignment: .leading, spacing: 1) {
                SiteCover(url: URL(string: entry.work.coverUrl)!, shape: site.coverShape)
                    .overlay(alignment: .topLeading) { if entry.imported { OwnedBadge() } }
                    .padding(.bottom, 7)
                Text(entry.work.title).fontWeight(.medium)
                Text(site == .fanza ? entry.id : entry.work.circle ?? entry.id).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .opacity(entry.imported ? 0.45 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(entry.work.title)
        .contextMenu {
            Button("移出心愿单", systemImage: "bookmark.slash") { model.setWanted(false, entry.work, database: database) }
            Button("复制编号", systemImage: "doc.on.doc") { model.copyNumber(entry.id) }
        }
    }
}
