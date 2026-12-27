import SwiftUI
import TonariCore

/// What's new on a site: the top ten of a ranking in two columns, then rows
/// of new releases and what's on sale.
struct DiscoverView: View {
    let site: Catalog

    @Environment(AppModel.self) private var model
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax
    @AppStorage(CatalogListView.termKey) private var term = CatalogQuery.Term.day
    @AppStorage(FanzaListView.termKey) private var fanzaTerm = FanzaRankingTerm.daily
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""

    var body: some View {
        ScrollView {
            if !serverAddress.isEmpty {
                VStack(alignment: .leading, spacing: 26) {
                    RankingSection(list: ranking) { termPicker }
                    ForEach(rows, id: \.title) { row in
                        SiteShelf(title: row.title, list: row.list) { model.push(row.list.route) }
                    }
                }
                .padding(.vertical, 20)
                .task(id: lists) { await model.load(lists) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if serverAddress.isEmpty { ServerPrompt(site: site) } }
        .navigationTitle(site.label)
        .toolbar {
            if site == .dlsite {
                ToolbarItem {
                    Menu("筛选", systemImage: "line.3.horizontal.decrease") {
                        Picker("分区", selection: $floor) {
                            ForEach(DLsiteFloor.allCases, id: \.self) { Text($0.label) }
                        }
                        .pickerStyle(.inline)
                    }
                    .menuIndicator(.hidden)
                }
                ToolbarSpacer(.fixed)
            }
            ToolbarItem { RefreshButton { await model.refresh(lists) } }
        }
    }

    private var ranking: SiteList {
        site == .fanza ? .fanza(.ranking(fanzaTerm)) : .dlsite(.ranking(term), floor)
    }

    private var rows: [(title: String, list: SiteList)] {
        switch site {
        case .dlsite:
            [
                ("音声・ASMR 人气作品", .dlsite(.all(.popular), floor)),
                ("新作", .dlsite(.newReleases, floor)),
                ("特价中", .dlsite(.onSale, floor)),
            ]
        case .fanza:
            [("新作", .fanza(.newReleases)), ("特价中", .fanza(.sale))]
        }
    }

    private var lists: [SiteList] { [ranking] + rows.map(\.list) }

    @ViewBuilder private var termPicker: some View {
        Group {
            switch site {
            case .dlsite: TermPicker(term: $term, label: \.label)
            case .fanza: TermPicker(term: $fanzaTerm, label: \.label)
            }
        }
        .controlSize(.small)
    }
}

/// The day's, week's or month's ranking.
struct TermPicker<Term: Hashable & CaseIterable>: View where Term.AllCases: RandomAccessCollection {
    @Binding var term: Term
    let label: KeyPath<Term, String>

    var body: some View {
        Picker("榜单", selection: $term) {
            ForEach(Term.allCases, id: \.self) { Text($0[keyPath: label]) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// The top ten, one to five on the left and the rest on the right; a single
/// column when the page is narrow.
private struct RankingSection<Terms: View>: View {
    let list: SiteList
    @ViewBuilder let terms: () -> Terms

    @Environment(AppModel.self) private var model
    @State private var isWide = true

    private static var shown: Int { 10 }

    var body: some View {
        let state = model.state(of: list)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ShelfHeading(title: "排行榜") { model.push(list.route) }
                terms()
            }
            HStack(alignment: .top, spacing: 28) {
                if isWide {
                    column(0..<Self.shown / 2, state)
                    column(Self.shown / 2..<Self.shown, state)
                } else {
                    column(0..<Self.shown, state)
                }
            }
            .overlay { if state.failed { SiteRetryButton(list: list) } }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 560 } action: { isWide = $0 }
        .padding(.horizontal, 24)
    }

    private func column(_ places: Range<Int>, _ state: SiteListState) -> some View {
        VStack(spacing: 0) {
            ForEach(places, id: \.self) { index in
                Group {
                    if index < state.works.count {
                        SiteRankRow(work: state.works[index])
                    } else if state.works.isEmpty {
                        placeholder(index + 1)
                    }
                }
                .overlay(alignment: .bottom) { if index < places.upperBound - 1 { Divider() } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func placeholder(_ rank: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.title3.bold().monospacedDigit()).foregroundStyle(.tertiary).frame(width: 24)
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.imageBackground)
                .aspectRatio(list.site.coverShape.aspectRatio, contentMode: .fit)
                .frame(width: SiteRankRow.coverWidth(list.site))
            VStack(alignment: .leading, spacing: 2) {
                Text("作品标题作品标题作品标题")
                Text("社团 · 声优")
                Text("0,000 円")
            }
            .redacted(reason: .placeholder)
            Spacer(minLength: 0)
        }
        .frame(height: SiteRankRow.height)
    }
}
