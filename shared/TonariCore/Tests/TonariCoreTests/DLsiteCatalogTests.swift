import Foundation
import Testing
@testable import TonariCore

struct DLsiteServerTests {
    @Test func decodesWorks() async throws {
        let server = ServerSamples.server([
            "/v1/dlsite/works/RJ01560714?fresh=1": ("dlsite/work-RJ01560714.json", 200),
            "/v1/dlsite/works/RJ01565334": ("dlsite/work-RJ01565334.json", 200),
        ])
        let work = try await server.dlsiteWork("RJ01560714", fresh: true)
        #expect(work.originalProductId == nil)
        #expect(work.circleId == "RG60242" && work.workType == "SOU")
        #expect(work.releaseDay == Calendar.current.date(from: DateComponents(year: 2026, month: 2, day: 9)))
        #expect(work.genres.contains(Work.Genre(id: "068", name: "淫语")))
        #expect(work.sampleImageUrls.count == 5 && work.descriptionImageUrls.count == 4)
        let items = try WorkDescription.parse(work.descriptionHtml!)
        #expect(WorkDescription.imageURLs(items) == work.descriptionImageUrls)
        #expect(items.first == .text([.heading("text 7")]))
        #expect(try await server.dlsiteWork("RJ01565334").originalProductId == "RJ01560714")
    }

    @Test func decodesStats() async throws {
        let server = TonariServer(baseURL: URL(string: "https://tonari.test")!, token: "t") { request in
            #expect(request.url!.path() == "/v1/dlsite/stats/batch")
            #expect(try JSONDecoder().decode([String: [String]].self, from: request.httpBody!) == ["productIds": ["RJ01560714", "RJ00000001"]])
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try ServerSamples.data("dlsite/stats-batch.json"), response)
        }
        let stats = try await server.dlsiteStats(["RJ01560714", "RJ00000001"])
        #expect(stats == [DLsiteStats(
            productId: "RJ01560714", dlCount: 4080, wishlistCount: 5411, rateAverage: 4.83, rateCount: 240, reviewCount: 1,
            price: 990, officialPrice: 1650, discountRate: 40, rankDay: 2, rankWeek: 16, rankMonth: 43
        )])
    }

    @Test func decodesSamples() async throws {
        let server = ServerSamples.server([
            "/v1/dlsite/works/RJ01565334/sample": ("dlsite/sample-RJ01565334.json", 200),
            "/v1/dlsite/works/RJ328940/sample": ("dlsite/sample-RJ328940.json", 200),
        ])
        let audio = try await server.dlsiteSample("RJ01565334")
        #expect(!audio.tracks.isEmpty && audio.videos.isEmpty)
        #expect(audio.tracks[0].playtime == "02:06")
        let video = try await server.dlsiteSample("RJ328940")
        #expect(video.tracks.isEmpty && video.videos.count == 1 && video.videos[0].poster != nil)
    }

    @Test func decodesLists() async throws {
        let server = ServerSamples.server([
            "/v1/dlsite/ranking?floor=maniax&page=1&term=day": ("dlsite/ranking-day.json", 200),
            "/v1/dlsite/new?floor=home&page=1": ("dlsite/new.json", 200),
            "/v1/dlsite/sale?floor=maniax&page=2": ("dlsite/sale.json", 200),
            "/v1/dlsite/search?floor=maniax&page=1&q=ASMR&sort=sales": ("dlsite/search.json", 200),
        ])
        let ranking = try await server.dlsiteList(.ranking(.day), floor: .maniax, page: 1)
        #expect(ranking.items.map(\.title) == ["work 1", "work 2", "work 3"])
        #expect(ranking.items[0].coverUrl.lastPathComponent == "RJ01735542_img_main.jpg")
        #expect(ranking.items[0].price == 1584 && ranking.items[0].discountRate == 20)
        #expect(try await server.dlsiteList(.newReleases, floor: .home, page: 1).total == 9509)
        #expect(try await server.dlsiteList(.onSale, floor: .maniax, page: 2).items.allSatisfy { $0.discountRate != nil })
        #expect(try await server.dlsiteList(.search("ASMR", .sales), floor: .maniax, page: 1).items[0].discountRate == nil)
    }

    /// Names hold spaces, "&" and "+", which must reach the server intact.
    @Test func queriesKeepTheirCharacters() async throws {
        let server = ServerSamples.server([
            "/v1/dlsite/search?circle=A%26B%20%2B&floor=maniax&page=1": ("dlsite/search.json", 200),
            "/v1/dlsite/search?floor=maniax&page=1&series=SRI1&sort=newest": ("dlsite/search.json", 200),
        ])
        _ = try await server.dlsiteList(.circle("A&B +"), floor: .maniax, page: 1)
        _ = try await server.dlsiteList(.series(id: "SRI1", name: "x"), floor: .maniax, page: 1)
    }

    @Test func sortingKeepsTheListButChangesTheOrder() {
        #expect(CatalogQuery.all(.popular).sorted(.cheapest) == .all(.cheapest))
        #expect(CatalogQuery.search("x", .popular).sorted(.rating).sort == .rating)
        #expect(CatalogQuery.newReleases.sorted(.rating) == .newReleases)
    }
}
