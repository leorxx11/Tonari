import Foundation
import GRDB
import Testing
@testable import TonariCore

struct HomeQueriesTests {
    let database = try! AppDatabase.inMemory()
    let now = Fixtures.date

    private func work(_ id: String, played daysAgo: Int? = nil, added: Int = 0, actors: [String] = [], tags: [String] = []) -> Work {
        var work = Fixtures.work(id)
        work.lastPlayedAt = daysAgo.map { now.addingTimeInterval(-Double($0) * 86_400) }
        work.localImportedAt = now.addingTimeInterval(Double(added))
        work.voiceActors = actors
        work.genresJson = tags.map { Work.Genre(id: nil, name: $0) }
        return work
    }

    private func log(_ workId: String, daysAgo: Int, ms: Int) -> ListenLog {
        ListenLog(day: PlaybackStore.dayKey(now.addingTimeInterval(-Double(daysAgo) * 86_400)), workId: workId, listenedMs: ms)
    }

    @Test func forgottenSkipsRecentAndNeverPlayed() throws {
        try database.writer.write { db in
            try work("RJ1", played: 40).insert(db)
            try work("RJ2", played: 90).insert(db)
            try work("RJ3", played: 3).insert(db)
            try work("RJ4").insert(db)
        }
        let ids = try database.reader.read { try HomeQueries.forgotten(now: now, $0) }.map(\.productId)
        #expect(ids == ["RJ2", "RJ1"])
    }

    private func video(_ workId: String, pickcode: String) -> WorkFile {
        WorkFile(id: "\(workId)|1.mp4", workId: workId, filePath: pickcode, relativePath: "1.mp4", fileName: "1.mp4",
                 fileKind: "video", fileSizeBytes: 1, createdAt: now, updatedAt: now)
    }

    /// Audio or video makes a work playable; one whose video was watched on
    /// 115 before it was imported has been played.
    @Test func unplayedOldestFirstAndOnlyPlayableOnes() throws {
        try database.writer.write { db in
            try work("RJ1", added: 20).insert(db)
            try work("RJ2", added: 10).insert(db)
            try work("RJ3", played: 3).insert(db)
            try work("RJ4").insert(db)
            var removed = work("RJ5")
            removed.isRemoved = true
            try removed.insert(db)
            try work("SSIS-001", added: 15).insert(db)
            try work("SSIS-002", added: 16).insert(db)
            try video("SSIS-001", pickcode: "pc1").insert(db)
            try video("SSIS-002", pickcode: "pc2").insert(db)
            for workId in ["RJ1", "RJ2", "RJ3", "RJ5"] {
                try Track(
                    id: "\(workId)|01.wav", workId: workId, filePath: "/\(workId)/01.wav", relativePath: "01.wav", fileName: "01.wav",
                    fileFormat: "wav", fileSizeBytes: 1, durationMs: 1000, sampleRate: nil, bitRate: nil, categoryHint: nil,
                    userCategory: nil, parentDirName: "", trackNumber: nil, title: "01", alternateQualityPathsJson: [:],
                    lastPositionMs: 0, playCount: 0, createdAt: now, updatedAt: now, titleZh: nil
                ).insert(db)
            }
        }
        let unplayed = { try database.reader.read { try HomeQueries.unplayed($0) }.map(\.productId) }
        #expect(try unplayed() == ["RJ2", "SSIS-001", "SSIS-002", "RJ1"])

        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO play_history_entries (id, kind, title, path, played_at) VALUES ('p115:pc2', 'video', '1', 'pc2', 1)
                """)
        }
        #expect(try unplayed() == ["RJ2", "SSIS-001", "RJ1"])
    }

    @Test func recentlyAddedNewestFirst() throws {
        try database.writer.write { db in
            try work("RJ1", added: 10).insert(db)
            try work("RJ2", added: 30).insert(db)
            try work("RJ3", added: 20).insert(db)
        }
        let ids = try database.reader.read { try HomeQueries.recentlyAdded(limit: 2, $0) }.map(\.productId)
        #expect(ids == ["RJ2", "RJ3"])
    }

    @Test func rankingUsesRecentListening() throws {
        try database.writer.write { db in
            try work("RJ1", actors: ["A", "B"], tags: ["囁き", "耳かき"]).insert(db)
            try work("RJ2", actors: ["B"], tags: ["耳かき"]).insert(db)
            try work("RJ3", actors: ["C"], tags: ["癒し", "耳かき"]).insert(db)
            try log("RJ1", daysAgo: 1, ms: 1000).insert(db)
            try log("RJ2", daysAgo: 2, ms: 500).insert(db)
            try log("RJ3", daysAgo: 60, ms: 9000).insert(db)
        }
        let actors = try database.reader.read { try HomeQueries.topVoiceActors(limit: 8, now: now, $0) }
        #expect(actors == ["B", "A"])
        let tags = try database.reader.read { try HomeQueries.tags(now: now, $0) }
        #expect(tags.map(\.name) == ["耳かき", "囁き", "癒し"])
        #expect(tags[0].count == 3 && tags[0].listenedMs == 1500)
    }

    @Test func actressesRankApartFromVoiceActors() throws {
        let detail = { (names: [String]) in
            FanzaDetail(
                number: "", releaseStatus: nil, exclusive: false, contentType: "2d", deliveryStartAt: now, durationSeconds: 1, label: nil,
                directors: [], relatedTags: [], actresses: names.map { FanzaActress(id: $0, name: $0, ruby: "", imageUrl: "") },
                ratingDistribution: [], hasSampleMovie: false
            )
        }
        var first = work("SSIS-001", actors: ["女优A", "女优B"])
        first.fanzaDetail = detail(["女优A", "女优B"])
        var second = work("SSIS-002", actors: ["女优B"])
        second.fanzaDetail = detail(["女优B"])
        try database.writer.write { db in
            try work("RJ1", actors: ["声优A"]).insert(db)
            try first.insert(db)
            try second.insert(db)
            for log in [log("RJ1", daysAgo: 1, ms: 10), log("SSIS-001", daysAgo: 1, ms: 1000), log("SSIS-002", daysAgo: 2, ms: 500)] {
                try log.insert(db)
            }
        }
        let (voiceActors, actresses) = try database.reader.read { db in
            (try HomeQueries.topVoiceActors(limit: 8, now: now, db), try HomeQueries.topActresses(limit: 8, now: now, db))
        }
        #expect(voiceActors == ["声优A"])
        #expect(actresses.map(\.name) == ["女优B", "女优A"])
        let named = try database.reader.read { db in try ["女优A", "声优A"].map { try WorkQueries.actress(named: $0, db)?.id } }
        #expect(named == ["女优A", nil])
    }

    @Test func randomNeedsEveryTag() throws {
        try database.writer.write { db in
            try work("RJ1", tags: ["囁き", "耳かき"]).insert(db)
            try work("RJ2", tags: ["耳かき"]).insert(db)
        }
        for _ in 0..<5 {
            #expect(try database.reader.read { try HomeQueries.random(tagged: ["囁き", "耳かき"], $0) }?.productId == "RJ1")
        }
        #expect(try database.reader.read { try HomeQueries.random(tagged: ["方言"], $0) } == nil)
    }

    @Test func randomWithAudioSkipsWorksWithoutTracksAndRemovedOnes() throws {
        try database.writer.write { db in
            var removed = work("RJ1")
            removed.isRemoved = true
            try removed.insert(db)
            try work("RJ2").insert(db)
            try work("RJ3").insert(db)
            for workId in ["RJ1", "RJ3"] {
                try Track(
                    id: "\(workId)|01.wav", workId: workId, filePath: "/\(workId)/01.wav", relativePath: "01.wav", fileName: "01.wav",
                    fileFormat: "wav", fileSizeBytes: 1, durationMs: 1000, sampleRate: nil, bitRate: nil, categoryHint: nil,
                    userCategory: nil, parentDirName: "", trackNumber: nil, title: "01", alternateQualityPathsJson: [:],
                    lastPositionMs: 0, playCount: 0, createdAt: now, updatedAt: now, titleZh: nil
                ).insert(db)
            }
        }
        for _ in 0..<5 {
            #expect(try database.reader.read { try WorkQueries.randomWithAudio($0) }?.productId == "RJ3")
        }
    }

    @Test func continueListeningSkipsRemovedWorks() throws {
        try database.writer.write { db in
            var removed = work("RJ1")
            removed.isRemoved = true
            try removed.insert(db)
            try work("RJ2").insert(db)
            for (id, minutes) in [("RJ1", 1), ("RJ2", 5)] {
                try PlayHistoryEntry(
                    id: "work:\(id)", kind: "work", title: id, workId: id, sourceKind: nil, sourceId: nil, sourceName: nil,
                    path: nil, fileName: nil, pickcode: nil, size: nil, positionMs: 0, durationMs: nil,
                    playedAt: now.addingTimeInterval(-Double(minutes) * 60)
                ).insert(db)
            }
        }
        #expect(try database.reader.read { try HomeQueries.continueListening(limit: 2, $0) }.map(\.work.productId) == ["RJ2"])
    }

    @Test func resumeOffersWhicheverCameLast() throws {
        func video(_ id: String, minutesAgo: Double, positionMs: Int) -> PlayHistoryEntry {
            PlayHistoryEntry(
                id: "p115:\(id)", kind: "video", title: id, workId: nil, sourceKind: "p115", sourceId: "p115", sourceName: "115 网盘",
                path: id, fileName: "\(id).mp4", pickcode: id, size: nil, positionMs: positionMs, durationMs: 600_000,
                playedAt: now.addingTimeInterval(-minutesAgo * 60)
            )
        }
        try database.writer.write { db in
            try work("RJ1").insert(db)
            try PlayHistoryEntry(
                id: "work:RJ1", kind: "work", title: "RJ1", workId: "RJ1", sourceKind: nil, sourceId: nil, sourceName: nil,
                path: nil, fileName: nil, pickcode: nil, size: nil, positionMs: 0, durationMs: nil,
                playedAt: now.addingTimeInterval(-5 * 60)
            ).insert(db)
            // Watched to the end, so there's nothing to pick up.
            try video("done", minutesAgo: 1, positionMs: 600_000).insert(db)
        }
        guard case .work(let work) = try database.reader.read(HomeQueries.resume) else { Issue.record("expected the work"); return }
        #expect(work.work.productId == "RJ1")

        try database.writer.write { try video("half", minutesAgo: 2, positionMs: 60_000).insert($0) }
        guard case .video(let progress) = try database.reader.read(HomeQueries.resume) else { Issue.record("expected the video"); return }
        #expect(progress.video.pickcode == "half")

        try database.writer.write { try video("older", minutesAgo: 9, positionMs: 60_000).insert($0) }
        func ids(limit: Int) throws -> [String] {
            try database.reader.read { try HomeQueries.resumes(limit: limit, $0) }.map {
                switch $0 {
                case .work(let work): work.work.productId
                case .video(let progress): progress.video.pickcode!
                }
            }
        }
        #expect(try ids(limit: 5) == ["half", "RJ1", "older"])
        #expect(try ids(limit: 2) == ["half", "RJ1"])
    }
}
