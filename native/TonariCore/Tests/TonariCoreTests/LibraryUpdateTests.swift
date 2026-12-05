import Foundation
import Testing
@testable import TonariCore

struct LibraryUpdateTests {
    let database = try! AppDatabase.inMemory()
    let defaults = UserDefaults(suiteName: "LibraryUpdateTests.\(UUID().uuidString)")!
    let documents = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let day: TimeInterval = 24 * 3600

    private func events() throws -> [AppEvent] {
        try database.reader.read(AppEvents.all)
    }

    private func insertScrapedWork(_ id: String, scrapedAt: Date, metadataVersion: Int) throws {
        var work = Fixtures.work(id)
        work.scrapedAt = scrapedAt
        work.metadataVersion = metadataVersion
        work.mainImageLocalPath = "images/\(id)/main.jpg"
        try database.writer.write { try work.insert($0) }
    }

    @Test func statsReminderSkipsEmptyLibraryAndWaitsFifteenDays() throws {
        let now = Date(timeIntervalSince1970: 100 * day)
        try database.remindStatsRefreshIfDue(defaults: defaults, now: now)
        #expect(try events().isEmpty)

        // Newly scraped library waits 15 days from its first scraped work.
        try insertScrapedWork("RJ01000001", scrapedAt: Date(timeIntervalSince1970: 95 * day), metadataVersion: 1)
        try database.remindStatsRefreshIfDue(defaults: defaults, now: now)
        #expect(try events().isEmpty)

        try database.remindStatsRefreshIfDue(defaults: defaults, now: Date(timeIntervalSince1970: 110 * day))
        let first = try #require(try events().first)
        #expect(first.title == "可以更新作品统计数据" && first.actionKey == "libraryUpdate" && first.severity == "info")

        // Ignored reminder returns 15 days later.
        try database.markEventsRead()
        try database.remindStatsRefreshIfDue(defaults: defaults, now: Date(timeIntervalSince1970: 124 * day))
        #expect(try database.reader.read(AppEvents.unreadCount) == 0)
        try database.remindStatsRefreshIfDue(defaults: defaults, now: Date(timeIntervalSince1970: 125 * day))
        #expect(try database.reader.read(AppEvents.unreadCount) == 1)

        // Refreshing stats resets the clock and switches wording.
        defaults.set(126 * day, forKey: LibraryUpdate.statsRefreshedKey)
        try database.markEventsRead()
        try database.remindStatsRefreshIfDue(defaults: defaults, now: Date(timeIntervalSince1970: 140 * day))
        #expect(try database.reader.read(AppEvents.unreadCount) == 0)
        try database.remindStatsRefreshIfDue(defaults: defaults, now: Date(timeIntervalSince1970: 141 * day))
        #expect(try events().first?.title == "已超过 15 天没有更新统计数据")
    }

    @Test func metadataUpgradeNotifiesOncePerParserVersion() throws {
        try insertScrapedWork("RJ01000001", scrapedAt: .now, metadataVersion: 0)
        try insertScrapedWork("SSIS-001", scrapedAt: .now, metadataVersion: 0)

        try database.notifyMetadataUpgradeIfNeeded(defaults: defaults)
        let first = try #require(try events().first)
        #expect(first.title == "资料解析规则已更新" && first.actionKey == "libraryUpdate")
        #expect(first.detail.contains("DLsite 1 部") && first.detail.contains("FANZA 1 部"))

        // Second launch for the same parser version does not repeat.
        try database.markEventsRead()
        try database.notifyMetadataUpgradeIfNeeded(defaults: defaults)
        #expect(try database.reader.read(AppEvents.unreadCount) == 0)
    }

    @Test func manualFullRefreshAfterBaselineDoesNotTriggerFalseUpgradePrompt() throws {
        try insertScrapedWork("RJ01000001", scrapedAt: .now, metadataVersion: 1)
        try database.notifyMetadataUpgradeIfNeeded(defaults: defaults)
        #expect(try events().isEmpty)

        // User starts a manual full refresh and pauses mid-way: no bogus "parser upgraded" alert next launch.
        #expect(try database.markForMetadataRefresh(catalog: .dlsite) == 1)
        try database.notifyMetadataUpgradeIfNeeded(defaults: defaults)
        #expect(try events().isEmpty)
    }

    @Test func countsAndMarkMetadataUpToDate() throws {
        try FileManager.default.createDirectory(at: documents.appending(path: "images/RJ01000001"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: documents.appending(path: "images/RJ01000001/main.jpg"))
        try insertScrapedWork("RJ01000001", scrapedAt: .now, metadataVersion: 0)
        try database.writer.write { try Work.shell("SSIS-001", folderPath: "/x", folderId: nil, at: .now).insert($0) }

        let before = try database.reader.read { try LibraryUpdateCounts.fetch($0, documents: documents) }
        #expect(before == LibraryUpdateCounts(pendingDLsite: 0, pendingFanza: 1, outdatedDLsite: 1, outdatedFanza: 0, enrichedDLsite: 1, enrichedFanza: 0))

        try database.markMetadataUpToDate(["RJ01000001"])
        let after = try database.reader.read { try LibraryUpdateCounts.fetch($0, documents: documents) }
        #expect(after.outdatedTotal == 0)
    }
}
