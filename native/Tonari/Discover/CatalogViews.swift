import SwiftUI
import TonariCore

/// A DLsite list as its own page, with DLsite's sort menu when the list
/// can be reordered.
struct CatalogListView: View {
    @State private var query: CatalogQuery
    /// Shared with the discover tab's ranking picker.
    @AppStorage("discover.rankingTerm") private var rankingTerm = CatalogQuery.Term.day

    init(query: CatalogQuery) {
        _query = State(initialValue: query)
    }

    var body: some View {
        CatalogList(query: query) { EmptyView() }
            .navigationTitle(query.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let sort = query.sort { CatalogSortMenu(sort: sort) { query = query.sorted($0) } }
                if case .ranking(let term) = query {
                    Menu {
                        Picker("榜单", selection: Binding(get: { term }, set: { new in
                            query = .ranking(new)
                            rankingTerm = new
                        })) {
                            ForEach(CatalogQuery.Term.allCases, id: \.self) { Text($0.label) }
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

struct CatalogSortMenu: View {
    let sort: CatalogSort
    let pick: (CatalogSort) -> Void

    var body: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
            Picker("排序", selection: Binding(get: { sort }, set: pick)) {
                ForEach(CatalogSort.allCases, id: \.self) { Text($0.label) }
            }
        }
    }
}

/// One DLsite list under an optional header: rankings with their numbers,
/// the rest loading more as the end scrolls in.
struct CatalogList<Header: View>: View {
    let query: CatalogQuery
    @ViewBuilder let header: () -> Header

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""
    @State private var owned: Set<String> = []

    private struct LoadKey: Equatable {
        let query: CatalogQuery
        let floor: DLsiteFloor
        let server: String
    }

    var body: some View {
        let list = model.discover.list(query, floor: floor)
        List {
            header()
            if serverAddress.isEmpty {
                ServerPrompt(site: .dlsite).listRowSeparator(.hidden)
            } else {
                ForEach(Array(list.items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink(value: Route.onlineWork(item.productId)) {
                        CatalogRow(item: item, rank: query.isPaged ? nil : index + 1, owned: owned.contains(item.productId))
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .onAppear {
                        if index == list.items.count - 1 { Task { await model.discover.loadMore(query, floor: floor) } }
                    }
                }
                if !list.items.isEmpty {
                    if list.loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
                } else if list.loading || (list.pages == 0 && list.error == nil) {
                    ForEach(0..<8, id: \.self) { index in
                        CatalogRowPlaceholder(rank: query.isPaged ? nil : index + 1)
                    }
                } else {
                    EmptyListRow(error: list.error) { await model.discover.refresh(query, floor: floor) }
                }
            }
        }
        .listStyle(.plain)
        .refreshable {
            guard !serverAddress.isEmpty else { return }
            await model.discover.refresh(query, floor: floor)
        }
        .task(id: LoadKey(query: query, floor: floor, server: serverAddress)) {
            guard !serverAddress.isEmpty else { return }
            await model.discover.load(query, floor: floor)
        }
        .task { await database.observe(LibraryIds.fetch) { owned = $0 } }
    }
}

/// The start of a DLsite list as tiles, blank ones while it loads.
struct CatalogShelf: View {
    let title: String
    let list: DiscoverStore.List
    let owned: Set<String>
    let open: () -> Void
    let retry: () async -> Void

    var body: some View {
        TileShelf(title: title, open: open) {
            if list.items.isEmpty {
                ForEach(0..<3, id: \.self) { _ in CatalogTilePlaceholder() }
            } else {
                ForEach(list.items) { CatalogTile(item: $0, owned: owned.contains($0.productId)) }
            }
        }
        .scrollDisabled(list.items.isEmpty)
        .overlay {
            if list.failed { RetryButton(action: retry) }
        }
    }
}

/// Over the placeholders of a list that failed to load.
struct RetryButton: View {
    let action: () async -> Void

    var body: some View {
        Button("加载失败，点此重试", systemImage: "arrow.clockwise") { Task { await action() } }
            .font(.subheadline)
            .buttonStyle(.bordered)
    }
}

/// Stands in for a site's works until a server is set.
struct ServerPrompt: View {
    let site: Catalog
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("先设置服务器", systemImage: "server.rack")
        } description: {
            Text("\(site.label) 上的作品经 Tonari 服务器读取")
        } actions: {
            Button("设置服务器") { model.openServerSettings() }.buttonStyle(.borderedProminent)
        }
    }
}

/// In a site's list that failed to load or holds no works.
struct EmptyListRow: View {
    let error: String?
    let retry: () async -> Void

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("重试") { Task { await retry() } }
                }
            } else {
                ContentUnavailableView("没有作品", systemImage: "tray")
            }
        }
        .listRowSeparator(.hidden)
    }
}

/// Product ids in the library, to mark what's already owned.
enum LibraryIds {
    nonisolated static func fetch(_ db: Database) throws -> Set<String> {
        try Set(String.fetchAll(db, sql: "SELECT product_id FROM works WHERE is_removed = 0"))
    }
}

/// Rank, cover, two-line title, credits, price and sales.
struct CatalogRow: View {
    let item: CatalogItem
    let rank: Int?
    let owned: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 28)
            }
            RemoteCover(url: item.coverUrl).frame(width: 96)
            // Every row the same height: two title lines reserved, the
            // sales line always there.
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                Text(item.creditLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                PriceLine(item: item)
                HStack(spacing: 6) {
                    Text(item.sales.map { "售出 \(Formatting.count($0))" } ?? " ")
                    if owned { OwnedLabel() }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

/// A cover with two lines and the price, for the discover tab's rows.
struct CatalogTile: View {
    let item: CatalogItem
    let owned: Bool

    var body: some View {
        NavigationLink(value: Route.onlineWork(item.productId)) {
            VStack(alignment: .leading, spacing: 2) {
                RemoteCover(url: item.coverUrl)
                    .overlay(alignment: .topLeading) {
                        if owned {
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
                PriceLine(item: item, showsOfficial: false)
            }
            .frame(width: 150)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Price, and when discounted the list price struck through with the
/// rate; a blank line when DLsite gave none, to keep rows even.
struct PriceLine: View {
    let item: CatalogItem
    /// Off in tiles, too narrow for both prices.
    var showsOfficial = true

    var body: some View {
        HStack(spacing: 5) {
            if let price = item.price {
                Text("\(Formatting.count(price)) 円").foregroundStyle(.tint).fontWeight(.semibold)
                if let discount = item.discountRate, let official = item.officialPrice {
                    if showsOfficial { Text("\(Formatting.count(official)) 円").strikethrough().foregroundStyle(.secondary) }
                    Text("\(discount)%OFF")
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

struct OwnedLabel: View {
    var body: some View {
        Label("已在资料库", systemImage: "checkmark").foregroundStyle(.green)
    }
}

/// A DLsite cover loaded over the network (not kept on disk), in the 4:3
/// frame covers use.
struct RemoteCover: View {
    let url: URL
    var cornerRadius: CGFloat = 8

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                RemoteImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    EmptyView()
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
    }
}

extension CatalogItem {
    /// Circle · voice actors, whichever the list gave.
    var creditLine: String {
        ([circle].compactMap(\.self) + voiceActors.prefix(2)).joined(separator: " · ")
    }
}

/// Stands where a row will be while its list loads, the same size, so
/// nothing moves when the works arrive.
struct CatalogRowPlaceholder: View {
    let rank: Int?

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)").font(.headline.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 28)
            }
            PlaceholderCover().frame(width: 96)
            VStack(alignment: .leading, spacing: 3) {
                Text("作品标题作品标题作品标题作品标题作品标题作品标题").font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                Text("社团 · 声优").font(.caption)
                Text("0,000 円").font(.caption)
                Text("售出 0,000").font(.caption)
            }
            .redacted(reason: .placeholder)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

struct CatalogTilePlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            PlaceholderCover().padding(.bottom, 4)
            Group {
                Text("作品标题作品标题").font(.subheadline)
                Text("社团 · 声优").font(.caption)
                Text("0,000 円").font(.caption)
            }
            .lineLimit(1)
            .redacted(reason: .placeholder)
        }
        .frame(width: 150)
    }
}

private struct PlaceholderCover: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color(.secondarySystemBackground))
            .aspectRatio(4 / 3, contentMode: .fit)
    }
}
