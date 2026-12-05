import Foundation

/// The Tonari server's FANZA responses (`server/testdata/v1/fanza/`).
public struct FanzaNamed: Codable, Sendable, Hashable {
    public let id: String
    public let name: String
}

public struct FanzaActress: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let ruby: String
    public let imageUrl: String
}

/// A work FANZA's search found for a 番号.
public struct FanzaCandidate: Codable, Sendable, Hashable, Identifiable {
    public let cid: String
    public let number: String
    public let title: String
    /// The front cover (`ps`).
    public let coverUrl: String
    public let deliveryStartAt: Date
    public let actresses: [String]

    public var id: String { cid }
}

/// What FANZA's search found for a 番号: `candidates` carry it as their
/// 品番, exact ones before variants such as START-023-V, and `others` are
/// the rest.
public struct FanzaMatch: Decodable, Sendable {
    public let candidates: [FanzaCandidate]
    public let others: [FanzaCandidate]
}

public struct FanzaWork: Decodable, Sendable {
    public struct SampleImage: Decodable, Sendable {
        public let url: String
        public let thumbnailUrl: String
    }

    public struct Rating: Decodable, Sendable, Equatable {
        public let average: Double
        public let total: Int
        public let withCommentTotal: Int
        /// One-star count first.
        public let distribution: [Int]
    }

    public let cid: String
    public let number: String
    public let title: String
    public let description: String
    /// `preOrder` (not yet delivered), `new`, or nil.
    public let releaseStatus: String?
    public let exclusive: Bool
    /// `2d` / `vr`
    public let contentType: String
    public let deliveryStartAt: Date
    public let releasedAt: Date?
    public let durationSeconds: Int
    public let actresses: [FanzaActress]
    public let directors: [FanzaNamed]
    public let series: FanzaNamed?
    public let maker: FanzaNamed?
    public let label: FanzaNamed?
    public let genres: [FanzaNamed]
    public let relatedTags: [[FanzaNamed]]
    /// The full jacket (`pl`): back, spine and front.
    public let coverUrl: String
    /// The front of the jacket (`ps`), a portrait poster.
    public let frontCoverUrl: String
    public let sampleImages: [SampleImage]
    public let hasSampleMovie: Bool
    public let rankWeek: Int?
    public let rankMonth: Int?
    public let wishlistCount: Int
    public let rating: Rating
}

public struct FanzaWorkStats: Decodable, Sendable, Equatable {
    public let cid: String
    public let rankWeek: Int?
    public let rankMonth: Int?
    public let wishlistCount: Int
    public let rating: FanzaWork.Rating
}

struct FanzaStatsBatch: Decodable {
    let items: [FanzaWorkStats]
}

public struct FanzaReview: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let rating: Int
    public let nickname: String
    public let comment: String
    public let helpfulCount: Int
    public let purchased: Bool
    public let publishedAt: Date
}

public struct FanzaReviewPage: Decodable, Sendable {
    public let reviews: [FanzaReview]
    public let hasMore: Bool
}

struct FanzaSample: Decodable {
    let url: URL
}

public enum FanzaReviewSort: String, CaseIterable, Sendable {
    case helpful, newest, rating

    public var label: String {
        switch self {
        case .helpful: "最有帮助"
        case .newest: "最新"
        case .rating: "评分最高"
        }
    }
}

/// What a FANZA work has beyond the columns it shares with DLsite, kept as
/// JSON in `works.fanza_detail`.
public struct FanzaDetail: Codable, Sendable, Hashable {
    /// FANZA's own 品番, which may be a variant of the 番号 (START-023-V).
    public var number: String
    public var releaseStatus: String?
    public var exclusive: Bool
    public var contentType: String
    public var deliveryStartAt: Date
    public var durationSeconds: Int
    public var label: FanzaNamed?
    public var directors: [FanzaNamed]
    public var relatedTags: [[FanzaNamed]]
    public var actresses: [FanzaActress]
    /// One-star count first.
    public var ratingDistribution: [Int]
    public var hasSampleMovie: Bool
}

public enum Fanza {
    public static func workURL(_ cid: String) -> URL {
        URL(string: "https://video.dmm.co.jp/av/content/?id=\(cid)")!
    }

    /// FANZA dates are Japanese calendar days.
    public static let timeZone = TimeZone(identifier: "Asia/Tokyo")!

    /// The Japanese calendar day of `date` at local midnight, how DLsite
    /// release dates are stored.
    static func localDay(_ date: Date) -> Date {
        var japan = Calendar(identifier: .gregorian)
        japan.timeZone = timeZone
        let day = japan.dateComponents([.year, .month, .day], from: date)
        return Calendar.current.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
    }
}
