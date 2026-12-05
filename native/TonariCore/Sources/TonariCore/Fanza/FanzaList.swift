import Foundation

/// The FANZA lists the server serves, each read a page of twenty at a time.
public enum FanzaList: Hashable, Sendable {
    case ranking(FanzaRankingTerm)
    case newReleases
    case sale
    case search(String, FanzaSearchSort)
    case actress(id: String)

    var path: String {
        switch self {
        case .ranking: "v1/fanza/ranking"
        case .newReleases: "v1/fanza/new"
        case .sale: "v1/fanza/sale"
        case .search: "v1/fanza/search"
        case .actress(let id): "v1/fanza/actresses/\(id)/works"
        }
    }

    var query: [String: String] {
        switch self {
        case .ranking(let term): ["term": term.rawValue]
        case .search(let word, let sort): ["q": word, "sort": sort.rawValue]
        case .newReleases, .sale, .actress: [:]
        }
    }
}

public enum FanzaRankingTerm: String, CaseIterable, Sendable, Hashable {
    case daily, weekly, monthly

    public var label: String {
        switch self {
        case .daily: "日榜"
        case .weekly: "周榜"
        case .monthly: "月榜"
        }
    }
}

public enum FanzaSearchSort: String, CaseIterable, Sendable, Hashable {
    case popular, newest, rating, cheapest

    public var label: String {
        switch self {
        case .popular: "人气顺序"
        case .newest: "配信日期最新"
        case .rating: "评分最高"
        case .cheapest: "价格最低"
        }
    }
}

/// A work as a FANZA list shows it, before its page is opened.
public struct FanzaListItem: Decodable, Sendable, Hashable, Identifiable {
    public struct Rating: Decodable, Sendable, Hashable {
        public let average: Double
        public let total: Int
    }

    /// The lowest across qualities, tax included; `effective` drops below
    /// `regular` while a sale runs, until `saleEndsAt`.
    public struct Price: Decodable, Sendable, Hashable {
        public let regular: Int
        public let effective: Int
        public let saleEndsAt: Date?
    }

    public let cid: String
    /// The 番号, nil when the maker's code isn't one (compilations, mostly);
    /// such a work can be looked at but never matches a library folder.
    public let number: String?
    public let title: String
    public let frontCoverUrl: String
    public let actresses: [String]
    public let contentType: String
    public let releaseStatus: String?
    public let exclusive: Bool
    public let deliveryStartAt: Date
    public let rating: Rating
    public let price: Price?
    /// Its place in a ranking, nil in other lists.
    public let rank: Int?

    public var id: String { cid }
}

public struct FanzaListPage: Decodable, Sendable {
    public let items: [FanzaListItem]
    public let hasMore: Bool
    /// Every work of a search or an actress; nil for rankings and the
    /// front-page lists.
    public let total: Int?
}
