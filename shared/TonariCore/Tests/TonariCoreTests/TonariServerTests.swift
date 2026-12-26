import Foundation
import Testing
@testable import TonariCore

/// The server's own response samples, which its golden tests produce byte
/// for byte; decoding them keeps the app and the server agreeing on shape.
enum ServerSamples {
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "server/testdata/v1")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: root.appending(path: name))
    }

    /// A server answering from the samples: `routes` maps a request's path
    /// and query to a sample, with the HTTP status to send it with.
    static func server(_ routes: [String: (String, Int)]) -> TonariServer {
        TonariServer(baseURL: URL(string: "https://tonari.test")!, token: "t") { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
            let key = request.url!.path() + (request.url!.query().map { "?\($0)" } ?? "")
            let (name, status) = routes[key]!
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (try data(name), response)
        }
    }
}

struct TonariServerTests {
    @Test func decodesMatches() async throws {
        let server = ServerSamples.server([
            "/v1/fanza/match?number=MIDV-001": ("fanza/match-MIDV-001.json", 200),
            "/v1/fanza/match?number=ABP-001": ("fanza/match-ABP-001.json", 200),
        ])
        let midv = try await server.match("MIDV-001")
        #expect(midv.candidates.map(\.cid) == ["midv00001", "48midv00001", "48midv00001ai"])
        #expect(midv.candidates[0].number == "MIDV-001" && midv.candidates[2].number == "MIDV-001ai")
        #expect(midv.candidates[0].deliveryStartAt == ISO8601DateFormatter().date(from: "2021-11-12T01:00:00Z"))
        #expect(midv.candidates[1].actresses.count == 2)
        #expect(midv.others.isEmpty)
        let abp = try await server.match("ABP-001")
        #expect(abp.candidates.isEmpty && abp.others.map(\.number) == ["MABP-001", "SDABP-001"])
    }

    @Test func decodesWork() async throws {
        let server = ServerSamples.server([
            "/v1/fanza/works/ssis00001": ("fanza/work-ssis00001.json", 200),
            "/v1/fanza/works/ssis00001?fresh=1": ("fanza/work-ssis00001.json", 200),
        ])
        let work = try await server.work("ssis00001")
        #expect(work.number == "SSIS-001")
        #expect(work.contentType == "2d")
        #expect(work.releaseStatus == nil)
        #expect(work.exclusive)
        #expect(work.durationSeconds == 8826)
        #expect(work.actresses.count == 2)
        #expect(work.directors.count == 1)
        #expect(work.series == nil)
        #expect(work.maker?.id == "3152")
        #expect(work.label?.id == "3474")
        #expect(work.genres.count == 8)
        #expect(work.relatedTags.count == 16)
        #expect(work.coverUrl.hasSuffix("ssis00001pl.jpg"))
        #expect(work.sampleImages.count == 10)
        #expect(work.hasSampleMovie)
        #expect(work.rankWeek == nil)
        #expect(work.wishlistCount == 13450)
        #expect(work.rating.distribution == [0, 1, 5, 5, 12])
        #expect(work.releasedAt == ISO8601DateFormatter().date(from: "2021-02-18T15:00:00Z"))
        #expect(try await server.work("ssis00001", fresh: true).cid == "ssis00001")
    }

    @Test func decodesBatchStats() async throws {
        let server = TonariServer(baseURL: URL(string: "https://tonari.test")!, token: "t") { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url!.path() == "/v1/fanza/stats/batch")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = try JSONDecoder().decode([String: [String]].self, from: request.httpBody!)
            #expect(body == ["cids": ["ssis00001", "nope00000"]])
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try ServerSamples.data("fanza/stats-batch.json"), response)
        }
        let items = try await server.batchStats(["ssis00001", "nope00000"])
        #expect(items.count == 1)
        #expect(items[0].cid == "ssis00001")
        #expect(items[0].wishlistCount == 13450)
        #expect(items[0].rating == .init(average: 4.22, total: 23, withCommentTotal: 19, distribution: [0, 1, 5, 5, 12]))
    }

    @Test func decodesReviewsAndSample() async throws {
        let server = ServerSamples.server([
            "/v1/fanza/works/ssis00001/reviews?page=1&sort=newest": ("fanza/reviews-ssis00001.json", 200),
            "/v1/fanza/works/ssis00001/sample": ("fanza/sample-ssis00001.json", 200),
        ])
        let page = try await server.reviews("ssis00001", sort: .newest, page: 1)
        #expect(page.reviews.count == 10)
        #expect(page.hasMore)
        #expect(page.reviews[0].rating == 3)
        #expect(try await server.sampleURL("ssis00001").host() == "tencc3001.dmm.co.jp")
    }

    @Test func decodesLists() async throws {
        let server = ServerSamples.server([
            "/v1/fanza/ranking?page=1&term=daily": ("fanza/ranking-daily.json", 200),
            "/v1/fanza/new?page=1": ("fanza/new.json", 200),
            "/v1/fanza/sale?page=2": ("fanza/sale.json", 200),
            "/v1/fanza/search?page=1&q=4K&sort=newest": ("fanza/search-4K.json", 200),
            "/v1/fanza/actresses/1006229/works?page=1": ("fanza/actress-works.json", 200),
        ])
        let ranking = try await server.list(.ranking(.daily), page: 1)
        #expect(ranking.items.map(\.rank) == (1...20).map { $0 })
        #expect(ranking.items[0].number == "SNOS-540")
        #expect(ranking.items[0].frontCoverUrl.hasSuffix("snos00540ps.jpg"))
        #expect(ranking.items.contains { $0.number == nil })
        #expect(ranking.items.filter { $0.contentType == "vr" }.count == 2)
        // The app saves pages with the default coders.
        let saved = try JSONDecoder().decode(FanzaListPage.self, from: JSONEncoder().encode(ranking))
        #expect(saved.items == ranking.items && saved.hasMore == ranking.hasMore && saved.total == ranking.total)
        #expect(ranking.hasMore && ranking.total == nil)

        let new = try await server.list(.newReleases, page: 1)
        #expect(new.items.allSatisfy { $0.releaseStatus != "preOrder" && $0.rank == nil })

        let sale = try await server.list(.sale, page: 2)
        #expect(sale.items.allSatisfy { $0.price!.saleEndsAt != nil && $0.price!.effective < $0.price!.regular })

        let search = try await server.list(.search("4K", .newest), page: 1)
        #expect(search.total == 31889)
        #expect(search.items[0].releaseStatus == "preOrder" && search.items[0].rating.total == 0)

        let actress = try await server.list(.actress(id: "1006229"), page: 1)
        #expect(actress.total == 165 && actress.hasMore)
        #expect(actress.items[0].rating == .init(average: 4.67, total: 3))
        #expect(actress.items.map(\.deliveryStartAt) == actress.items.map(\.deliveryStartAt).sorted(by: >))
    }

    @Test func mapsErrors() async throws {
        let server = ServerSamples.server([
            "/v1/fanza/match?number=x": ("errors/bad-request.json", 400),
            "/v1/fanza/works/none": ("errors/not-found.json", 404),
            "/v1/fanza/works/locked": ("errors/unauthorized.json", 401),
            "/v1/fanza/works/proxy": ("fanza/sample-ssis00001.json", 502),
        ])
        await #expect(throws: TonariServer.Failure.badRequest("number must look like SSIS-001")) { try await server.match("x") }
        await #expect(throws: TonariServer.Failure.notFound) { try await server.work("none") }
        await #expect(throws: TonariServer.Failure.unauthorized) { try await server.work("locked") }
        await #expect(throws: TonariServer.Failure.status(502)) { try await server.work("proxy") }
    }

    @Test func needsAddressAndToken() throws {
        let defaults = UserDefaults(suiteName: "server-test-\(UUID().uuidString)")!
        let keychain = KeychainStore(service: "server-test-\(UUID().uuidString)")
        #expect(throws: TonariServer.Failure.notConfigured) { try TonariServer.configured(keychain: keychain, defaults: defaults) }
        defaults.set("https://tonari.test", forKey: TonariServer.urlKey)
        #expect(throws: TonariServer.Failure.notConfigured) { try TonariServer.configured(keychain: keychain, defaults: defaults) }
        try keychain.set("t", for: TonariServer.tokenKey)
        defer { try? keychain.remove(TonariServer.tokenKey) }
        #expect(try TonariServer.configured(keychain: keychain, defaults: defaults).baseURL.host() == "tonari.test")
    }
}

struct CatalogTests {
    @Test func tellsFanzaVariantsFromTheNumberItself() {
        #expect(FanzaNumber.isExact("SSIS-001", of: "SSIS-001"))
        #expect(FanzaNumber.isExact("START-0190", of: "START-190"))
        #expect(!FanzaNumber.isExact("START-023-V", of: "START-023"))
        #expect(!FanzaNumber.isExact("MIDV-001ai", of: "MIDV-001"))
        #expect(!FanzaNumber.isExact("SDABP-001", of: "ABP-001"))
    }

    @Test func readsFanzaNumbers() {
        #expect(FanzaNumber.extract("SSIS-001") == "SSIS-001")
        #expect(FanzaNumber.extract("ssis-001 中文字幕") == "SSIS-001")
        #expect(FanzaNumber.extract("hhd800.com@SSIS-001") == "SSIS-001")
        #expect(FanzaNumber.extract("[FHD]start-190-C") == "START-190")
        #expect(FanzaNumber.extract("3dsvr-0001") == "3DSVR-0001")
        #expect(FanzaNumber.extract("300MIUM-001") == "300MIUM-001")
        #expect(FanzaNumber.extract("MIDV-00123") == "MIDV-00123")
        #expect(FanzaNumber.extract("SSIS-001ch") == nil)
        #expect(FanzaNumber.extract("ABCDEFGH-001") == nil)
        #expect(FanzaNumber.extract("SSIS-001234") == nil)
        #expect(FanzaNumber.extract("SSIS001") == nil)
        #expect(FanzaNumber.extract("RJ01234567") == nil)
    }

    @Test func tellsCatalogById() {
        #expect(Catalog.of("RJ01234567") == .dlsite)
        #expect(Catalog.of("SSIS-001") == .fanza)
        #expect(Catalog.of("300MIUM-001") == .fanza)
        #expect(Catalog.dlsite.extractId("合集 RJ01234567 SSIS-001") == "RJ01234567")
        #expect(Catalog.fanza.extractId("合集 RJ01234567 SSIS-001") == "SSIS-001")
    }
}
