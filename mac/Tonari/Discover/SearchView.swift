import SwiftUI
import TonariCore

/// What was searched for, kept while other sidebar pages are open.
struct SearchState {
    enum Scope: String, CaseIterable {
        case all = "全部"
        case library = "资料库"
        case dlsite = "DLsite"
        case fanza = "FANZA"
    }

    var query = ""
    /// The keyword the sites were last asked for, until the field is cleared.
    var submitted: String?
    var scope = Scope.all
    var dlsiteSort = CatalogSort.popular
    var fanzaSort = FanzaSearchSort.popular
    /// The names browsed while nothing is typed.
    var browsed = LibraryStats.Category.circles
    var browseByName = false
}

/// The one place to search the library, DLsite and FANZA. Recent searches
/// and the library's circles, people and tags to browse until something is
/// typed; the library then answers as you type, the sites on Return.
struct SearchView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""
    @FocusState private var focused: Bool
    @State private var works: [Work] = []
    @State private var stats = LibraryStats([])
    @State private var media = LibraryMedia()
    @State private var recents = RecentSearches()

    private static let recentShown = 6
    private static let nameLimit = 3
    /// People first.
    private static let nameOrder: [LibraryStats.Category] = [.voiceActors, .actresses, .circles, .makers, .genres]

    private var search: SearchState {
        get { window.searching }
        nonmutating set { window.searching = newValue }
    }
    private var keyword: String { search.query.trimmingCharacters(in: .whitespaces) }
    /// `#tag` looks through the library's tags only.
    private var isTag: Bool { keyword.hasPrefix("#") }

    var body: some View {
        @Bindable var window = window
        ScrollView {
            Group {
                if keyword.isEmpty {
                    browse
                } else {
                    switch search.scope {
                    case .all: everywhere
                    case .library: libraryResults
                    case .dlsite: siteResults { .dlsite(.search($0, search.dlsiteSort), floor) }
                    case .fanza: siteResults { .fanza(.search($0, search.fanzaSort)) }
                    }
                }
            }
            .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("搜索")
        .searchable(text: $window.searching.query, placement: .toolbar, prompt: "作品、番号、人物、#标签")
        .searchFocused($focused)
        .onSubmit(of: .search) { submit(keyword) }
        .onChange(of: search.query) {
            if search.query.isEmpty { search.submitted = nil }
        }
        .onChange(of: search.scope) {
            // Switching to a site asks it without another Return.
            if search.scope == .dlsite || search.scope == .fanza, !isTag, keyword != search.submitted { submit(keyword) }
        }
        .toolbar {
            ToolbarItem {
                Picker("范围", selection: $window.searching.scope) {
                    ForEach(SearchState.Scope.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            if search.scope == .dlsite {
                ToolbarItem { SiteSortMenu(sort: $window.searching.dlsiteSort, label: \.label) }
            }
            if search.scope == .fanza {
                ToolbarItem { SiteSortMenu(sort: $window.searching.fanzaSort, label: \.label) }
            }
        }
        .task(id: window.searchRequests) { focused = true }
        .task {
            await database.observe({ db in
                let works = try WorkQueries.library(sort: WorkSortField.fallback, source: .all, catalog: nil).fetchAll(db)
                return (works, LibraryStats(works), try LibraryMedia.fetch(db))
            }) {
                works = $0.0
                stats = $0.1
                media = $0.2
            }
        }
    }

    private func submit(_ keyword: String) {
        guard !keyword.isEmpty else { return }
        search.submitted = keyword
        recents.record(.query(keyword))
    }

    // MARK: - Nothing typed

    private var browse: some View {
        @Bindable var window = window
        return VStack(alignment: .leading, spacing: 26) {
            if !recents.items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("最近搜索").font(.title3.bold())
                        Spacer()
                        Button("清除") { recents.clear() }.buttonStyle(.borderless)
                    }
                    cards {
                        ForEach(recents.items.prefix(Self.recentShown)) { recentCard($0) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Text("分类浏览").font(.title3.bold())
                    Picker("分类", selection: $window.searching.browsed) {
                        ForEach(LibraryStats.Category.allCases, id: \.self) { Text($0.label) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    Spacer(minLength: 0)
                    Picker("排序", selection: $window.searching.browseByName) {
                        Text("按作品数").tag(false)
                        Text("按名称").tag(true)
                    }
                    .labelsHidden()
                    .buttonStyle(.borderless)
                    .fixedSize()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 28)], spacing: 0) {
                    ForEach(browseEntries, id: \.name) { entry in
                        Button { open(WorkChip(search.browsed.kind, entry.name), in: search.browsed) } label: {
                            HStack {
                                Text(entry.name).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(entry.count) 部").foregroundStyle(.secondary)
                            }
                            .frame(height: 38)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        // Inside the label it would stand upright.
                        .overlay(alignment: .bottom) { Divider() }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    private var browseEntries: [LibraryStats.Entry] {
        let entries = stats[search.browsed]
        return search.browseByName ? entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : entries
    }

    @ViewBuilder private func recentCard(_ item: RecentSearches.Item) -> some View {
        Group {
            switch item {
            case .query(let text):
                SearchCard(title: text, detail: "关键词", systemImage: "magnifyingglass") {
                    search.query = text
                    submit(text)
                }
            case .work(let productId, let title, let cover):
                SearchCard(title: title, detail: "作品 · \(productId)", cover: (productId, cover)) {
                    recents.record(item)
                    model.push(.work(productId))
                }
            case .chip(let chip):
                let found = LibraryStats.Category.allCases.lazy.filter { $0.kind == chip.kind }
                    .compactMap { category in stats[category].first { $0.name == chip.value }.map { (category, $0.count) } }.first
                nameCard(chip, in: found?.0, count: found?.1)
            }
        }
        .contextMenu {
            Button("移除", systemImage: "xmark") { recents.remove(at: [recents.items.firstIndex(of: item)!]) }
        }
    }

    // MARK: - Results

    /// 全部: a few names, then a row each of the library's, DLsite's and
    /// FANZA's works, whose headings switch to that scope.
    private var everywhere: some View {
        let result = LibrarySearch(keyword, works: works, stats: stats)
        let names = Self.nameOrder.flatMap { category in result[category].map { (category: category, entry: $0) } }.prefix(Self.nameLimit)
        let searchesSites = !isTag && !serverAddress.isEmpty
        let asked = searchesSites && keyword == search.submitted
        let sites: [(scope: SearchState.Scope, list: SiteList)] = asked
            ? [(.dlsite, .dlsite(.search(keyword, search.dlsiteSort), floor)), (.fanza, .fanza(.search(keyword, search.fanzaSort)))]
            : []
        let shown = sites.filter { !model.state(of: $0.list).foundNothing }
        return VStack(alignment: .leading, spacing: 26) {
            if !names.isEmpty {
                cards {
                    ForEach(names, id: \.entry) { nameCard(WorkChip($0.category.kind, $0.entry.name), in: $0.category, count: $0.entry.count) }
                }
                .padding(.horizontal, 24)
            }
            if !result.works.isEmpty {
                Shelf(title: "资料库 · \(result.works.count) 部") { search.scope = .library } tiles: {
                    ForEach(result.works) { tile($0).frame(width: 160) }
                }
            }
            ForEach(shown, id: \.scope) { site in
                SiteShelf(title: site.list.site.heading(total: model.state(of: site.list).total), list: site.list) { search.scope = site.scope }
            }
            if names.isEmpty && result.works.isEmpty && shown.isEmpty && (asked || !searchesSites) {
                ContentUnavailableView.search(text: keyword).padding(.top, 80)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: sites.map(\.list)) { await model.load(sites.map(\.list)) }
    }

    private var libraryResults: some View {
        let result = LibrarySearch(keyword, works: works, stats: stats)
        return VStack(alignment: .leading, spacing: 26) {
            if result.isEmpty {
                ContentUnavailableView.search(text: keyword).padding(.top, 80)
            }
            ForEach(Self.nameOrder.filter { !result[$0].isEmpty }, id: \.self) { category in
                VStack(alignment: .leading, spacing: 12) {
                    Text(category.label).font(.title3.bold())
                    cards {
                        ForEach(result[category], id: \.name) { nameCard(WorkChip(category.kind, $0.name), in: category, count: $0.count) }
                    }
                }
            }
            if !result.works.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("作品 · \(result.works.count) 部").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 18, alignment: .top)], spacing: 22) {
                        ForEach(result.works) { tile($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
    }

    /// One site's works in full for the last keyword submitted; without a
    /// server it asks for one.
    @ViewBuilder private func siteResults(_ list: (String) -> SiteList) -> some View {
        if isTag {
            ContentUnavailableView("# 标签只在资料库里搜", systemImage: "number").padding(.top, 80)
        } else if let submitted = search.submitted {
            let list = list(submitted)
            VStack(alignment: .leading, spacing: 12) {
                Text(list.site.heading(total: model.state(of: list).total)).font(.title3.bold())
                SiteGrid(list: list)
            }
            .padding(.horizontal, 24)
        }
    }

    // MARK: - Cards

    private func cards(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10, content: content)
    }

    private func tile(_ work: Work) -> some View {
        WorkTile(work: work, media: media[work]) {
            recents.record(.work(productId: work.productId, title: work.displayTitle, cover: work.mainImageLocalPath))
        }
    }

    /// `category` is nil for a recent name the library no longer has.
    private func nameCard(_ chip: WorkChip, in category: LibraryStats.Category?, count: Int?) -> some View {
        let detail = [category?.label ?? chip.kind.label, count.map { "\($0) 部作品" }].compactMap(\.self).joined(separator: " · ")
        return SearchCard(title: chip.value, detail: detail, systemImage: chip.kind.systemImage) { open(chip, in: category) }
    }

    private func open(_ chip: WorkChip, in category: LibraryStats.Category?) {
        recents.record(.chip(chip))
        model.push(category.map { database.route(to: chip.value, in: $0) } ?? .chip(chip))
    }
}

/// A name, work or keyword on a card.
private struct SearchCard: View {
    let title: String
    let detail: String
    var systemImage = ""
    /// A work's cover stands where the symbol would.
    var cover: (productId: String, path: String?)?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                if let cover {
                    WorkArtwork(productId: cover.productId, path: cover.path)
                        .frame(width: 45, height: 34)
                        .clipShape(.rect(cornerRadius: 5))
                } else {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(.quaternary, in: .circle)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.quinary, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
    }
}
