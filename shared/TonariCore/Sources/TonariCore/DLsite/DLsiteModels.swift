import Foundation

/// A work's catalog data as the server read it from DLsite's work page; a
/// translation edition comes with what its own page leaves out filled in
/// from the original.
public struct DLsiteWork: Codable, Sendable, Equatable {
    public var productId: String
    public var title: String
    public var titleRomaji: String?
    /// For a translation edition, the original release's RJ number.
    public var originalProductId: String?
    public var circleId: String?
    public var circleName: String?
    /// A calendar date, `2026-02-09`.
    public var releaseDate: String?
    public var voiceActors: [String]
    public var illustrators: [String]
    public var scenarioWriters: [String]
    public var musicians: [String]
    public var ageRating: String?
    public var workType: String?
    public var workTypeName: String?
    public var fileFormats: [String]
    public var supportedLanguages: [String]
    public var genres: [Work.Genre]
    public var fileSize: String?
    public var seriesId: String?
    public var seriesName: String?
    public var descriptionHtml: String?
    public var mainImageUrl: String
    public var sampleImageUrls: [String]
    public var descriptionImageUrls: [String]

    /// Local midnight of `releaseDate`, as the library stores it.
    var releaseDay: Date? {
        releaseDate.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
    }
}

/// A work's fast-changing numbers.
public struct DLsiteStats: Codable, Sendable, Equatable {
    public var productId: String
    public var dlCount: Int?
    public var wishlistCount: Int?
    public var rateAverage: Double?
    public var rateCount: Int?
    public var reviewCount: Int?
    public var price: Int?
    public var officialPrice: Int?
    public var discountRate: Int?
    public var rankDay: Int?
    public var rankWeek: Int?
    public var rankMonth: Int?
}

struct DLsiteStatsBatch: Decodable {
    let items: [DLsiteStats]
}
