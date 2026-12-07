import Foundation
import GRDB
import Testing
@testable import TonariCore

struct MetadataEnrichmentTests {
    let documents = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func imageExtensionFallsBackToJpg() {
        #expect(MetadataEnrichment.imageExtension("https://a/b/x.png?v=1") == ".png")
        #expect(MetadataEnrichment.imageExtension("https://a/b/noext") == ".jpg")
    }

    private func service(
        _ db: AppDatabase,
        downloads: Downloads,
        onImagesChanged: (@Sendable (String) -> Void)? = nil
    ) throws -> MetadataEnrichment {
        let work = try TonariServer.decoder.decode(DLsiteWork.self, from: ServerSamples.data("dlsite/work-RJ01560714.json"))
        let stats = try TonariServer.decoder.decode(DLsiteStatsBatch.self, from: ServerSamples.data("dlsite/stats-batch.json")).items
        return MetadataEnrichment(database: db, documents: documents, transport: .init(
            dlsiteWork: { _, _ in work },
            dlsiteStats: { _ in stats },
            download: { url, target in
                downloads.record(url)
                try Data("img".utf8).write(to: target)
            },
            fanzaMatch: { _ in fatalError("RJ works never ask FANZA") },
            fanzaWork: { _, _ in fatalError("RJ works never ask FANZA") },
            fanzaBatchStats: { _ in fatalError("RJ works never ask FANZA") }
        ), pause: .zero, onImagesChanged: onImagesChanged)
    }

    final class Downloads: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func record(_ url: URL) { lock.withLock { urls.append(url) } }
        var count: Int { lock.withLock { urls.count } }
    }

    @Test func statsRefreshKeepsTheRest() async throws {
        var work = Work.shell("RJ01560714", folderPath: "", folderId: nil, at: .now)
        work.title = "旧标题"
        let refreshed = try await service(try AppDatabase.inMemory(), downloads: Downloads()).refreshStats(of: work)
        #expect(refreshed.title == "旧标题")
        #expect(refreshed.currentPrice != nil && refreshed.dlCount != nil)
    }

    @Test func previewLeavesTheLibraryAlone() async throws {
        let db = try AppDatabase.inMemory()
        let downloads = Downloads()
        let work = try await service(db, downloads: downloads).preview("RJ01560714", fresh: false)
        #expect(work.circleName == "text 2")
        #expect(work.mainImageUrl != nil && work.mainImageLocalPath == nil)
        #expect(work.currentPrice != nil)
        #expect(downloads.count == 0)
        #expect(try await db.reader.read { try Work.fetchCount($0) } == 0)
    }

    @Test func enrichFillsWorkAndCachesImagesOnce() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { try Work.shell("RJ01560714", folderPath: "/x", folderId: nil, at: .now).insert($0) }
        let downloads = Downloads()
        let enrichment = try service(db, downloads: downloads)

        try await enrichment.enrich("RJ01560714")
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01560714")! }
        #expect(work.circleName == "text 2")
        #expect(work.releaseDate == Calendar.current.date(from: DateComponents(year: 2026, month: 2, day: 9)))
        #expect(work.dlCount == 4080)
        #expect(work.mainImageLocalPath == "images/RJ01560714/main.jpg")
        #expect(work.sampleImageLocalPaths.count == 5)
        #expect(work.scrapedAt != nil)
        #expect(work.metadataVersion == Catalog.dlsite.metadataVersion)
        #expect(!MetadataEnrichment.needsEnrichment(work, documents: documents))

        let firstCount = downloads.count
        try await enrichment.enrich("RJ01560714")
        #expect(downloads.count == firstCount)
    }

    @Test func downloadMissingImagesFetchesOnlyWhatIsGone() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { try Work.shell("RJ01560714", folderPath: "/x", folderId: nil, at: .now).insert($0) }
        let downloads = Downloads()
        let enrichment = try service(db, downloads: downloads)
        try await enrichment.enrich("RJ01560714")
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01560714")! }
        let removed = documents.appending(path: work.sampleImageLocalPaths[0])
        try FileManager.default.removeItem(at: removed)

        let before = downloads.count
        try await enrichment.downloadMissingImages("RJ01560714")
        #expect(downloads.count == before + 1)
        #expect(FileManager.default.fileExists(atPath: removed.path))
    }

    @Test func refreshMetadataKeepsTranslationWhenTextIsUnchanged() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { try Work.shell("RJ01560714", folderPath: "/x", folderId: nil, at: .now).insert($0) }
        let enrichment = try service(db, downloads: Downloads())
        try await enrichment.enrich("RJ01560714")
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET title_zh = '译', description_html_zh = '译文'") }

        try await enrichment.refreshMetadata("RJ01560714")
        let kept = try await db.reader.read { try Work.fetchOne($0, key: "RJ01560714")! }
        #expect(kept.titleZh == "译")
        #expect(kept.descriptionHtmlZh == "译文")

        // Same content, markup spelled the way the Flutter build stored it.
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET description_html = replace(description_html, ' />', '>')") }
        try await enrichment.refreshMetadata("RJ01560714")
        #expect(try await db.reader.read { try Work.fetchOne($0, key: "RJ01560714")! }.descriptionHtmlZh == "译文")

        try await db.writer.write { try $0.execute(sql: "UPDATE works SET title = '旧标题'") }
        try await enrichment.refreshMetadata("RJ01560714")
        let reset = try await db.reader.read { try Work.fetchOne($0, key: "RJ01560714")! }
        #expect(reset.titleZh == nil)
        #expect(reset.descriptionHtmlZh == "译文")
    }

    @Test func refreshMetadataRedownloadsChangedImagesAndNotifiesCache() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { try Work.shell("RJ01560714", folderPath: "/x", folderId: nil, at: .now).insert($0) }
        let downloads = Downloads()
        let invalidated = Downloads()
        let enrichment = try service(db, downloads: downloads) { id in invalidated.record(URL(string: "evict://\(id)")!) }
        try await enrichment.enrich("RJ01560714")
        let afterEnrich = downloads.count
        #expect(invalidated.count == 1)

        // Same image URLs: no image download, no cache invalidation.
        try await enrichment.refreshMetadata("RJ01560714")
        #expect(downloads.count == afterEnrich)
        #expect(invalidated.count == 1)

        // Changed main image URL: re-downloads images and notifies cache.
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET main_image_url = 'https://old.jpg'") }
        try await enrichment.refreshMetadata("RJ01560714")
        #expect(downloads.count > afterEnrich)
        #expect(invalidated.count == 2)
    }

    @Test func refreshAllStatsBatchesDLsiteRequests() async throws {
        let db = try AppDatabase.inMemory()
        for id in ["RJ01000001", "RJ01000002", "RJ01000003"] {
            var work = Fixtures.work(id)
            work.scrapedAt = .now
            work.dlCount = 1
            try await db.writer.write { [work] in try work.insert($0) }
        }
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var batches: [[String]] = []
            func record(_ ids: [String]) { lock.withLock { batches.append(ids) } }
            var all: [[String]] { lock.withLock { batches } }
        }
        let counter = Counter()
        let service = MetadataEnrichment(database: db, documents: documents, transport: .init(
            dlsiteWork: { _, _ in fatalError() },
            dlsiteStats: { ids in
                counter.record(ids)
                return [DLsiteStats(productId: "RJ01000001", dlCount: 100), DLsiteStats(productId: "RJ01000002", dlCount: 200)]
            },
            download: { _, _ in fatalError() },
            fanzaMatch: { _ in fatalError() },
            fanzaWork: { _, _ in fatalError() },
            fanzaBatchStats: { _ in fatalError() }
        ), pause: .zero)

        let result = await service.refreshAllStats { _, _ in }
        #expect(counter.all == [["RJ01000001", "RJ01000002", "RJ01000003"]])
        #expect(result == .init(total: 3, updated: 2, failed: 1))
        let updated = try await db.reader.read { db in
            try [Work.fetchOne(db, key: "RJ01000001")!.dlCount, Work.fetchOne(db, key: "RJ01000002")!.dlCount, Work.fetchOne(db, key: "RJ01000003")!.dlCount]
        }
        #expect(updated == [100, 200, 1])
    }
}
