import SwiftUI
import TonariCore

/// A DLsite list in full, with DLsite's sort menu when it can be reordered.
struct CatalogListView: View {
    /// Shared with the discover page's picker.
    static let termKey = "discover.rankingTerm"

    @State private var query: CatalogQuery
    @AppStorage(Self.termKey) private var rankingTerm = CatalogQuery.Term.day
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax

    init(query: CatalogQuery) {
        _query = State(initialValue: query)
    }

    var body: some View {
        SiteListPage(list: .dlsite(query, floor)) {
            if let sort = query.sort {
                ToolbarItem { SiteSortMenu(sort: Binding(get: { sort }, set: { query = query.sorted($0) }), label: \.label) }
            }
            if case .ranking(let term) = query {
                ToolbarItem {
                    TermPicker(term: Binding(get: { term }, set: { new in
                        query = .ranking(new)
                        rankingTerm = new
                    }), label: \.label)
                }
            }
        }
        .navigationTitle(title)
    }

    private var title: String {
        if case .ranking = query { "排行榜" } else { query.title }
    }
}

/// A FANZA ranking, new releases or sales in full.
struct FanzaListView: View {
    /// Shared with the discover page's picker.
    static let termKey = "discover.fanza.rankingTerm"

    @State private var list: FanzaList
    @AppStorage(Self.termKey) private var rankingTerm = FanzaRankingTerm.daily

    init(list: FanzaList) {
        _list = State(initialValue: list)
    }

    var body: some View {
        SiteListPage(list: .fanza(list)) {
            if case .ranking(let term) = list {
                ToolbarItem {
                    TermPicker(term: Binding(get: { term }, set: { new in
                        list = .ranking(new)
                        rankingTerm = new
                    }), label: \.label)
                }
            }
        }
        .navigationTitle(list.title)
    }
}

/// `controls` pick the order or the ranking, and may be empty.
private struct SiteListPage<Controls: ToolbarContent>: View {
    let list: SiteList
    @ToolbarContentBuilder let controls: () -> Controls

    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            SiteGrid(list: list)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationSubtitle(model.state(of: list).total.map { "\(Formatting.count($0)) 部作品" } ?? "")
        .toolbar {
            controls()
            ToolbarSpacer(.fixed)
            ToolbarItem { RefreshButton { await model.refresh([list]) } }
        }
    }
}

/// The orders a site offers for its own list.
struct SiteSortMenu<Sort: Hashable & CaseIterable>: View where Sort.AllCases: RandomAccessCollection {
    @Binding var sort: Sort
    let label: KeyPath<Sort, String>

    var body: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
            Picker("排序", selection: $sort) {
                ForEach(Sort.allCases, id: \.self) { Text($0[keyPath: label]) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .menuIndicator(.hidden)
    }
}
