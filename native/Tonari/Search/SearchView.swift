import SwiftUI
import TonariCore

/// The search tab, the one place to search the library, DLsite and FANZA.
/// Three states, after Apple Music: browsing circles, voice actors,
/// actresses, makers and tags before the field is touched; recent searches
/// once it is focused; results once something is typed, with the scope bar
/// appearing only then. The library answers as you type, the sites once the
/// keyword is submitted.
struct SearchView: View {
    enum Scope: String, CaseIterable {
        case all = "全部"
        case library = "资料库"
        case dlsite = "DLsite"
        case fanza = "FANZA"
    }

    /// What the sites were asked for under 全部.
    private struct SiteLoad: Equatable {
        let query: CatalogQuery
        let floor: DLsiteFloor
        let list: FanzaList
    }

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""
    @State private var query = ""
    /// The keyword the sites were last asked for.
    @State private var submitted: String?
    @State private var scope = Scope.all
    @State private var dlsiteSort = CatalogSort.popular
    @State private var fanzaSort = FanzaSearchSort.popular
    @State private var works: [Work] = []
    @State private var stats = LibraryStats([])
    @State private var trackCounts: [String: Int] = [:]
    @State private var videoWorks: Set<String> = []
    @State private var remoteIds: Set<String> = []
    @State private var recents = RecentSearches()
    @State private var browsed = LibraryStats.Category.circles
    @State private var browseByName = false

    private var keyword: String { query.trimmingCharacters(in: .whitespaces) }
    /// `#tag` looks through the library's tags only.
    private var isTag: Bool { keyword.hasPrefix("#") }
    private var dlsiteQuery: CatalogQuery { .search(keyword, dlsiteSort) }
    private var fanzaList: FanzaList { .search(keyword, fanzaSort) }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.searchPath) {
            SearchPhase { searching in
                if keyword.isEmpty {
                    List {
                        if searching { recent } else { browse }
                    }
                    .listStyle(.plain)
                } else {
                    switch scope {
                    case .all: everywhere
                    case .library: List { libraryResults }.listStyle(.plain)
                    case .dlsite: siteResults(.dlsite)
                    case .fanza: siteResults(.fanza)
                    }
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, isPresented: $model.searchPresented, prompt: "作品、番号、人物、#标签")
            .searchScopes($scope, activation: .onTextEntry) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue) }
            }
            .onSubmit(of: .search) { submit(keyword) }
            .onChange(of: scope) {
                // Switching to a site asks it without another tap.
                if scope == .dlsite || scope == .fanza, !isTag, keyword != submitted { submit(keyword) }
            }
            .appDestinations()
        }
        .task {
            await database.observe({ db in
                let works = try WorkQueries.library(sort: WorkSort(field: .releaseDate, descending: true), source: .all, catalog: nil).fetchAll(db)
                return (works, LibraryStats(works), try WorkQueries.trackCounts(db), try WorkQueries.videoWorkIds(db), try WorkQueries.remoteFolderIds(db))
            }) {
                works = $0.0
                stats = $0.1
                trackCounts = $0.2
                videoWorks = $0.3
                remoteIds = $0.4
            }
        }
    }

    private func submit(_ keyword: String) {
        guard !keyword.isEmpty else { return }
        submitted = keyword
        recents.record(.query(keyword))
    }

    /// Only the keyboard goes; the field stays open, as after a submit.
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: - Empty field

    @ViewBuilder private var recent: some View {
        if recents.items.isEmpty {
            Text("输入作品名、RJ 号、番号、声优、女优、社团、片商，或用 # 搜标签")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
                .listRowSeparator(.hidden)
        } else {
            Section {
                ForEach(recents.items) { item in
                    recentRow(item)
                }
                .onDelete { recents.remove(at: $0) }
            } header: {
                HStack {
                    Text("最近搜索").font(.title3.bold()).foregroundStyle(.primary)
                    Spacer()
                    Button("清除") { recents.clear() }.font(.body)
                }
                .textCase(nil)
            }
        }
    }

    private var browse: some View {
        Section {
            ForEach(browseEntries, id: \.name) { entry in
                chipRow(WorkChip(browsed.kind, entry.name), in: browsed, count: entry.count)
            }
        } header: {
            VStack(spacing: 10) {
                HStack {
                    Text("分类浏览").font(.title3.bold()).foregroundStyle(.primary)
                    Spacer()
                    Button(browseByName ? "按作品数" : "按名称") { browseByName.toggle() }.font(.body)
                }
                Picker("分类", selection: $browsed) {
                    ForEach(LibraryStats.Category.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.segmented)
            }
            .textCase(nil)
            .padding(.bottom, 6)
        }
    }

    private var browseEntries: [LibraryStats.Entry] {
        let entries = stats[browsed]
        return browseByName ? entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : entries
    }

    @ViewBuilder private func recentRow(_ item: RecentSearches.Item) -> some View {
        switch item {
        case .query(let text):
            Button {
                query = text
                submit(text)
                dismissKeyboard()
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .frame(width: 48, height: 48)
                    Text(text)
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        case .work(let productId, let title, let cover):
            workRow(productId: productId, title: title, cover: cover, detail: "作品 · \(productId)")
        case .chip(let chip):
            let found = LibraryStats.Category.allCases.lazy.filter { $0.kind == chip.kind }
                .compactMap { category in stats[category].first { $0.name == chip.value }.map { (category, $0.count) } }.first
            chipRow(chip, in: found?.0, count: found?.1, kindLabel: found?.0.label ?? chip.kind.label)
        }
    }

    // MARK: - Results

    private static let nameLimit = 3
    /// People first, under 全部.
    private static let nameOrder: [LibraryStats.Category] = [.voiceActors, .actresses, .circles, .makers, .genres]

    /// 全部: a few names, then a shelf each of the library's, DLsite's and
    /// FANZA's works, whose headings switch to that scope.
    private var everywhere: some View {
        let result = LibrarySearch(keyword, works: works, stats: stats)
        let names = Self.nameOrder.flatMap { category in result[category].map { (category: category, entry: $0) } }.prefix(Self.nameLimit)
        let searchesSites = !isTag && !serverAddress.isEmpty
        let asked = searchesSites && keyword == submitted
        let dlsite = model.discover.list(dlsiteQuery, floor: floor)
        let fanza = model.fanzaDiscover.list(fanzaList)
        let showsDLsite = asked && !dlsite.foundNothing
        let showsFanza = asked && !fanza.foundNothing
        let owned = Set(works.map(\.productId))
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(spacing: 0) {
                    if searchesSites && !asked {
                        siteSearchRow("DLsite 和 FANZA").padding(.vertical, 6)
                        Divider().padding(.leading, 62)
                    }
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        chipRow(WorkChip(name.category.kind, name.entry.name), in: name.category, count: name.entry.count, kindLabel: name.category.label)
                            .padding(.vertical, 6)
                        Divider().padding(.leading, 62)
                    }
                }
                .padding(.horizontal, 16)
                if !result.works.isEmpty {
                    TileShelf(title: "资料库 · \(result.works.count) 部") { scope = .library } tiles: {
                        ForEach(result.works) { work in
                            Button { open(productId: work.productId, title: work.displayTitle, cover: work.mainImageLocalPath) } label: {
                                WorkGridCell(work: work, isRemote: work.importedFolderId.map(remoteIds.contains) ?? false).frame(width: 150)
                            }
                            .buttonStyle(.plain)
                            .workContextMenu(work, trackCount: trackCounts[work.productId] ?? 0, hasVideo: videoWorks.contains(work.productId))
                        }
                    }
                }
                if showsDLsite {
                    CatalogShelf(title: Catalog.dlsite.heading(total: dlsite.total), list: dlsite, owned: owned) { scope = .dlsite } retry: {
                        await model.discover.refresh(dlsiteQuery, floor: floor)
                    }
                }
                if showsFanza {
                    FanzaShelf(title: Catalog.fanza.heading(total: fanza.total), list: fanza, owned: owned) { scope = .fanza } retry: {
                        await model.fanzaDiscover.refresh(fanzaList)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if names.isEmpty && result.works.isEmpty && (asked || !searchesSites) && !showsDLsite && !showsFanza {
                ContentUnavailableView.search(text: keyword)
            }
        }
        .task(id: asked ? SiteLoad(query: dlsiteQuery, floor: floor, list: fanzaList) : nil) {
            guard asked else { return }
            async let dlsite: Void = model.discover.load(dlsiteQuery, floor: floor)
            async let fanza: Void = model.fanzaDiscover.load(fanzaList)
            _ = await (dlsite, fanza)
        }
    }

    @ViewBuilder private var libraryResults: some View {
        let result = LibrarySearch(keyword, works: works, stats: stats)
        if result.isEmpty {
            ContentUnavailableView.search(text: keyword)
                .listRowSeparator(.hidden)
        }
        if !result.works.isEmpty {
            Section("作品") {
                ForEach(result.works) { work in
                    workRow(
                        productId: work.productId, title: work.displayTitle, cover: work.mainImageLocalPath,
                        detail: [work.productId, work.circleName].compactMap(\.self).joined(separator: " · ")
                    )
                }
            }
        }
        ForEach(LibraryStats.Category.allCases.filter { !result[$0].isEmpty }, id: \.self) { category in
            Section(category.label) {
                ForEach(result[category], id: \.name) { entry in
                    chipRow(WorkChip(category.kind, entry.name), in: category, count: entry.count)
                }
            }
        }
    }

    /// One site's works in full; without a server the list asks for one.
    @ViewBuilder private func siteResults(_ site: Catalog) -> some View {
        if isTag {
            ContentUnavailableView("# 标签只在资料库里搜", systemImage: "number")
        } else if keyword == submitted || serverAddress.isEmpty {
            switch site {
            case .dlsite:
                CatalogList(query: dlsiteQuery) {
                    SearchResultsBar(total: model.discover.list(dlsiteQuery, floor: floor).total, sort: $dlsiteSort, label: \.label)
                }
            case .fanza:
                FanzaListContent(list: fanzaList) {
                    SearchResultsBar(total: model.fanzaDiscover.list(fanzaList).total, sort: $fanzaSort, label: \.label)
                }
            }
        } else {
            List { siteSearchRow(site.label) }.listStyle(.plain)
        }
    }

    // MARK: - Rows

    private func open(productId: String, title: String, cover: String?) {
        recents.record(.work(productId: productId, title: title, cover: cover))
        model.searchPath.append(Route.work(productId))
    }

    /// Stands where the sites' results will be until the keyword is submitted.
    private func siteSearchRow(_ sites: String) -> some View {
        Button {
            submit(keyword)
            dismissKeyboard()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "globe").font(.title3).frame(width: 48, height: 48)
                Text("在 \(sites) 搜索“\(keyword)”").lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.tint)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func workRow(productId: String, title: String, cover: String?, detail: String) -> some View {
        Button { open(productId: productId, title: title, cover: cover) } label: {
            HStack(spacing: 14) {
                WorkArtwork(productId: productId, path: cover)
                    .frame(width: 48, height: 48)
                    .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// `category` is nil for a recent name the library no longer has.
    private func chipRow(_ chip: WorkChip, in category: LibraryStats.Category?, count: Int?, kindLabel: String? = nil) -> some View {
        Button {
            recents.record(.chip(chip))
            model.searchPath.append(category.map { database.route(to: chip.value, in: $0) } ?? .chip(chip))
        } label: {
            HStack(spacing: 14) {
                Image(systemName: Self.symbol(chip.kind))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
                    .background(Color(.tertiarySystemFill), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chip.value).lineLimit(1)
                    let detail = [kindLabel, count.map { "\($0) 部作品" }].compactMap(\.self)
                    if !detail.isEmpty {
                        Text(detail.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    static func symbol(_ kind: WorkChip.Kind) -> String {
        switch kind {
        case .voiceActor: "person.fill"
        case .circle: "building.2.fill"
        case .genre: "number"
        case .series: "books.vertical.fill"
        case .scenarioWriter: "pencil"
        case .illustrator: "paintbrush.fill"
        case .musician: "music.note"
        }
    }
}

/// Hands `isSearching` to the list; it is only set for views inside the
/// searchable container, not the view that declares it.
private struct SearchPhase<Content: View>: View {
    @Environment(\.isSearching) private var isSearching
    @ViewBuilder let content: (Bool) -> Content

    var body: some View { content(isSearching) }
}

/// Tops a site's results with how many there are and their order. In the
/// list rather than the toolbar, which an open search field hides.
private struct SearchResultsBar<Sort: Hashable & CaseIterable>: View where Sort.AllCases: RandomAccessCollection {
    let total: Int?
    @Binding var sort: Sort
    let label: KeyPath<Sort, String>

    var body: some View {
        HStack {
            Text(total.map { "\(Formatting.count($0)) 部" } ?? " ").foregroundStyle(.secondary)
            Spacer()
            Menu {
                Picker("排序", selection: $sort) {
                    ForEach(Sort.allCases, id: \.self) { Text($0[keyPath: label]) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(sort[keyPath: label])
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
            }
        }
        .font(.subheadline)
        .listRowSeparator(.hidden, edges: .top)
    }
}

/// Searches picked on this device, newest first. Kept in user defaults, not
/// the database, so backups leave them out.
@Observable
final class RecentSearches {
    enum Item: Codable, Hashable, Identifiable {
        case query(String)
        case work(productId: String, title: String, cover: String?)
        case chip(WorkChip)

        var id: String {
            switch self {
            case .query(let text): "query:\(text)"
            case .work(let productId, _, _): "work:\(productId)"
            case .chip(let chip): "chip:\(chip.kind.rawValue):\(chip.value)"
            }
        }
    }

    private static let key = "search.recent"
    private static let limit = 20

    private(set) var items: [Item]

    init() {
        items = UserDefaults.standard.string(forKey: Self.key).map { try! JSONDecoder().decode([Item].self, from: Data($0.utf8)) } ?? []
    }

    func record(_ item: Item) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        items = Array(items.prefix(Self.limit))
        save()
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() {
        // A JSON string rather than data, so backups (string / number / list prefs only) carry it.
        UserDefaults.standard.set(String(decoding: try! JSONEncoder().encode(items), as: UTF8.self), forKey: Self.key)
    }
}

/// Every work sharing a voice actor, circle, series or tag, in the
/// library's sort and view mode.
struct ChipWorksView: View {
    let chip: WorkChip

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var works: [Work] = []
    @State private var trackCounts: [String: Int] = [:]
    @State private var videoWorks: Set<String> = []
    @State private var remoteIds: Set<String> = []

    /// FANZA's names for the chip's kind when every work found is FANZA's.
    private var catalog: Catalog {
        !works.isEmpty && works.allSatisfy { Catalog.of($0.productId) == .fanza } ? .fanza : .dlsite
    }

    var body: some View {
        WorkCollectionView(works: works, trackCounts: trackCounts, videoWorks: videoWorks, remoteIds: remoteIds)
            .navigationTitle(chip.value)
            .navigationSubtitle("\(chip.kind.label(catalog)) · \(works.count) 部作品")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: model.sort) {
                let request = WorkQueries.library(sort: model.sort, source: .all, catalog: nil)
                let chip = chip
                await database.observe({ db in
                    (
                        try request.fetchAll(db).filter { chip.matches($0) },
                        try WorkQueries.trackCounts(db),
                        try WorkQueries.remoteFolderIds(db),
                        try WorkQueries.videoWorkIds(db)
                    )
                }) {
                    works = $0.0
                    trackCounts = $0.1
                    remoteIds = $0.2
                    videoWorks = $0.3
                }
            }
    }
}
