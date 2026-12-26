import Foundation

/// Which DLsite storefront to browse: the adult floor or the all-ages one.
public enum DLsiteFloor: String, Codable, CaseIterable, Sendable {
    case maniax, home

    public var label: String {
        switch self {
        case .maniax: "成人向"
        case .home: "全年龄"
        }
    }
}

/// A work as a DLsite list shows it, before its page is opened.
public struct CatalogItem: Codable, Sendable, Hashable, Identifiable {
    public let productId: String
    public let title: String
    public let circle: String?
    public let voiceActors: [String]
    public let coverUrl: URL
    public let price: Int?
    public let officialPrice: Int?
    public let discountRate: Int?
    public let sales: Int?

    public var id: String { productId }
}

/// The orders DLsite's own list offers.
public enum CatalogSort: String, CaseIterable, Sendable, Hashable {
    case popular, newest, oldest, sales, cheapest, priciest, rating, reviews

    public var label: String {
        switch self {
        case .popular: "人气顺序"
        case .newest: "发售日期最新"
        case .oldest: "发售日期最旧"
        case .sales: "销量最高"
        case .cheapest: "价格最低"
        case .priciest: "价格最高"
        case .rating: "评分最高"
        case .reviews: "赏析最多"
        }
    }
}

/// The lists the discover tab reads. Voice works only.
public enum CatalogQuery: Sendable, Hashable {
    public enum Term: String, Codable, CaseIterable, Sendable {
        case day, week, month

        public var label: String {
            switch self {
            case .day: "日榜"
            case .week: "周榜"
            case .month: "月榜"
            }
        }
    }

    /// The top 100, on one page.
    case ranking(Term)
    case newReleases
    case onSale
    case creator(String)
    case circle(String)
    case genre(id: String, name: String)
    case series(id: String, name: String)
    /// Every voice work, in the order picked.
    case all(CatalogSort)
    case search(String, CatalogSort)

    public var title: String {
        switch self {
        case .ranking(let term): "排行榜 · \(term.label)"
        case .newReleases: "新作"
        case .onSale: "特价中"
        case .creator(let name), .circle(let name), .genre(_, let name), .series(_, let name): name
        case .all: "音声・ASMR 作品一览"
        case .search(let keyword, _): "“\(keyword)”"
        }
    }

    /// The order a sortable list is in; nil for lists with their own.
    public var sort: CatalogSort? {
        switch self {
        case .all(let sort), .search(_, let sort): sort
        default: nil
        }
    }

    /// The same list in another order.
    public func sorted(_ sort: CatalogSort) -> CatalogQuery {
        switch self {
        case .all: .all(sort)
        case .search(let keyword, _): .search(keyword, sort)
        default: self
        }
    }

    public var isPaged: Bool {
        if case .ranking = self { false } else { true }
    }
}

public struct CatalogPage: Decodable, Sendable {
    public let items: [CatalogItem]
    /// Works the whole list holds.
    public let total: Int
}

extension CatalogQuery {
    /// Its endpoint on the server, with the parameters that pick it.
    var request: (path: String, query: [String: String]) {
        switch self {
        case .ranking(let term): ("v1/dlsite/ranking", ["term": term.rawValue])
        case .newReleases: ("v1/dlsite/new", [:])
        case .onSale: ("v1/dlsite/sale", [:])
        case .creator(let name): ("v1/dlsite/search", ["creator": name, "sort": CatalogSort.newest.rawValue])
        case .circle(let name): ("v1/dlsite/search", ["circle": name])
        case .genre(let id, _): ("v1/dlsite/search", ["genre": id])
        case .series(let id, _): ("v1/dlsite/search", ["series": id, "sort": CatalogSort.newest.rawValue])
        case .all(let sort): ("v1/dlsite/search", ["sort": sort.rawValue])
        case .search(let keyword, let sort): ("v1/dlsite/search", ["q": keyword, "sort": sort.rawValue])
        }
    }
}
