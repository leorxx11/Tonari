import SwiftUI
import TonariCore

/// A site's search page: past keywords while the field is empty, a
/// keyword's results once it is submitted or picked.
struct SiteSearchView<Results: View>: View {
    let site: Catalog
    let hint: String
    @ViewBuilder let results: (String) -> Results

    @State private var text = ""
    @State private var keyword: String?
    @State private var searching = true
    @State private var recents: RecentSearches

    init(site: Catalog, hint: String, @ViewBuilder results: @escaping (String) -> Results) {
        self.site = site
        self.hint = hint
        self.results = results
        _recents = State(initialValue: RecentSearches(key: "search.recent.\(site.rawValue)"))
    }

    var body: some View {
        Group {
            if let keyword {
                results(keyword)
            } else if recents.items.isEmpty {
                ContentUnavailableView("搜索 \(site.label)", systemImage: "magnifyingglass", description: Text(hint))
            } else {
                List {
                    RecentSearchesSection(recents: recents) { item in
                        if case .query(let past) = item {
                            RecentQueryRow(text: past) {
                                text = past
                                search(past)
                                // Only the keyboard goes; the field stays open, as after a submit.
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .searchable(text: $text, isPresented: $searching, prompt: "搜索 \(site.label)")
        .onSubmit(of: .search) {
            let typed = text.trimmingCharacters(in: .whitespaces)
            if !typed.isEmpty { search(typed) }
        }
        .onChange(of: text) {
            if text.isEmpty { keyword = nil }
        }
        .navigationTitle("搜索 \(site.label)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func search(_ keyword: String) {
        self.keyword = keyword
        recents.record(.query(keyword))
    }
}

/// Tops a search's results with how many there are and their order. In the
/// list rather than the toolbar, which an open search field hides.
struct SearchResultsBar<Sort: Hashable & CaseIterable>: View where Sort.AllCases: RandomAccessCollection {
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
