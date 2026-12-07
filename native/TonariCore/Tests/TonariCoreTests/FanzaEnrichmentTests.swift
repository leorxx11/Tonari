import Foundation
import GRDB
import Testing
@testable import TonariCore

struct FanzaEnrichmentTests {
    let documents = URL.temporaryDirectory.appending(path: UUID().uuidString)

    /// Answers from the server samples; SSIS-001's work stands in for every
    /// cid, so a rematch is told by the cid written back.
    private func service(
        _ db: AppDatabase,
        downloads: MetadataEnrichmentTests.Downloads = .init(),
        onFanzaWork: (@Sendable (String, Bool) -> Void)? = nil
    ) -> MetadataEnrichment {
        MetadataEnrichment(database: db, documents: documents, transport: .init(
            dlsiteWork: { _, _ in fatalError("FANZA works never ask DLsite") },
            dlsiteStats: { _ in fatalError("FANZA works never ask DLsite") },
            download: { url, target in
                downloads.record(url)
                try Data("img".utf8).write(to: target)
            },
            fanzaMatch: { number in
                try TonariServer.decoder.decode(FanzaMatch.self, from: try ServerSamples.data("fanza/match-\(number).json"))
            },
            fanzaWork: { cid, fresh in
                onFanzaWork?(cid, fresh)
                let data = try ServerSamples.data("fanza/work-ssis00001.json")
                let json = String(decoding: data, as: UTF8.self).replacing(#""cid": "ssis00001""#, with: #""cid": "\#(cid)""#)
                return try TonariServer.decoder.decode(FanzaWork.self, from: Data(json.utf8))
            },
            fanzaBatchStats: { cids in
                let sample = try TonariServer.decoder.decode(FanzaStatsBatch.self, from: try ServerSamples.data("fanza/stats-batch.json")).items[0]
                return cids.map { cid in
                    FanzaWorkStats(cid: cid, rankWeek: sample.rankWeek, rankMonth: sample.rankMonth, wishlistCount: sample.wishlistCount, rating: sample.rating)
                }
            }
        ), pause: .zero)
    }

    private func importShell(_ id: String, _ db: AppDatabase) async throws {
        try await db.writer.write { try Work.shell(id, folderPath: "/x/\(id)", folderId: nil, at: .now).insert($0) }
    }

    private func work(_ id: String, _ db: AppDatabase) async throws -> Work {
        try await db.reader.read { try Work.fetchOne($0, key: id)! }
    }

    @Test func enrichMatchesAndFillsSharedColumns() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        let downloads = MetadataEnrichmentTests.Downloads()
        try await service(db, downloads: downloads).enrich("SSIS-001")

        let work = try await work("SSIS-001", db)
        #expect(work.fanzaContentId == "ssis00001")
        #expect(work.title == "title 1")
        #expect(work.descriptionHtml == "description 1")
        #expect(work.voiceActors == ["actresses 1", "actresses 2"])
        #expect(work.circleName == "エスワン ナンバーワンスタイル" && work.circleId == "3152")
        #expect(work.seriesName == nil)
        #expect(work.genresJson.count == 8)
        #expect(work.releaseDate == Calendar.current.date(from: DateComponents(year: 2021, month: 2, day: 19)))
        #expect(work.rating == 4.22 && work.ratingCount == 23 && work.reviewCount == 19)
        #expect(work.wishlistCount == 13450)
        #expect(work.mainImageUrl == "https://awsimgsrc.dmm.co.jp/pics_dig/digital/video/ssis00001/ssis00001ps.jpg")
        #expect(work.mainImageLocalPath == "images/SSIS-001/main.jpg")
        #expect(work.sampleImageUrls.first == "https://awsimgsrc.dmm.co.jp/pics_dig/digital/video/ssis00001/ssis00001pl.jpg")
        #expect(work.sampleImageLocalPaths.count == 11)
        #expect(downloads.count == 12)
        let detail = try #require(work.fanzaDetail)
        #expect(detail.contentType == "2d" && detail.exclusive && detail.hasSampleMovie)
        #expect(detail.durationSeconds == 8826)
        #expect(detail.label?.name == "S1 NO.1 STYLE")
        #expect(detail.actresses.map(\.ruby) == ["nameRuby 1", "nameRuby 2"])
        #expect(detail.ratingDistribution == [0, 1, 5, 5, 12])
        #expect(work.metadataVersion == Catalog.fanza.metadataVersion)
        #expect(!MetadataEnrichment.needsEnrichment(work, documents: documents))
    }

    @Test func onlineWorkReadsLikeALibraryRow() throws {
        let fanza = try TonariServer.decoder.decode(FanzaWork.self, from: try ServerSamples.data("fanza/work-ssis00001.json"))
        let work = Work.fanzaOnline(fanza)
        #expect(work.productId == "SSIS-001")
        #expect(work.fanzaContentId == "ssis00001")
        #expect(work.mainImageUrl!.hasSuffix("ssis00001ps.jpg") && work.mainImageLocalPath == nil)
        #expect(work.sampleImageUrls.first!.hasSuffix("ssis00001pl.jpg") && work.sampleImageUrls.count == 11)
        #expect(work.voiceActors.count == 2 && work.rating == 4.22)
        #expect(work.fanzaDetail?.actresses.map(\.id) == ["1006229", "1060823"])
        #expect(work.fanzaDetail?.number == "SSIS-001")
    }

    @Test func refreshingAllRefetchesImagesOnlyWhereTheirAddressesChanged() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        try await importShell("MIDV-001", db)
        try await importShell("RJ01000001", db)
        let downloads = MetadataEnrichmentTests.Downloads()
        let service = service(db, downloads: downloads)
        try await service.enrich("SSIS-001")
        try await service.enrich("MIDV-001")
        #expect(downloads.count == 24)
        // Imported before the poster became the main image.
        try await db.writer.write {
            try $0.execute(sql: "UPDATE works SET main_image_url = 'jacket', description_html = 'a&lt;br&gt;b' WHERE product_id = 'MIDV-001'")
        }

        #expect(await service.refreshAllMetadata(of: .fanza) { _, _ in } == 0)
        #expect(downloads.count == 36)
        let midv = try await work("MIDV-001", db)
        #expect(midv.mainImageUrl!.hasSuffix("ps.jpg") && midv.descriptionHtml == "description 1")
    }

    @Test func latestDeliveredCandidateWins() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("MIDV-001", db)
        try await service(db).enrich("MIDV-001")
        #expect(try await work("MIDV-001", db).fanzaContentId == "midv00001")
    }

    @Test func aVariantMatchesWhenNoWorkHasTheNumberItself() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("START-023", db)
        try await service(db).enrich("START-023")
        #expect(try await work("START-023", db).fanzaContentId == "1start00023v")
    }

    @Test func noDigitalEditionSaysSo() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("ABP-001", db)
        await #expect { try await service(db).enrich("ABP-001") } throws: {
            $0.localizedDescription == "FANZA 上没有 ABP-001 的数字版"
        }
        #expect(try await work("ABP-001", db).scrapedAt == nil)
    }

    @Test func rematchKeepsThePickAndDropsTheOldTranslation() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("MIDV-001", db)
        let enrichment = service(db)
        try await enrichment.enrich("MIDV-001")
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET title_zh = '译', description_html_zh = '译文'") }
        #expect(try await enrichment.fanzaMatch("MIDV-001").candidates.map(\.cid) == ["midv00001", "48midv00001", "48midv00001ai"])

        try await enrichment.rematch("MIDV-001", to: "48midv00001")
        var work = try await work("MIDV-001", db)
        #expect(work.fanzaContentId == "48midv00001")
        #expect(work.titleZh == nil && work.descriptionHtmlZh == nil)

        try await enrichment.refreshMetadata("MIDV-001")
        try await enrichment.refreshStats("MIDV-001")
        work = try await self.work("MIDV-001", db)
        #expect(work.fanzaContentId == "48midv00001")
    }

    @Test func statsRefreshTouchesOnlyNumbers() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        let enrichment = service(db)
        try await enrichment.enrich("SSIS-001")
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET title = '旧', wishlist_count = 1") }
        try await enrichment.refreshStats("SSIS-001")
        let work = try await work("SSIS-001", db)
        #expect(work.title == "旧")
        #expect(work.wishlistCount == 13450)
    }

    @Test func refreshMetadataForwardsFreshFlag() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            private var flags: [Bool] = []
            func record(_ fresh: Bool) { lock.withLock { flags.append(fresh) } }
            var all: [Bool] { lock.withLock { flags } }
        }
        let recorder = Recorder()
        let enrichment = service(db) { _, fresh in recorder.record(fresh) }
        try await enrichment.enrich("SSIS-001")
        try await enrichment.refreshMetadata("SSIS-001", fresh: true)
        #expect(recorder.all == [false, true])
    }

    @Test func refreshAllStatsBatchesFanzaWorks() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        try await importShell("MIDV-001", db)
        let enrichment = service(db)
        try await enrichment.enrich("SSIS-001")
        try await enrichment.enrich("MIDV-001")
        try await db.writer.write { try $0.execute(sql: "UPDATE works SET wishlist_count = 1") }

        let result = await enrichment.refreshAllStats { _, _ in }
        #expect(result == .init(total: 2, updated: 2, failed: 0))
        #expect(try await work("SSIS-001", db).wishlistCount == 13450)
        #expect(try await work("MIDV-001", db).wishlistCount == 13450)
    }

    @Test func refreshOutdatedResumesOnlyRemainingWorks() async throws {
        let db = try AppDatabase.inMemory()
        try await importShell("SSIS-001", db)
        try await importShell("MIDV-001", db)
        let enrichment = service(db)
        try await enrichment.enrich("SSIS-001")
        try await enrichment.enrich("MIDV-001")
        #expect(try db.markForMetadataRefresh(catalog: .fanza) == 2)

        // Simulate one work completing before pause/restart.
        try await enrichment.refreshMetadata("MIDV-001")
        let remaining = try await db.reader.read { try LibraryUpdate.outdatedWorkIds($0, catalog: .fanza) }
        #expect(remaining == ["SSIS-001"])

        let result = await enrichment.refreshOutdated(of: .fanza) { _, _, _ in }
        #expect(result == .init(updated: 1, failedIds: [], cancelled: false))
        #expect(try await db.reader.read { try LibraryUpdate.outdatedWorkIds($0, catalog: .fanza) }.isEmpty)
    }

    @Test func descriptionTextBecomesHTML() throws {
        let html = MetadataEnrichment.html("一行目 & <二>\n二行目")
        #expect(html == "一行目 &amp; &lt;二&gt;<br>二行目")
        #expect(try WorkDescription.parse(html!) == [.text([.paragraph("一行目 & <二>\n二行目")])])
        #expect(MetadataEnrichment.html("") == nil)
    }
}
