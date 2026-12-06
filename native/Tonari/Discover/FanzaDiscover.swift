import Observation
import SwiftUI
import TonariCore

/// FANZA lists read through the Tonari server, kept for the session. The
/// discover tab's own lists are saved too, so a cold start shows the last
/// ones at once, as `DiscoverStore` does for DLsite.
@Observable
final class FanzaDiscoverStore {
    struct List {
        var items: [FanzaListItem] = []
        var total: Int?
        var pages = 0
        var hasMore = false
        var loading = false
        var error: String?
    }

    private(set) var lists: [FanzaList: List] = [:]
    /// FANZA works opened live this session, by how they were opened, so
    /// opening one again shows it at once; pulling down fetches it afresh.
    private(set) var works: [FanzaWorkRef: Work] = [:]
    private var saved: [String: SavedList]

    init() {
        let file = Self.file
        saved = FileManager.default.fileExists(atPath: file.path)
            ? (try? JSONDecoder().decode([String: SavedList].self, from: Data(contentsOf: file))) ?? [:]
            : [:]
        for (name, list) in Self.keptLists {
            guard let page = saved[name]?.page else { continue }
            lists[list] = List(items: page.items, total: page.total, pages: 1, hasMore: page.hasMore)
        }
    }

    func list(_ list: FanzaList) -> List {
        lists[list] ?? List()
    }

    func remember(_ work: Work, for ref: FanzaWorkRef) {
        works[ref] = work
    }

    /// The first page, unless this list was read already.
    func load(_ list: FanzaList) async {
        guard lists[list] == nil else { return }
        await fetch(list, replacing: true)
    }

    func refresh(_ list: FanzaList) async {
        guard lists[list]?.loading != true else { return }
        await fetch(list, replacing: true)
    }

    func loadMore(_ list: FanzaList) async {
        guard let current = lists[list], current.hasMore, !current.loading else { return }
        await fetch(list, replacing: false)
    }

    /// At launch: refetches, one after another, the saved lists older than
    /// `DiscoverStore.staleAfter`.
    func refreshStale(now: Date = .now) async {
        guard TonariServer.isConfigured else { return }
        let stale = saved.filter { now.timeIntervalSince($0.value.fetchedAt) > DiscoverStore.staleAfter }
        for name in stale.keys { await refresh(Self.keptLists[name]!) }
    }

    private func fetch(_ list: FanzaList, replacing: Bool) async {
        var state = lists[list] ?? List()
        state.loading = true
        state.error = nil
        lists[list] = state
        let page = replacing ? 1 : state.pages + 1
        do {
            let result = try await TonariServer.configured().list(list, page: page)
            // A list can shift between two pages, repeating a work.
            let seen = replacing ? [] : Set(state.items.map(\.id))
            state.items = (replacing ? [] : state.items) + result.items.filter { !seen.contains($0.id) }
            state.total = result.total
            state.pages = page
            state.hasMore = result.hasMore
            if replacing { save(list, result) }
        } catch {
            state.error = error.localizedDescription
        }
        state.loading = false
        lists[list] = state
    }

    // MARK: - Saved lists

    private struct SavedList: Codable {
        let page: FanzaListPage
        let fetchedAt: Date
    }

    nonisolated static let file = URL.cachesDirectory.appending(path: "discover_fanza.json")

    /// The discover tab's own lists, the only ones kept, by the name each is
    /// saved under.
    private static let keptLists: [String: FanzaList] = [
        "ranking.daily": .ranking(.daily), "ranking.weekly": .ranking(.weekly), "ranking.monthly": .ranking(.monthly),
        "new": .newReleases, "sale": .sale,
    ]

    private func save(_ list: FanzaList, _ page: FanzaListPage) {
        guard let name = Self.keptLists.first(where: { $0.value == list })?.key else { return }
        saved[name] = SavedList(page: page, fetchedAt: .now)
        do {
            try JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
        } catch {
            DiagnosticLog.shared.write("discover", "save_failed", ["error": "\(error)"])
        }
    }
}

/// The FANZA side of the discover tab: the top five of a ranking, new
/// releases and what's on sale.
struct FanzaDiscoverSections: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @AppStorage(Self.termKey) private var term = FanzaRankingTerm.daily
    /// Saved only along with a token, so it alone tells the server is set.
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""
    @State private var owned: Set<String> = []

    static let termKey = "discover.fanza.rankingTerm"
    private static let rankingPreview = 5

    var body: some View {
        if serverAddress.isEmpty {
            ContentUnavailableView {
                Label("先设置服务器", systemImage: "server.rack")
            } description: {
                Text("FANZA 的排行、新作和特价经 Tonari 服务器读取")
            } actions: {
                Button("设置服务器") { model.openServerSettings() }.buttonStyle(.borderedProminent)
            }
            .padding(.top, 40)
        } else {
            VStack(alignment: .leading, spacing: 26) {
                rankingSection
                rowSection(.newReleases, title: "新作")
                rowSection(.sale, title: "特价中")
            }
            .task(id: term) { await model.fanzaDiscover.load(.ranking(term)) }
            .task {
                async let new: Void = model.fanzaDiscover.load(.newReleases)
                async let sale: Void = model.fanzaDiscover.load(.sale)
                _ = await (new, sale)
            }
            .task { await database.observe(LibraryIds.fetch) { owned = $0 } }
        }
    }

    /// Pull to refresh on the discover tab.
    static func refresh(_ store: FanzaDiscoverStore, term: FanzaRankingTerm) async {
        async let ranking: Void = store.refresh(.ranking(term))
        async let new: Void = store.refresh(.newReleases)
        async let sale: Void = store.refresh(.sale)
        _ = await (ranking, new, sale)
    }

    private func header(_ title: String, list: FanzaList) -> some View {
        Button { model.push(.fanzaList(list)) } label: {
            HStack(spacing: 4) {
                Text(title).font(.title3.bold())
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var rankingSection: some View {
        let list = model.fanzaDiscover.list(.ranking(term))
        return VStack(alignment: .leading, spacing: 10) {
            header("排行榜", list: .ranking(term))
            Picker("榜单", selection: $term) {
                ForEach(FanzaRankingTerm.allCases, id: \.self) { Text($0.label) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            VStack(spacing: 0) {
                ForEach(0..<Self.rankingPreview, id: \.self) { index in
                    Group {
                        if index < list.items.count {
                            let item = list.items[index]
                            NavigationLink(value: item.route(in: owned)) {
                                FanzaRow(item: item, owned: item.isOwned(in: owned)).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        } else {
                            FanzaRowPlaceholder(rank: index + 1)
                        }
                    }
                    .padding(.vertical, 6)
                    if index < Self.rankingPreview - 1 { Divider().padding(.leading, 40) }
                }
            }
            .padding(.horizontal, 16)
            .overlay { retry(list, .ranking(term)) }
        }
    }

    private func rowSection(_ query: FanzaList, title: String) -> some View {
        let list = model.fanzaDiscover.list(query)
        return VStack(alignment: .leading, spacing: 10) {
            header(title, list: query)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    if list.items.isEmpty {
                        ForEach(0..<3, id: \.self) { _ in FanzaTilePlaceholder() }
                    } else {
                        ForEach(list.items) { FanzaTile(item: $0, owned: owned) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollDisabled(list.items.isEmpty)
            .overlay { retry(list, query) }
        }
    }

    /// Over the placeholders of a list that failed to load.
    @ViewBuilder private func retry(_ state: FanzaDiscoverStore.List, _ list: FanzaList) -> some View {
        if state.items.isEmpty, !state.loading, state.error != nil {
            Button("加载失败，点此重试", systemImage: "arrow.clockwise") {
                Task { await model.fanzaDiscover.refresh(list) }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
        }
    }
}

/// A FANZA list as its own page: a whole ranking with its term, new
/// releases or sales, loading more as the end scrolls in.
struct FanzaListView: View {
    @State private var list: FanzaList
    /// Shared with the discover tab's ranking picker.
    @AppStorage(FanzaDiscoverSections.termKey) private var rankingTerm = FanzaRankingTerm.daily

    init(list: FanzaList) {
        _list = State(initialValue: list)
    }

    var body: some View {
        FanzaListContent(list: list) { EmptyView() }
            .navigationTitle(list.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if case .ranking(let term) = list {
                    Menu {
                        Picker("榜单", selection: Binding(get: { term }, set: { new in
                            list = .ranking(new)
                            rankingTerm = new
                        })) {
                            ForEach(FanzaRankingTerm.allCases, id: \.self) { Text($0.label) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(term.label)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        }
                    }
                }
            }
    }
}

/// Searches FANZA's AV floor from the discover tab.
struct FanzaSearchView: View {
    @State private var text = ""
    @State private var list: FanzaList?
    @State private var searching = true

    var body: some View {
        Group {
            if let list {
                FanzaListContent(list: list) { EmptyView() }
            } else {
                ContentUnavailableView("搜索 FANZA", systemImage: "magnifyingglass", description: Text("按标题、女优、番号搜索 FANZA 的视频"))
            }
        }
        .searchable(text: $text, isPresented: $searching, prompt: "搜索 FANZA")
        .onSubmit(of: .search) {
            let keyword = text.trimmingCharacters(in: .whitespaces)
            if !keyword.isEmpty { list = .search(keyword, sort) }
        }
        .navigationTitle("搜索 FANZA")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .search(let keyword, let sort) = list {
                Menu("排序", systemImage: "arrow.up.arrow.down") {
                    Picker("排序", selection: Binding(get: { sort }, set: { list = .search(keyword, $0) })) {
                        ForEach(FanzaSearchSort.allCases, id: \.self) { Text($0.label) }
                    }
                }
            }
        }
    }

    private var sort: FanzaSearchSort {
        if case .search(_, let sort) = list { sort } else { .popular }
    }
}

/// One FANZA list as rows under an optional header, loading more as the
/// end scrolls in; works already in the library open their library page.
struct FanzaListContent<Header: View>: View {
    let list: FanzaList
    @ViewBuilder let header: () -> Header

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var owned: Set<String> = []

    var body: some View {
        let state = model.fanzaDiscover.list(list)
        List {
            header()
            ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                NavigationLink(value: item.route(in: owned)) {
                    FanzaRow(item: item, owned: item.isOwned(in: owned))
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .onAppear {
                    if index == state.items.count - 1 { Task { await model.fanzaDiscover.loadMore(list) } }
                }
            }
            if state.items.isEmpty && state.error == nil && (state.loading || state.pages == 0) {
                ForEach(0..<8, id: \.self) { index in
                    FanzaRowPlaceholder(rank: list.isRanking ? index + 1 : nil)
                }
            } else if state.loading {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .overlay {
            if let error = state.error, state.items.isEmpty {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("重试") { Task { await model.fanzaDiscover.refresh(list) } }
                }
            } else if !state.loading, state.pages > 0, state.items.isEmpty {
                ContentUnavailableView("没有作品", systemImage: "tray")
            }
        }
        .refreshable { await model.fanzaDiscover.refresh(list) }
        .task(id: list) { await model.fanzaDiscover.load(list) }
        .task { await database.observe(LibraryIds.fetch) { owned = $0 } }
    }
}

extension FanzaList {
    var title: String {
        switch self {
        case .ranking: "排行榜"
        case .newReleases: "新作"
        case .sale: "特价中"
        case .search(let word, _): word
        case .actress: "女优作品"
        }
    }

    var isRanking: Bool {
        if case .ranking = self { true } else { false }
    }
}

extension FanzaListItem {
    func isOwned(in library: Set<String>) -> Bool {
        number.map(library.contains) ?? false
    }

    /// The library's page for a work it holds, else FANZA's, read live.
    func route(in library: Set<String>) -> Route {
        isOwned(in: library) ? .work(number!) : .fanzaOnlineWork(.cid(cid))
    }

    /// 番号 · VR · the first two actresses.
    var creditLine: String {
        ([number, contentType == "vr" ? "VR" : nil].compactMap(\.self) + actresses.prefix(2)).joined(separator: " · ")
    }
}

/// Rank, poster, two-line title, credits, price, then rating and the
/// sale's end.
struct FanzaRow: View {
    let item: FanzaListItem
    let owned: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let rank = item.rank {
                Text("\(rank)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 28)
            }
            FanzaPoster(url: URL(string: item.frontCoverUrl)!).frame(width: 64)
            // Every row the same height: two title lines reserved, the last
            // line always there.
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                Text(item.creditLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                FanzaPriceLine(price: item.price)
                HStack(spacing: 6) {
                    if item.rating.total > 0 {
                        RatingStars(rating: item.rating.average, size: 10)
                        Text("（\(Formatting.count(item.rating.total))）")
                    }
                    if let end = item.price?.saleEndsAt {
                        Text("特价至 \(end.formatted(.dateTime.month().day()))")
                    }
                    if owned { OwnedLabel() }
                    Text(" ")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

/// A poster with two lines and the price, for the discover tab's rows.
struct FanzaTile: View {
    let item: FanzaListItem
    let owned: Set<String>

    var body: some View {
        NavigationLink(value: item.route(in: owned)) {
            VStack(alignment: .leading, spacing: 2) {
                FanzaPoster(url: URL(string: item.frontCoverUrl)!)
                    .overlay(alignment: .topLeading) {
                        if item.isOwned(in: owned) {
                            Label("已有", systemImage: "checkmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: .rect(cornerRadius: 5))
                                .padding(6)
                        }
                    }
                    .padding(.bottom, 4)
                Text(item.title).font(.subheadline).lineLimit(1)
                Text(item.creditLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                FanzaPriceLine(price: item.price)
            }
            .frame(width: 120)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The price, and on sale the regular one struck through with the rate; a
/// blank line when FANZA gave none, to keep rows even.
struct FanzaPriceLine: View {
    let price: FanzaListItem.Price?

    var body: some View {
        HStack(spacing: 5) {
            if let price {
                Text("\(Formatting.count(price.effective)) 円").foregroundStyle(.tint).fontWeight(.semibold)
                if price.effective < price.regular {
                    Text("\(Formatting.count(price.regular)) 円").strikethrough().foregroundStyle(.secondary)
                    Text("\(100 - price.effective * 100 / price.regular)%OFF")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .background(.red, in: .rect(cornerRadius: 3))
                }
            } else {
                Text(" ")
            }
        }
        .font(.caption)
        .lineLimit(1)
    }
}

/// A FANZA front cover loaded over the network, upright as FANZA's own
/// lists show it.
struct FanzaPoster: View {
    let url: URL
    var cornerRadius: CGFloat = 6

    var body: some View {
        FanzaPosterBlank(cornerRadius: cornerRadius)
            .overlay {
                RemoteImage(url: url) { $0.resizable().scaledToFill() } placeholder: { EmptyView() }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
    }
}

/// Where a poster goes before there's a work to show.
struct FanzaPosterBlank: View {
    var cornerRadius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(.secondarySystemBackground))
            .aspectRatio(CoverShape.poster.aspectRatio, contentMode: .fit)
    }
}

/// Stands where a row will be while its list loads, the same size.
struct FanzaRowPlaceholder: View {
    let rank: Int?

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)").font(.headline.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 28)
            }
            FanzaPosterBlank().frame(width: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text("作品标题作品标题作品标题作品标题作品标题作品标题").font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                Text("ABCD-123 · 女优").font(.caption)
                Text("0,000 円").font(.caption)
                Text("★★★★★").font(.caption)
            }
            .redacted(reason: .placeholder)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

struct FanzaTilePlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            FanzaPosterBlank().padding(.bottom, 4)
            Group {
                Text("作品标题作品").font(.subheadline)
                Text("ABCD-123 · 女优").font(.caption)
                Text("0,000 円").font(.caption)
            }
            .lineLimit(1)
            .redacted(reason: .placeholder)
        }
        .frame(width: 120)
    }
}
