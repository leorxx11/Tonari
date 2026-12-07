import SwiftUI
import TonariCore

/// Every voice actor, circle or tag among a catalog's works with its work
/// count; the search tab browses the same lists over both catalogs.
struct CategoryBrowseView: View {
    let kind: WorkChip.Kind
    let catalog: Catalog

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var entries: [LibraryStats.Entry] = []
    @State private var byName = false
    @State private var filter = ""

    var body: some View {
        List(shown, id: \.name) { entry in
            Button { model.push(database.route(to: entry.name, in: category)) } label: {
                HStack(spacing: 14) {
                    Image(systemName: SearchView.symbol(kind))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: .circle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).lineLimit(1)
                        Text("\(entry.count) 部作品").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .searchable(text: $filter, prompt: "筛选\(kind.label(catalog))")
        .navigationTitle(kind.label(catalog))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(byName ? "按作品数" : "按名称") { byName.toggle() }
        }
        .task {
            await database.observe({ [category, catalog] db in
                LibraryStats(try Work.filter(Column("is_removed") == false).filter(catalog: catalog).fetchAll(db))[category]
            }) { entries = $0 }
        }
    }

    private var category: LibraryStats.Category { LibraryStats.Category(kind, catalog) }

    private var shown: [LibraryStats.Entry] {
        let matching = filter.isEmpty ? entries : entries.filter { $0.name.localizedStandardContains(filter) }
        return byName ? matching.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : matching
    }
}

/// A home shelf in full: 好久没播放 or 还没播放过.
struct ShelfWorksView: View {
    let shelf: HomeShelf

    @Environment(\.appDatabase) private var database
    @State private var works: [Work] = []
    @State private var trackCounts: [String: Int] = [:]
    @State private var videoWorks: Set<String> = []
    @State private var remoteIds: Set<String> = []

    var body: some View {
        List(works) { work in
            NavigationLink(value: Route.work(work.productId)) {
                WorkListRow(work: work, isRemote: work.importedFolderId.map(remoteIds.contains) ?? false, trackCount: trackCounts[work.productId] ?? 0)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .workContextMenu(work, trackCount: trackCounts[work.productId] ?? 0, hasVideo: videoWorks.contains(work.productId))
        }
        .listStyle(.plain)
        .overlay {
            if works.isEmpty {
                switch shelf {
                case .forgotten:
                    ContentUnavailableView("没有好久没播放的作品", systemImage: "clock", description: Text("一个月以上没播放过的作品会出现在这里"))
                case .unplayed:
                    ContentUnavailableView("作品都播放过了", systemImage: "checkmark.circle", description: Text("导入后还没播放过的作品会出现在这里"))
                }
            }
        }
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await database.observe({ [shelf] db in
                (try shelf.works(db), try WorkQueries.trackCounts(db), try WorkQueries.remoteFolderIds(db), try WorkQueries.videoWorkIds(db))
            }) {
                works = $0.0
                trackCounts = $0.1
                remoteIds = $0.2
                videoWorks = $0.3
            }
        }
    }
}

nonisolated enum HomeShelf: Hashable, Sendable {
    /// Played before, not for a month; longest ago first.
    case forgotten
    /// Never played since import; longest in the library first.
    case unplayed

    var title: String {
        switch self {
        case .forgotten: "好久没播放"
        case .unplayed: "还没播放过"
        }
    }

    func works(limit: Int? = nil, _ db: Database) throws -> [Work] {
        switch self {
        case .forgotten: try HomeQueries.forgotten(limit: limit, db)
        case .unplayed: try HomeQueries.unplayed(limit: limit, db)
        }
    }
}
