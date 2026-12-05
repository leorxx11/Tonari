import Foundation
import GRDB

/// Fills works with metadata and caches their images under
/// `Documents/images/<id>/` (stored as paths relative to Documents): RJ works
/// straight from DLsite, FANZA ones through the Tonari server.
///
/// Every request goes through one serial gate with a pause between works, so
/// the background queue, manual refreshes and the detail page's auto-fetch
/// never hit DLsite concurrently and trip its rate limiting.
public actor MetadataEnrichment {
    public struct Transport: Sendable {
        public var page: @Sendable (String) async throws -> String
        public var productInfos: @Sendable ([String]) async throws -> Data
        public var download: @Sendable (URL, URL) async throws -> Void
        public var fanzaMatch: @Sendable (String) async throws -> [FanzaCandidate]
        public var fanzaWork: @Sendable (String, Bool) async throws -> FanzaWork
        public var fanzaBatchStats: @Sendable ([String]) async throws -> [FanzaWorkStats]

        public static func live(_ client: DLsiteClient = DLsiteClient()) -> Transport {
            Transport(
                page: client.workPage,
                productInfos: client.productInfos,
                download: client.download,
                fanzaMatch: { try await TonariServer.configured().match($0) },
                fanzaWork: { try await TonariServer.configured().work($0, fresh: $1) },
                fanzaBatchStats: { try await TonariServer.configured().batchStats($0) }
            )
        }
    }

    /// (completed, total, what) while downloading a work's images.
    public typealias ImageProgress = @Sendable (Int, Int, String) -> Void

    public struct BatchStatsResult: Equatable, Sendable {
        public let total: Int
        public let updated: Int
        public let failed: Int
    }

    public struct MetadataUpgradeResult: Equatable, Sendable {
        public let updated: Int
        public let failedIds: [String]
        public let cancelled: Bool
    }

    let database: AppDatabase
    let documents: URL
    let transport: Transport
    let onImagesChanged: (@Sendable (String) -> Void)?
    private let pause: Duration
    private var gate: Task<Void, Never>?

    public init(
        database: AppDatabase,
        documents: URL,
        transport: Transport = .live(),
        pause: Duration = .milliseconds(200),
        onImagesChanged: (@Sendable (String) -> Void)? = nil
    ) {
        self.database = database
        self.documents = documents
        self.transport = transport
        self.pause = pause
        self.onImagesChanged = onImagesChanged
    }

    /// Whether a work still lacks metadata or its cover file.
    public nonisolated static func needsEnrichment(_ work: Work, documents: URL) -> Bool {
        guard work.scrapedAt != nil, let cover = work.mainImageLocalPath else { return true }
        return !FileManager.default.fileExists(atPath: documents.appending(path: cover).path)
    }

    /// First-time enrichment; returns immediately for a work that has it.
    public func enrich(_ productId: String, onImage: ImageProgress? = nil) async throws {
        try await serially {
            guard let row = try await self.row(productId), Self.needsEnrichment(row, documents: self.documents) else { return }
            try await self.enrichFully(productId, onImage: onImage)
        }
    }

    /// Re-fetches metadata and stats; re-downloads images automatically when
    /// their addresses changed (or when the cover is missing). A translation
    /// survives unless the text it was made from changed.
    public func refreshMetadata(_ productId: String, fresh: Bool = false, onImage: ImageProgress? = nil) async throws {
        try await serially {
            guard let row = try await self.row(productId) else { return }
            if Self.needsEnrichment(row, documents: self.documents) {
                return try await self.enrichFully(productId, onImage: onImage)
            }
            if Catalog.of(productId) == .fanza {
                return try await self.refreshFanzaMetadata(row, fresh: fresh, onImage: onImage)
            }
            let work = try await self.fetchWork(productId)
            let stats = try? await self.fetchStats(productId)
            let oldDescriptionUrls = (try? row.descriptionHtml.map(WorkDescription.parse).map(WorkDescription.imageURLs)) ?? []
            let imagesChanged = work.mainImageUrl != row.mainImageUrl
                || work.sampleImageUrls != row.sampleImageUrls
                || work.descriptionImageUrls != oldDescriptionUrls
            let cachedImages: CachedImages?
            if imagesChanged {
                let dir = self.documents.appending(path: "images/\(productId)")
                if FileManager.default.fileExists(atPath: dir.path) {
                    try FileManager.default.removeItem(at: dir)
                }
                cachedImages = try await self.cacheImages(
                    productId, main: work.mainImageUrl, samples: work.sampleImageUrls,
                    descriptions: work.descriptionImageUrls, onImage: onImage
                )
            } else {
                cachedImages = nil
            }
            try await self.update(productId) { row in
                let titleChanged = work.title != row.title
                let descriptionChanged = Self.content(work.descriptionHtml) != Self.content(row.descriptionHtml)
                Self.apply(work, stats, to: &row)
                cachedImages?.apply(to: &row)
                if titleChanged { row.titleZh = nil }
                if descriptionChanged { row.descriptionHtmlZh = nil }
                row.scrapedAt = .now
                row.metadataVersion = Catalog.dlsite.metadataVersion
            }
            if imagesChanged { self.onImagesChanged?(productId) }
        }
    }

    /// What a translation is made from. Compared instead of raw HTML because
    /// serializers spell markup differently (`<img>` vs `<img />`), and a
    /// description stored by the Flutter build must still count as unchanged.
    static func content(_ html: String?) -> [WorkDescription.Item]? {
        try? html.map(WorkDescription.parse)
    }

    /// Only the fast-changing numbers: sales, rating, price, ranks.
    public func refreshStats(_ productId: String) async throws {
        try await serially {
            if Catalog.of(productId) == .fanza {
                return try await self.refreshFanzaStats(productId)
            }
            let stats = try await self.fetchStats(productId)
            guard !stats.isEmpty else { throw DLsiteClient.Failure("DLsite 没有 \(productId) 的统计数据") }
            try await self.update(productId) { Self.apply(stats, to: &$0) }
        }
    }

    /// Re-downloads a work's images, leaving every other column alone.
    public func refreshImages(_ productId: String, onImage: ImageProgress? = nil) async throws {
        try await downloadImages(productId, replacing: true, onImage: onImage)
    }

    /// Downloads only the images missing on disk, e.g. description images
    /// cleared from storage; the cover and samples stay where they are.
    public func downloadMissingImages(_ productId: String, onImage: ImageProgress? = nil) async throws {
        try await downloadImages(productId, replacing: false, onImage: onImage)
    }

    private func downloadImages(_ productId: String, replacing: Bool, onImage: ImageProgress?) async throws {
        try await serially {
            guard let row = try await self.row(productId) else { return }
            guard let mainUrl = row.mainImageUrl else {
                throw DLsiteClient.Failure("\(productId) 还没有抓取过元数据，无法下载图片")
            }
            let descriptionUrls = try row.descriptionHtml.map(WorkDescription.parse).map(WorkDescription.imageURLs) ?? []
            let dir = self.documents.appending(path: "images/\(productId)")
            if replacing, FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.removeItem(at: dir)
            }
            let images = try await self.cacheImages(productId, main: mainUrl, samples: row.sampleImageUrls, descriptions: descriptionUrls, onImage: onImage)
            try await self.update(productId) { images.apply(to: &$0) }
            self.onImagesChanged?(productId)
        }
    }

    /// Batched stats refresh over every enriched work: DLsite in chunks of 30
    /// (`product/info/ajax`), FANZA in chunks of 20 (`POST /v1/fanza/stats/batch`).
    public func refreshAllStats(onProgress: @Sendable (Int, Int) -> Void) async -> BatchStatsResult {
        let works = try! await database.reader.read { db in
            try Work.filter(Column("is_removed") == false && Column("scraped_at") != nil)
                .order(Column("product_id"))
                .fetchAll(db)
        }
        let dlsiteIds = works.filter { Catalog.of($0.productId) == .dlsite }.map(\.productId)
        let fanzaWorks: [(productId: String, cid: String)] = works.compactMap { work in
            guard Catalog.of(work.productId) == .fanza, let cid = work.fanzaContentId else { return nil }
            return (work.productId, cid)
        }
        let total = dlsiteIds.count + fanzaWorks.count
        var completed = 0
        var updated = 0
        var failed = 0
        onProgress(0, total)

        for chunk in Self.chunks(dlsiteIds, size: DLsiteClient.productInfoBatchLimit) {
            do {
                let batchUpdated: Int = try await serially {
                    let data = try await self.transport.productInfos(chunk)
                    let parsed = DLsiteParser.parseAjaxBatch(data)
                    let matched = chunk.compactMap { id in parsed[id].map { (id, $0) } }
                    if !matched.isEmpty {
                        try await self.database.writer.write { db in
                            let now = Date.now
                            for (id, stats) in matched {
                                guard var row = try Work.fetchOne(db, key: id) else { continue }
                                Self.apply(stats, to: &row)
                                row.updatedAt = now
                                try row.update(db)
                            }
                        }
                    }
                    let missing = chunk.filter { parsed[$0] == nil }
                    if !missing.isEmpty {
                        DiagnosticLog.shared.write("metadata", "stats_batch_missing", ["catalog": "dlsite", "ids": missing.joined(separator: ",")])
                    }
                    return matched.count
                }
                updated += batchUpdated
                failed += chunk.count - batchUpdated
            } catch {
                failed += chunk.count
                DiagnosticLog.shared.write("metadata", "stats_batch_failed", ["catalog": "dlsite", "count": chunk.count, "error": "\(error)"])
            }
            completed += chunk.count
            onProgress(completed, total)
        }

        for chunk in Self.chunks(fanzaWorks, size: TonariServer.statsBatchLimit) {
            do {
                let cids = Array(Set(chunk.map(\.cid))).sorted()
                let batchUpdated: Int = try await serially {
                    let items = try await self.transport.fanzaBatchStats(cids)
                    let byCid = Dictionary(uniqueKeysWithValues: items.map { ($0.cid, $0) })
                    let matched = chunk.compactMap { entry in byCid[entry.cid].map { (entry.productId, $0) } }
                    if !matched.isEmpty {
                        try await self.database.writer.write { db in
                            let now = Date.now
                            for (id, stats) in matched {
                                guard var row = try Work.fetchOne(db, key: id) else { continue }
                                Self.applyStats(stats, to: &row)
                                row.updatedAt = now
                                try row.update(db)
                            }
                        }
                    }
                    let missing = chunk.filter { byCid[$0.cid] == nil }.map(\.productId)
                    if !missing.isEmpty {
                        DiagnosticLog.shared.write("metadata", "stats_batch_missing", ["catalog": "fanza", "ids": missing.joined(separator: ",")])
                    }
                    return matched.count
                }
                updated += batchUpdated
                failed += chunk.count - batchUpdated
            } catch {
                failed += chunk.count
                DiagnosticLog.shared.write("metadata", "stats_batch_failed", ["catalog": "fanza", "count": chunk.count, "error": "\(error)"])
            }
            completed += chunk.count
            onProgress(completed, total)
        }

        return BatchStatsResult(total: total, updated: updated, failed: failed)
    }

    /// Refreshes enriched works whose `metadata_version` is behind their
    /// catalog's current parser version. Stops cooperatively on cancellation;
    /// each work persists its new `metadata_version` as it finishes, so later
    /// runs pick up right where this one stopped.
    public func refreshOutdated(
        of catalog: Catalog? = nil,
        fresh: Bool = false,
        onProgress: @Sendable (Int, Int, String) -> Void
    ) async -> MetadataUpgradeResult {
        let ids = try! await database.reader.read { try LibraryUpdate.outdatedWorkIds($0, catalog: catalog) }
        var updated = 0
        var failedIds: [String] = []
        for (index, id) in ids.enumerated() {
            if Task.isCancelled {
                return MetadataUpgradeResult(updated: updated, failedIds: failedIds, cancelled: true)
            }
            onProgress(index, ids.count, id)
            do {
                try await refreshMetadata(id, fresh: fresh)
                updated += 1
            } catch is CancellationError {
                return MetadataUpgradeResult(updated: updated, failedIds: failedIds, cancelled: true)
            } catch {
                if Task.isCancelled {
                    return MetadataUpgradeResult(updated: updated, failedIds: failedIds, cancelled: true)
                }
                failedIds.append(id)
                DiagnosticLog.shared.write("metadata", "metadata_refresh_failed", ["productId": id, "error": "\(error)"])
            }
        }
        return MetadataUpgradeResult(updated: updated, failedIds: failedIds, cancelled: false)
    }

    /// Marks every enriched work of `catalog` for refresh and runs the
    /// resumable upgrade queue over them. Returns how many failed.
    public func refreshAllMetadata(of catalog: Catalog, fresh: Bool = false, onProgress: @Sendable (Int, Int) -> Void) async -> Int {
        _ = try! database.markForMetadataRefresh(catalog: catalog)
        let result = await refreshOutdated(of: catalog, fresh: fresh) { done, total, _ in
            onProgress(done, total)
        }
        let total = result.updated + result.failedIds.count
        onProgress(total, total)
        return result.failedIds.count
    }

    private static func chunks<T>(_ items: [T], size: Int) -> [[T]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    // MARK: - Internals

    func serially<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = gate
        let pause = self.pause
        let run = Task {
            await previous?.value
            return try await body()
        }
        gate = Task {
            _ = try? await run.value
            try? await Task.sleep(for: pause)
        }
        return try await run.value
    }

    private func enrichFully(_ productId: String, onImage: ImageProgress?) async throws {
        if Catalog.of(productId) == .fanza {
            return try await enrichFromFanza(productId, onImage: onImage)
        }
        let work = try await fetchWork(productId)
        let stats = try? await fetchStats(productId)
        let images = try await cacheImages(
            productId, main: work.mainImageUrl, samples: work.sampleImageUrls,
            descriptions: work.descriptionImageUrls, onImage: onImage
        )
        try await update(productId) { row in
            Self.apply(work, stats, to: &row)
            images.apply(to: &row)
            row.scrapedAt = .now
            row.metadataVersion = Catalog.dlsite.metadataVersion
        }
        onImagesChanged?(productId)
    }

    /// A work straight from DLsite and not stored, for works outside the
    /// library; its images stay remote (`mainImageUrl`, `sampleImageUrls`).
    public func preview(_ productId: String) async throws -> Work {
        let work = try await fetchWork(productId)
        let stats = try? await fetchStats(productId)
        var row = Work.shell(productId, folderPath: "", folderId: nil, at: .now)
        Self.apply(work, stats, to: &row)
        row.scrapedAt = .now
        return row
    }

    /// A previewed work with fresh sales, rating and price, the only parts
    /// that change often; one small request instead of the whole page.
    public func refreshStats(of work: Work) async throws -> Work {
        var row = work
        Self.apply(try await fetchStats(work.productId), to: &row)
        return row
    }

    /// DLsite translation editions (e.g. 大家一起来翻译) have their own RJ but a
    /// sparse page: no sample gallery, often no cast or runtime. Fetch the
    /// original and merge.
    private func fetchWork(_ productId: String) async throws -> DLsiteWork {
        let translated = try DLsiteParser.parseHTML(try await transport.page(productId), productId: productId)
        guard let originalId = translated.originalProductId else { return translated }
        do {
            let original = try DLsiteParser.parseHTML(try await transport.page(originalId), productId: originalId)
            return Self.merge(translated, original)
        } catch {
            DiagnosticLog.shared.write("metadata", "original_fetch_failed", ["productId": productId, "original": originalId, "error": "\(error)"])
            return translated
        }
    }

    private func fetchStats(_ productId: String) async throws -> DLsiteStats {
        DLsiteParser.parseAjax(try await transport.productInfos([productId]), productId: productId)
    }

    /// The translation wins for localized fields (title, description,
    /// languages); the original for catalog data translation pages omit
    /// (gallery, cast, runtime, tags). Stats come from neither.
    static func merge(_ t: DLsiteWork, _ o: DLsiteWork) -> DLsiteWork {
        var m = t
        m.titleRomaji = t.titleRomaji ?? o.titleRomaji
        m.circleId = t.circleId ?? o.circleId
        m.circleName = t.circleName ?? o.circleName
        m.releaseDate = o.releaseDate ?? t.releaseDate
        m.voiceActors = o.voiceActors.isEmpty ? t.voiceActors : o.voiceActors
        m.illustrators = o.illustrators.isEmpty ? t.illustrators : o.illustrators
        m.scenarioWriters = o.scenarioWriters.isEmpty ? t.scenarioWriters : o.scenarioWriters
        m.musicians = o.musicians.isEmpty ? t.musicians : o.musicians
        m.ageRating = t.ageRating ?? o.ageRating
        m.workType = t.workType ?? o.workType
        m.workTypeName = t.workTypeName ?? o.workTypeName
        m.fileFormats = t.fileFormats.isEmpty ? o.fileFormats : t.fileFormats
        m.supportedLanguages = t.supportedLanguages.isEmpty ? o.supportedLanguages : t.supportedLanguages
        m.genres = o.genres.isEmpty ? t.genres : o.genres
        m.fileSize = o.fileSize ?? t.fileSize
        m.seriesId = t.seriesId ?? o.seriesId
        m.seriesName = t.seriesName ?? o.seriesName
        m.descriptionHtml = t.descriptionHtml ?? o.descriptionHtml
        m.mainImageUrl = o.mainImageUrl
        m.sampleImageUrls = o.sampleImageUrls.isEmpty ? t.sampleImageUrls : o.sampleImageUrls
        m.descriptionImageUrls = t.descriptionImageUrls.isEmpty ? o.descriptionImageUrls : t.descriptionImageUrls
        return m
    }

    static func apply(_ work: DLsiteWork, _ stats: DLsiteStats?, to row: inout Work) {
        if let stats { apply(stats, to: &row) }
        row.title = work.title
        row.titleRomaji = work.titleRomaji
        row.originalProductId = work.originalProductId
        row.circleId = work.circleId
        row.circleName = work.circleName
        row.releaseDate = work.releaseDate
        row.voiceActors = work.voiceActors
        row.illustrators = work.illustrators
        row.scenarioWriters = work.scenarioWriters
        row.musicians = work.musicians
        row.ageRating = work.ageRating
        row.workType = work.workType
        row.workTypeName = work.workTypeName
        row.fileFormats = work.fileFormats
        row.supportedLanguages = work.supportedLanguages
        row.genresJson = work.genres
        row.fileSize = work.fileSize
        row.seriesId = work.seriesId
        row.seriesName = work.seriesName
        row.descriptionHtml = work.descriptionHtml
        row.mainImageUrl = work.mainImageUrl
        row.sampleImageUrls = work.sampleImageUrls
    }

    static func apply(_ stats: DLsiteStats, to row: inout Work) {
        row.rating = stats.rateAverage
        row.ratingCount = stats.rateCount
        row.reviewCount = stats.reviewCount
        row.dlCount = stats.dlCount
        row.wishlistCount = stats.wishlistCount
        row.rankDay = stats.rankDay
        row.rankWeek = stats.rankWeek
        row.rankMonth = stats.rankMonth
        row.currentPrice = stats.price
        row.officialPrice = stats.officialPrice
        row.discountRate = stats.discountRate
    }

    struct CachedImages {
        let main: String
        let samples: [String]
        /// Aligned with the description's image URLs; "" where a download failed.
        let descriptions: [String]

        func apply(to row: inout Work) {
            row.mainImageLocalPath = main
            row.sampleImageLocalPaths = samples
            row.descriptionImageLocalPaths = descriptions
        }
    }

    func cacheImages(
        _ productId: String, main: String, samples: [String], descriptions: [String], onImage: ImageProgress?
    ) async throws -> CachedImages {
        let relativeDir = "images/\(productId)"
        try FileManager.default.createDirectory(at: documents.appending(path: relativeDir), withIntermediateDirectories: true)
        enum Slot { case main, sample, description }
        let jobs: [(slot: Slot, url: String, name: String, label: String)] =
            [(.main, main, "main", "主图")]
            + samples.enumerated().map { (.sample, $1, "smp\($0 + 1)", "样本图 \($0 + 1)/\(samples.count)") }
            + descriptions.enumerated().map { (.description, $1, "desc\($0 + 1)", "描述图 \($0 + 1)/\(descriptions.count)") }

        var mainPath: String?
        var samplePaths: [String] = []
        var descriptionPaths: [String] = []
        for (done, job) in jobs.enumerated() {
            onImage?(done, jobs.count, job.label)
            let relative = "\(relativeDir)/\(job.name)\(Self.imageExtension(job.url))"
            let target = documents.appending(path: relative)
            var saved: String?
            if let size = try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int, size > 0 {
                saved = relative
            } else {
                do {
                    try await transport.download(URL(string: job.url)!, target)
                    saved = relative
                } catch {
                    DiagnosticLog.shared.write("metadata", "image_download_failed", ["url": job.url, "error": "\(error)"])
                }
            }
            switch job.slot {
            case .main: mainPath = saved
            case .sample: if let saved { samplePaths.append(saved) }
            case .description: descriptionPaths.append(saved ?? "")
            }
            onImage?(done + 1, jobs.count, job.label)
        }
        guard let mainPath else { throw DLsiteClient.Failure("主图下载失败：\(productId)") }
        return CachedImages(main: mainPath, samples: samplePaths, descriptions: descriptionPaths)
    }

    /// Extension from the URL, `.jpg` when missing or implausible.
    static func imageExtension(_ url: String) -> String {
        let path = URL(string: url)?.path ?? url
        let ext = (path as NSString).pathExtension
        return ext.isEmpty || ext.count > 4 ? ".jpg" : ".\(ext)"
    }

    func row(_ productId: String) async throws -> Work? {
        try await database.reader.read { try Work.fetchOne($0, key: productId) }
    }

    func update(_ productId: String, _ change: @escaping @Sendable (inout Work) -> Void) async throws {
        try await database.writer.write { db in
            guard var row = try Work.fetchOne(db, key: productId) else { return }
            change(&row)
            row.updatedAt = .now
            try row.update(db)
        }
    }
}
