import Foundation
import GRDB
import Testing
@testable import TonariCore

struct PlaybackModeTests {
    @Test func sequenceStopsAtTheEnd() {
        var rng = SystemRandomNumberGenerator()
        #expect(PlaybackMode.sequence.indexAfterCompletion(current: 0, count: 3, using: &rng) == 1)
        #expect(PlaybackMode.sequence.indexAfterCompletion(current: 2, count: 3, using: &rng) == nil)
        #expect(PlaybackMode.loopAll.indexAfterCompletion(current: 2, count: 3, using: &rng) == 0)
        #expect(PlaybackMode.loopOne.indexAfterCompletion(current: 1, count: 3, using: &rng) == 1)
    }

    @Test func shuffleNeverRepeatsTheCurrentTrack() {
        for current in 0..<4 {
            for _ in 0..<50 {
                var rng = SystemRandomNumberGenerator()
                let next = PlaybackMode.shuffle.indexAfterCompletion(current: current, count: 4, using: &rng)!
                #expect(next != current && (0..<4).contains(next))
            }
        }
        var rng = SystemRandomNumberGenerator()
        #expect(PlaybackMode.shuffle.indexAfterCompletion(current: 0, count: 1, using: &rng) == 0)
    }

    @Test func modesCycleInTheFlutterOrder() {
        #expect(PlaybackMode.allCases.map(\.next) == [.loopAll, .loopOne, .shuffle, .sequence])
        #expect(PlaybackMode(rawValue: "loopOne") == .loopOne)
    }
}

struct PlaybackStoreTests {
    private func database() throws -> (AppDatabase, PlaybackStore) {
        let database = try AppDatabase.inMemory()
        try database.writer.write { db in
            try Fixtures.work("RJ01000001").insert(db)
            for (id, path) in [("t2", "/music/RJ01000001/02.mp3"), ("t1", "/music/RJ01000001/01.mp3")] {
                try Track(
                    id: id, workId: "RJ01000001", filePath: path, relativePath: String(path.split(separator: "/").last!),
                    fileName: String(path.split(separator: "/").last!), fileFormat: "mp3", fileSizeBytes: 1, durationMs: 0,
                    sampleRate: nil, bitRate: nil, categoryHint: nil, userCategory: nil, parentDirName: "RJ01000001",
                    trackNumber: nil, title: id, alternateQualityPathsJson: [:], lastPositionMs: 0, playCount: 0,
                    createdAt: Fixtures.date, updatedAt: Fixtures.date, titleZh: nil
                ).insert(db)
            }
        }
        return (database, PlaybackStore(database: database))
    }

    @Test func restoresTheLastPlayedTrackInPlaybackOrder() throws {
        let (database, store) = try database()
        #expect(try store.lastPlayed() == nil)
        let queue = try store.queue(for: "RJ01000001", folder: [])
        #expect(queue.tracks.map(\.id) == ["t1", "t2"])
        try store.trackStarted(queue.tracks[1], of: queue.work, at: Fixtures.date)
        try store.savePosition(42_000, of: queue.tracks[1], in: queue.work, at: Fixtures.date)
        guard case .work(let restored, let index) = try store.lastPlayed() else { Issue.record("no work restored"); return }
        #expect(index == 1)
        #expect(restored.tracks[1].lastPositionMs == 42_000)
        let history = try database.reader.read { try PlayHistoryEntry.fetchAll($0) }
        #expect(history.map(\.id) == ["work:RJ01000001"])
    }

    @Test func accumulatesListeningPerDayAndWork() throws {
        let (database, store) = try database()
        try store.addListening(5_000, to: "RJ01000001", at: Fixtures.date)
        try store.addListening(4_000, to: "RJ01000001", at: Fixtures.date)
        let logs = try database.reader.read { try ListenLog.fetchAll($0) }
        #expect(logs.map(\.listenedMs) == [9_000])
        #expect(logs[0].day == PlaybackStore.dayKey(Fixtures.date))
    }

    @Test func keysRemoteFilesByPickcode() throws {
        let (database, store) = try database()
        let entry = RemoteEntry(id: "1", path: "1", name: "01 本編.mp3", kind: .audio, size: 10, pickcode: "abc", sourceId: P115Client.sourceId)
        try store.recordFile(entry, sourceName: "115 网盘")
        try store.recordFile(entry, sourceName: "115 网盘")
        let rows = try database.reader.read { try PlayHistoryEntry.fetchAll($0) }
        #expect(rows.map(\.id) == ["p115:abc"])
        #expect(rows[0].title == "01 本編" && rows[0].kind == "audio" && rows[0].sourceKind == "p115")
    }

    @Test func restoresAFilePlayedAfterAWork() throws {
        let (_, store) = try database()
        let queue = try store.queue(for: "RJ01000001", folder: [])
        try store.trackStarted(queue.tracks[0], of: queue.work, at: Fixtures.date)
        let entry = RemoteEntry(id: "9", path: "9", name: "a.mp3", kind: .audio, size: 10, pickcode: "pc", sourceId: P115Client.sourceId)
        try store.recordFile(entry, sourceName: "115 网盘", at: Fixtures.date.addingTimeInterval(1))
        try store.saveFilePosition(7_000, durationMs: 60_000, of: entry, at: Fixtures.date.addingTimeInterval(2))
        guard case .file(let file, let sourceName, let positionMs, let durationMs) = try store.lastPlayed() else {
            Issue.record("no file restored")
            return
        }
        #expect(file.pickcode == "pc" && file.name == "a.mp3" && sourceName == "115 网盘")
        #expect(positionMs == 7_000 && durationMs == 60_000)
    }

    @Test func videosResumeWhereTheyWereLeftUnlessFinished() throws {
        let (database, store) = try database()
        let entry = RemoteEntry(id: "v", path: "v", name: "第4章.mkv", kind: .video, size: 10, pickcode: "vpc", sourceId: P115Client.sourceId)
        let video = PlayableVideo(remote: entry, sourceName: "115 网盘")
        #expect(video.id == "p115:vpc")
        #expect(try store.videoResumeMs(video) == 0)
        try store.recordVideo(video, at: Fixtures.date)
        try store.saveVideoPosition(600_000, durationMs: 2_000_000, of: video)
        try store.recordVideo(video, at: Fixtures.date.addingTimeInterval(60))
        #expect(try store.videoResumeMs(video) == 600_000)
        #expect(try store.continueWatching(limit: 5).map(\.video) == [video])
        #expect(try store.lastPlayed() == nil)
        #expect(try store.lastPlayedVideo()?.video == video)
        let row = try database.reader.read { try PlayHistoryEntry.fetchOne($0, key: "p115:vpc")! }
        #expect(row.remoteFile == nil)

        try store.saveVideoPosition(1_995_000, durationMs: 2_000_000, of: video)
        #expect(try store.videoResumeMs(video) == 0)
        #expect(try store.continueWatching(limit: 5).isEmpty)
    }

    @Test func workVideosShareIdsAndComeBackFromHistory() throws {
        let (_, store) = try database()
        let p115 = PlayableVideo(p115Pickcode: "vpc", fileName: "特典.mp4", size: 3)
        #expect(p115.id == "p115:vpc" && p115.isP115)
        let folder = ImportedFolder(id: "f1", displayName: "ASMR", bookmarkBase64: "", type: "local", serverId: nil,
                                    remotePath: "/x", catalog: .dlsite, createdAt: .now, updatedAt: .now)
        let video = PlayableVideo(folder: folder, filePath: "/x/RJ01000001/特典.mp4", fileName: "特典.mp4", size: 3)
        #expect(video.id == "folder:f1:/x/RJ01000001/特典.mp4" && video.isInFolder && !video.isP115)
        try store.recordVideo(video, at: Fixtures.date)
        #expect(try store.lastPlayedVideo()?.video == video)
    }

    @Test func playingAWorkVideoMarksTheWorkPlayed() throws {
        let (database, store) = try database()
        let folder = ImportedFolder(id: "f1", displayName: "AV", bookmarkBase64: "", type: "local", serverId: nil,
                                    remotePath: "/x", catalog: .fanza, createdAt: .now, updatedAt: .now)
        let file = WorkFile(id: "SSIS-001|ssis-001.mp4", workId: "SSIS-001", filePath: "/x/SSIS-001/ssis-001.mp4",
                            relativePath: "ssis-001.mp4", fileName: "ssis-001.mp4", fileKind: "video", fileSizeBytes: 3,
                            createdAt: .now, updatedAt: .now)
        try database.writer.write { db in
            try folder.insert(db)
            try Fixtures.work("SSIS-001").insert(db)
            try file.insert(db)
        }
        let video = try #require(PlayableVideo(file: file, source: folder))
        #expect(video.isInFolder)
        try store.recordVideo(video, at: Fixtures.date)
        #expect(try database.reader.read { try Work.fetchOne($0, key: "SSIS-001")!.lastPlayedAt } == Fixtures.date)
        let later = Fixtures.date.addingTimeInterval(600)
        try store.saveVideoPosition(600_000, durationMs: 2_000_000, of: video, at: later)
        #expect(try database.reader.read { try Work.fetchOne($0, key: "SSIS-001")!.lastPlayedAt } == later)
        #expect(PlayableVideo(file: file, source: nil) == nil)
    }

    /// A FANZA work's page opens with its whole jacket, a DLsite work's with
    /// its main image; a name or cover given to the video wins over either.
    @Test func aWorkVideoIsShownAsItsWork() throws {
        let (database, _) = try database()
        var single = Fixtures.work("SSIS-001")
        single.titleZh = "单文件"
        single.voiceActors = ["甲", "乙", "丙"]
        single.sampleImageLocalPaths = ["images/SSIS-001/smp1.jpg", "images/SSIS-001/smp2.jpg"]
        let parts = Fixtures.work("SSIS-002")
        var dlsite = Fixtures.work("RJ01000009")
        dlsite.mainImageLocalPath = "images/RJ01000009/main.jpg"
        var removed = Fixtures.work("SSIS-003")
        removed.isRemoved = true
        let files = [("SSIS-001", "pc1"), ("SSIS-002", "pc2"), ("SSIS-002", "pc3"), ("RJ01000009", "pc4"), ("SSIS-003", "pc5")].map { work, path in
            WorkFile(id: "\(work)|\(path).mp4", workId: work, filePath: path, relativePath: "\(path).mp4", fileName: "\(path).mp4",
                     fileKind: "video", fileSizeBytes: 3, createdAt: .now, updatedAt: .now)
        }
        try database.writer.write { db in
            for work in [single, parts, dlsite, removed] { try work.insert(db) }
            for file in files { try file.insert(db) }
        }
        let videos = (1...6).map { PlayableVideo(p115Pickcode: "pc\($0)", fileName: "pc\($0).mp4", size: 3) }
        try database.addVideo(videos[2])
        try database.renameVideo(videos[2].id, to: "下集")
        try database.setVideoCover(videos[2].id, path: "video_covers/pc3.png")
        let labels = try database.reader.read { try VideoQueries.labels(videos, $0) }
        let shown = videos.map { labels[$0.id]! }
        #expect(shown.map(\.title) == ["单文件", "作品 SSIS-002", "下集", "pc4", "pc5", "pc6"])
        #expect(shown.map(\.detail) == ["SSIS-001 · 甲、乙 等", "pc2", "pc3", "作品 RJ01000009", "115 网盘", "115 网盘"])
        #expect(shown.map(\.cover) == ["images/SSIS-001/smp1.jpg", nil, "video_covers/pc3.png", "images/RJ01000009/main.jpg", nil, nil])
        #expect(shown.map(\.workId) == ["SSIS-001", "SSIS-002", "SSIS-002", "RJ01000009", nil, nil])
    }

    /// Browsing 115 gives a file its id for a path, a work keeps the pickcode.
    @Test func aVideoBrowsedOn115IsShownAsTheWorkHoldingIt() throws {
        let (database, store) = try database()
        let entry = RemoteEntry(id: "359", path: "359", name: "jur-908.mkv", kind: .video, size: 3, pickcode: "vpc", sourceId: P115Client.sourceId)
        let video = PlayableVideo(remote: entry, sourceName: "115 网盘")
        try store.recordVideo(video, at: Fixtures.date)
        var work = Fixtures.work("JUR-908")
        work.sampleImageLocalPaths = ["images/JUR-908/smp1.jpg"]
        try database.writer.write { db in
            try work.insert(db)
            try WorkFile(id: "JUR-908|jur-908.mkv", workId: "JUR-908", filePath: "vpc", relativePath: "jur-908.mkv", fileName: "jur-908.mkv",
                         fileKind: "video", fileSizeBytes: 3, createdAt: .now, updatedAt: .now).insert(db)
        }
        let label = try #require(try database.reader.read { try VideoQueries.labels([video], $0) }[video.id])
        #expect(label.workId == "JUR-908" && label.cover == "images/JUR-908/smp1.jpg")
        #expect(try !database.reader.read { try HomeQueries.unplayed($0) }.map(\.productId).contains("JUR-908"))
        try store.recordVideo(video, at: Fixtures.date)
        #expect(try database.reader.read { try Work.fetchOne($0, key: "JUR-908")!.lastPlayedAt } == Fixtures.date)
    }

    /// The lock screen suggests works with audio only; Shortcuts offers both.
    @Test func recentWorksCountVideosUnlessAudioOnly() throws {
        let (database, store) = try database()
        try database.writer.write { db in
            try Fixtures.work("SSIS-001").insert(db)
            try WorkFile(id: "SSIS-001|1.mp4", workId: "SSIS-001", filePath: "pc1", relativePath: "1.mp4", fileName: "1.mp4",
                         fileKind: "video", fileSizeBytes: 3, createdAt: .now, updatedAt: .now).insert(db)
        }
        let queue = try store.queue(for: "RJ01000001", folder: [])
        try store.trackStarted(queue.tracks[0], of: queue.work, at: Fixtures.date)
        for (index, pickcode) in ["pc1", "loose"].enumerated() {
            let video = PlayableVideo(p115Pickcode: pickcode, fileName: "1.mp4", size: 3)
            try store.recordVideo(video, at: Fixtures.date.addingTimeInterval(Double(index) + 1))
        }
        let recent = { audioOnly in
            try database.reader.read { try CollectionQueries.recentlyPlayedWorks(audioOnly: audioOnly, limit: 1, $0) }.map(\.productId)
        }
        #expect(try recent(false) == ["SSIS-001"])
        #expect(try recent(true) == ["RJ01000001"])
    }

    /// A work's play picks up the video left midway, else starts the first
    /// by name; one watched to its end doesn't count as midway.
    @Test func aWorkPlaysTheVideoLeftMidwayElseTheFirst() throws {
        let (database, store) = try database()
        let folder = ImportedFolder(id: "f1", displayName: "AV", bookmarkBase64: "", type: "local", serverId: nil,
                                    remotePath: "/x", catalog: .fanza, createdAt: .now, updatedAt: .now)
        var work = Fixtures.work("SSIS-001")
        work.importedFolderId = "f1"
        let files = ["part2.mp4", "part10.mp4", "part1.mp4"].map { name in
            WorkFile(id: "SSIS-001|\(name)", workId: "SSIS-001", filePath: "/x/SSIS-001/\(name)", relativePath: name,
                     fileName: name, fileKind: "video", fileSizeBytes: 3, createdAt: .now, updatedAt: .now)
        }
        try database.writer.write { db in
            try folder.insert(db)
            try work.insert(db)
            for file in files { try file.insert(db) }
        }
        let target = { try database.reader.read { try VideoQueries.playTarget(of: "SSIS-001", $0)?.fileName } }
        #expect(try database.reader.read { try WorkQueries.videoWorkIds($0) } == ["SSIS-001"])
        #expect(try target() == "part1.mp4")

        let part10 = try #require(PlayableVideo(file: files[1], source: folder))
        try store.recordVideo(part10, at: Fixtures.date)
        try store.saveVideoPosition(60_000, durationMs: 600_000, of: part10, at: Fixtures.date)
        #expect(try target() == "part10.mp4")

        let part2 = try #require(PlayableVideo(file: files[0], source: folder))
        try store.recordVideo(part2, at: Fixtures.date.addingTimeInterval(60))
        try store.saveVideoPosition(595_000, durationMs: 600_000, of: part2, at: Fixtures.date.addingTimeInterval(60))
        #expect(try target() == "part1.mp4")
    }

    @Test func videoLibraryAddsRenamesGroupsAndRemoves() throws {
        let (database, _) = try database()
        let video = PlayableVideo(localPath: "videos/abc/clip.mp4", fileName: "clip.mp4", size: 5)
        #expect(video.id == "local:video_import:videos/abc/clip.mp4")
        try database.addVideo(video)
        try database.addVideo(video)
        try database.renameVideo(video.id, to: "  ")
        try database.setVideoCover(video.id, path: "video_covers/x.png")
        let group = try database.createCollection(named: "睡前")
        try database.setMembership(video: video.id, collection: group, member: true)
        let item = try database.reader.read { try VideoItem.fetchOne($0, key: video.id)! }
        #expect(item.customTitle == nil && item.coverPath == "video_covers/x.png")
        #expect(PlayableVideo(item) == video)
        #expect(try database.reader.read { try CollectionQueries.collectionIds(containingVideo: video.id, $0) } == [group])

        try database.removeVideo(video.id)
        #expect(try database.reader.read { try VideoItem.fetchCount($0) } == 0)
        #expect(try database.reader.read { try CollectionVideo.fetchCount($0) } == 0)
    }

    @Test func countsCompletionsAndLearnsDurations() throws {
        let (database, store) = try database()
        let track = try store.queue(for: "RJ01000001", folder: []).tracks[0]
        try store.trackCompleted(track)
        try store.recordDuration(61_000, of: track)
        let row = try database.reader.read { try Track.fetchOne($0, key: track.id)! }
        #expect(row.playCount == 1 && row.durationMs == 61_000)
    }
}

struct SubtitleTimelineTests {
    private func subtitle(offset: Int = 0) -> Subtitle {
        Subtitle(
            id: "t1", trackId: "t1", filePath: "a.srt", fileFormat: "srt", fileHash: "", timeOffsetMs: offset,
            originalLinesJson: [.init(startMs: 1_000, endMs: 2_000, text: "一"), .init(startMs: 5_000, endMs: 6_000, text: "二")],
            translatedLinesJson: nil, translatedAt: nil, translatedByModel: nil, createdAt: Fixtures.date, updatedAt: Fixtures.date
        )
    }

    @Test func keepsTheLastStartedLineThroughGaps() {
        let s = subtitle()
        #expect(s.lineIndex(at: 500) == nil)
        #expect(s.lineIndex(at: 1_000) == 0)
        #expect(s.lineIndex(at: 3_000) == 0)
        #expect(s.lineIndex(at: 9_000) == 1)
    }

    @Test func offsetDelaysLinesBothWays() {
        let delayed = subtitle(offset: 500)
        #expect(delayed.lineIndex(at: 1_200) == nil)
        #expect(delayed.positionMs(ofLine: 1) == 5_500)
        #expect(subtitle(offset: -2_000).positionMs(ofLine: 0) == 0)
    }
}

struct ListenStatsTests {
    @Test func sumsPeriodsDaysAndRankings() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        // Wednesday 2026-09-23 local time.
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 21))!
        var a = Fixtures.work("RJ01000001")
        a.voiceActors = ["甲", "乙"]
        a.circleName = "社团A"
        var b = Fixtures.work("RJ01000002")
        b.voiceActors = ["甲"]
        b.circleName = nil
        let logs = [
            ListenLog(day: "2026-09-23", workId: a.productId, listenedMs: 60_000),
            ListenLog(day: "2026-09-21", workId: b.productId, listenedMs: 30_000),
            ListenLog(day: "2026-09-20", workId: a.productId, listenedMs: 10_000),
            ListenLog(day: "2026-08-31", workId: b.productId, listenedMs: 5_000),
            ListenLog(day: "2026-09-22", workId: "RJ09999999", listenedMs: 1_000),
        ]
        let stats = ListenStats.compute(logs: logs, works: [a.productId: a, b.productId: b], now: now, calendar: calendar)
        #expect(stats.totalMs == 106_000)
        #expect(stats.weekMs == 91_000)
        #expect(stats.monthMs == 101_000)
        #expect(stats.daily.count == ListenStats.dailyWindow)
        #expect(stats.daily.last?.ms == 60_000)
        #expect(stats.daily[ListenStats.dailyWindow - 3].ms == 30_000)
        #expect(stats.topWorks.map(\.item.productId) == ["RJ01000001", "RJ01000002"])
        #expect(stats.topVoiceActors.map(\.item) == ["甲", "乙"])
        #expect(stats.topVoiceActors[0].ms == 105_000)
        #expect(stats.topCircles.map(\.item) == ["社团A"])
    }

    @Test func splitsTimeByCatalog() throws {
        let database = try AppDatabase.inMemory()
        try database.writer.write { db in
            var fanza = Fixtures.work("SSIS-001")
            fanza.voiceActors = ["女优A"]
            try fanza.insert(db)
            try Fixtures.work("RJ01000001").insert(db)
            try ListenLog(day: "2026-09-23", workId: "SSIS-001", listenedMs: 3_000).insert(db)
            try ListenLog(day: "2026-09-23", workId: "RJ01000001", listenedMs: 500).insert(db)
        }
        let (fanza, dlsite, both) = try database.reader.read { db in
            (try ListenStats.fetch(.fanza, db), try ListenStats.fetch(.dlsite, db), try ListenStats.fetch(nil, db))
        }
        #expect(fanza.totalMs == 3_000 && dlsite.totalMs == 500 && both.totalMs == 3_500)
        #expect(fanza.topVoiceActors.map(\.item) == ["女优A"])
        #expect(dlsite.topWorks.map(\.item.productId) == ["RJ01000001"])
    }
}
