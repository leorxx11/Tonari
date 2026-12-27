import AppKit
import SwiftUI
import TonariCore

/// A work as DLsite's or FANZA's lists show it.
struct SiteWork: Identifiable {
    struct Price {
        let current: Int
        /// Before the discount, nil without one.
        var regular: Int?
        var discount: Int?
    }

    let site: Catalog
    let id: String
    /// The RJ number or 番号; nil for a FANZA work without one, which can
    /// never match a folder in the library.
    let productId: String?
    let title: String
    let credit: String
    let circle: String?
    let cover: URL
    let price: Price?
    /// Its place in a ranking, nil in other lists.
    let rank: Int?
    /// Its page read live from the site.
    let page: Route
    let link: URL

    var shape: CoverShape { site.coverShape }

    init(_ item: CatalogItem, rank: Int?) {
        site = .dlsite
        id = item.id
        productId = item.productId
        title = item.title
        credit = item.creditLine
        circle = item.circle
        cover = item.coverUrl
        price = item.price.map { Price(current: $0, regular: item.discountRate == nil ? nil : item.officialPrice, discount: item.discountRate) }
        self.rank = rank
        page = .onlineWork(item.productId)
        link = DLsite.workURL(item.productId)
    }

    init(_ item: FanzaListItem) {
        site = .fanza
        id = item.id
        productId = item.number
        title = item.title
        credit = item.creditLine
        circle = nil
        cover = URL(string: item.frontCoverUrl)!
        price = item.price.map {
            $0.effective < $0.regular
                ? Price(current: $0.effective, regular: $0.regular, discount: 100 - $0.effective * 100 / $0.regular)
                : Price(current: $0.effective)
        }
        rank = item.rank
        page = .fanzaOnlineWork(.cid(item.cid))
        link = Fanza.workURL(item.cid)
    }
}

extension Catalog {
    /// The shape its own lists show covers in.
    var coverShape: CoverShape { self == .fanza ? .poster : .landscape }
}

/// A list on either site.
enum SiteList: Hashable {
    case dlsite(CatalogQuery, DLsiteFloor)
    case fanza(FanzaList)

    var site: Catalog {
        switch self {
        case .dlsite: .dlsite
        case .fanza: .fanza
        }
    }

    var route: Route {
        switch self {
        case .dlsite(let query, _): .catalog(query)
        case .fanza(let list): .fanzaList(list)
        }
    }
}

struct SiteListState {
    let works: [SiteWork]
    let total: Int?
    let loading: Bool
    let error: String?
    /// Nothing to show because the last request failed.
    let failed: Bool
    /// The site answered with no works.
    let foundNothing: Bool

    /// Its first works are still on the way.
    var waiting: Bool { works.isEmpty && !failed && !foundNothing }
}

extension AppModel {
    func state(of list: SiteList) -> SiteListState {
        switch list {
        case .dlsite(let query, let floor):
            let list = discover.list(query, floor: floor)
            return SiteListState(
                works: list.items.enumerated().map { SiteWork($1, rank: query.isPaged ? nil : $0 + 1) },
                total: list.total, loading: list.loading, error: list.error, failed: list.failed, foundNothing: list.foundNothing
            )
        case .fanza(let query):
            let list = fanzaDiscover.list(query)
            return SiteListState(
                works: list.items.map { SiteWork($0) },
                total: list.total, loading: list.loading, error: list.error, failed: list.failed, foundNothing: list.foundNothing
            )
        }
    }

    /// All at once, each in a task of its own: leaving the page halfway would
    /// cancel the request and keep the list as failed.
    func load(_ lists: [SiteList]) async {
        let loads = lists.map { list in
            Task {
                switch list {
                case .dlsite(let query, let floor): await discover.load(query, floor: floor)
                case .fanza(let list): await fanzaDiscover.load(list)
                }
            }
        }
        for load in loads { await load.value }
    }

    func refresh(_ lists: [SiteList]) async {
        let refreshes = lists.map { list in
            Task {
                switch list {
                case .dlsite(let query, let floor): await discover.refresh(query, floor: floor)
                case .fanza(let list): await fanzaDiscover.refresh(list)
                }
            }
        }
        for refresh in refreshes { await refresh.value }
    }

    func loadMore(_ list: SiteList) async {
        switch list {
        case .dlsite(let query, let floor): await discover.loadMore(query, floor: floor)
        case .fanza(let list): await fanzaDiscover.loadMore(list)
        }
    }

    func setWanted(_ wanted: Bool, _ work: WantedWork, database: AppDatabase) {
        if wanted {
            try! database.addWanted(work)
            notices.show("已加入心愿单")
        } else {
            try! database.removeWanted(work.productId)
            notices.show("已移出心愿单")
        }
    }

    func copyNumber(_ productId: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(productId, forType: .string)
        notices.show("已复制 \(productId)")
    }
}

/// What the library and the 心愿单 hold, to mark works in the sites' lists.
nonisolated struct SiteMarks: Sendable {
    var owned: Set<String> = []
    var wanted: Set<String> = []

    static func fetch(_ db: Database) throws -> SiteMarks {
        SiteMarks(owned: try LibraryIds.fetch(db), wanted: try Set(WantedWork.fetchAll(db).map(\.productId)))
    }

    func owns(_ work: SiteWork) -> Bool { work.productId.map(owned.contains) ?? false }
    func wants(_ work: SiteWork) -> Bool { work.productId.map(wanted.contains) ?? false }
}

extension EnvironmentValues {
    @Entry var siteMarks = SiteMarks()
}

/// Keeps `siteMarks` up to date for every page under it.
struct SiteMarksReader: ViewModifier {
    @Environment(\.appDatabase) private var database
    @State private var marks = SiteMarks()

    func body(content: Content) -> some View {
        content
            .environment(\.siteMarks, marks)
            .task { await database.observe(SiteMarks.fetch) { marks = $0 } }
    }
}
