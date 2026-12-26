import Foundation

extension Fanza {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        public init(_ message: String) { errorDescription = message }
    }

    /// The sample CDN answers only Japanese IPs. Reading just the response
    /// head tells before the player opens on a blank error.
    public static func checkSample(_ url: URL) async throws {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        bytes.task.cancel()
        let status = (response as! HTTPURLResponse).statusCode
        if status == 403 { throw Failure("预览只能用日本网络播放，请让手机走日本出口后再试") }
        guard status == 200 || status == 206 else { throw Failure("预览打不开：HTTP \(status)") }
    }
}

/// FANZA works fill the columns DLsite ones use (actresses as voice actors,
/// the maker as circle) plus `fanza_detail`, all from the Tonari server.
extension MetadataEnrichment {
    /// What FANZA's search finds for the work's 番号, for picking another
    /// than the one matched.
    public func fanzaMatch(_ productId: String) async throws -> FanzaMatch {
        try await transport.fanzaMatch(productId)
    }

    /// Switches a work to another FANZA work and fetches it afresh: new
    /// metadata and images, and no translation of the old one.
    public func rematch(_ productId: String, to cid: String, onImage: ImageProgress? = nil) async throws {
        try await serially {
            let fanza = try await self.transport.fanzaWork(cid, true)
            let dir = self.documents.appending(path: "images/\(productId)")
            if FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
            let images = try await self.cacheImages(productId, main: fanza.frontCoverUrl, samples: fanza.galleryUrls, descriptions: [], onImage: onImage)
            try await self.update(productId) { row in
                Self.apply(fanza, to: &row)
                images.apply(to: &row)
                row.titleZh = nil
                row.descriptionHtmlZh = nil
                row.scrapedAt = .now
                row.metadataVersion = Catalog.fanza.metadataVersion
            }
            self.onImagesChanged?(productId)
        }
    }

    /// The work kept from an earlier match or a manual pick, else the first
    /// candidate: one whose 品番 is the 番号 itself, else a variant of it.
    func enrichFromFanza(_ productId: String, onImage: ImageProgress?) async throws {
        let row = try await row(productId)!
        let cid: String
        if let kept = row.fanzaContentId {
            cid = kept
        } else {
            guard let first = try await transport.fanzaMatch(productId).candidates.first else {
                throw Fanza.Failure("FANZA 上没有 \(productId) 的数字版")
            }
            cid = first.cid
        }
        let fanza = try await transport.fanzaWork(cid, false)
        let images = try await cacheImages(productId, main: fanza.frontCoverUrl, samples: fanza.galleryUrls, descriptions: [], onImage: onImage)
        try await update(productId) { row in
            Self.apply(fanza, to: &row)
            images.apply(to: &row)
            row.scrapedAt = .now
            row.metadataVersion = Catalog.fanza.metadataVersion
        }
        onImagesChanged?(productId)
    }

    func refreshFanzaMetadata(_ row: Work, fresh: Bool, onImage: ImageProgress?) async throws {
        guard let cid = row.fanzaContentId else {
            return try await enrichFromFanza(row.productId, onImage: onImage)
        }
        let fanza = try await transport.fanzaWork(cid, fresh)
        let imagesChanged = fanza.frontCoverUrl != row.mainImageUrl || fanza.galleryUrls != row.sampleImageUrls
        let cachedImages: CachedImages?
        if imagesChanged {
            let dir = documents.appending(path: "images/\(row.productId)")
            if FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
            cachedImages = try await cacheImages(
                row.productId, main: fanza.frontCoverUrl, samples: fanza.galleryUrls, descriptions: [], onImage: onImage
            )
        } else {
            cachedImages = nil
        }
        try await update(row.productId) { row in
            let titleChanged = fanza.title != row.title
            let description = Self.html(fanza.description)
            let descriptionChanged = Self.content(description) != Self.content(row.descriptionHtml)
            Self.apply(fanza, to: &row)
            cachedImages?.apply(to: &row)
            if titleChanged { row.titleZh = nil }
            if descriptionChanged { row.descriptionHtmlZh = nil }
            row.scrapedAt = .now
            row.metadataVersion = Catalog.fanza.metadataVersion
        }
        if imagesChanged { onImagesChanged?(row.productId) }
    }

    func refreshFanzaStats(_ productId: String) async throws {
        guard let cid = try await row(productId)?.fanzaContentId else {
            throw Fanza.Failure("\(productId) 还没有匹配到 FANZA 作品")
        }
        guard let stats = try await transport.fanzaBatchStats([cid]).first else {
            throw Fanza.Failure("FANZA 没有 \(productId) 的统计数据")
        }
        try await update(productId) { Self.applyStats(stats, to: &$0) }
    }

    static func apply(_ fanza: FanzaWork, to row: inout Work) {
        row.title = fanza.title
        row.descriptionHtml = html(fanza.description)
        row.releaseDate = fanza.releasedAt.map(Fanza.localDay)
        row.voiceActors = fanza.actresses.map(\.name)
        row.circleId = fanza.maker?.id
        row.circleName = fanza.maker?.name
        row.seriesId = fanza.series?.id
        row.seriesName = fanza.series?.name
        row.genresJson = fanza.genres.map { Work.Genre(id: $0.id, name: $0.name) }
        row.mainImageUrl = fanza.frontCoverUrl
        row.sampleImageUrls = fanza.galleryUrls
        row.fanzaContentId = fanza.cid
        row.fanzaDetail = FanzaDetail(
            number: fanza.number, releaseStatus: fanza.releaseStatus, exclusive: fanza.exclusive, contentType: fanza.contentType,
            deliveryStartAt: fanza.deliveryStartAt, durationSeconds: fanza.durationSeconds, label: fanza.label,
            directors: fanza.directors, relatedTags: fanza.relatedTags, actresses: fanza.actresses,
            ratingDistribution: fanza.rating.distribution, hasSampleMovie: fanza.hasSampleMovie
        )
        applyStats(fanza, to: &row)
    }

    /// Rating, reviews, wishlist and ranks: what changes after release.
    static func applyStats(_ fanza: FanzaWork, to row: inout Work) {
        applyStats(
            rating: fanza.rating, wishlistCount: fanza.wishlistCount,
            rankWeek: fanza.rankWeek, rankMonth: fanza.rankMonth, to: &row
        )
    }

    static func applyStats(_ stats: FanzaWorkStats, to row: inout Work) {
        applyStats(
            rating: stats.rating, wishlistCount: stats.wishlistCount,
            rankWeek: stats.rankWeek, rankMonth: stats.rankMonth, to: &row
        )
    }

    private static func applyStats(
        rating: FanzaWork.Rating, wishlistCount: Int, rankWeek: Int?, rankMonth: Int?, to row: inout Work
    ) {
        row.rating = rating.total > 0 ? rating.average : nil
        row.ratingCount = rating.total
        row.reviewCount = rating.withCommentTotal
        row.wishlistCount = wishlistCount
        row.rankWeek = rankWeek
        row.rankMonth = rankMonth
        row.fanzaDetail?.ratingDistribution = rating.distribution
    }

    /// FANZA descriptions are plain text; `description_html` holds HTML.
    static func html(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        return text
            .replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            .replacing("\r\n", with: "\n").replacing("\n", with: "<br>")
    }
}

extension FanzaWork {
    /// A FANZA work's main image is its poster, for cards and players; its
    /// gallery opens with the whole jacket, then the sample images.
    var galleryUrls: [String] { [coverUrl] + sampleImages.map(\.url) }
}

extension Work {
    /// A FANZA work read live, filled in like a library row so the work
    /// page's sections can show it. Its images stay remote; its id is the
    /// 番号 the library would file it under, else FANZA's maker code.
    public static func fanzaOnline(_ fanza: FanzaWork) -> Work {
        var row = Work.shell(FanzaNumber.extract(fanza.number) ?? fanza.number, folderPath: "", folderId: nil, at: .now)
        MetadataEnrichment.apply(fanza, to: &row)
        row.scrapedAt = .now
        return row
    }
}
