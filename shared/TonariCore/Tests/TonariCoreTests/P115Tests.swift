import Foundation
import GRDB
import Testing
@testable import TonariCore

struct P115CipherTests {
    /// Vector from the Flutter build's test, itself checked against p115cipher.
    @Test func encryptsDownurlPayloadLikeFlutter() {
        #expect(P115Cipher.encrypt(["pickcode": "abc123"])
            == "C/K77ytKjE5SY30/UtT17jMnyejh5T37Y+9d81OQjzpnjAOCFf4wcD8rdnb1libQRKTXYIemT2bL+larZoLw5pZeGo5VVhAJZ30kBza7gFvthr+fMoV5JdDakSH1ROiHtPjgzw58owP5qcr/mvbf1WOBGkfJwpiFIM9UFR/xlbo=")
    }
}

/// Answers recorded from 115.
struct P115TranscodeTests {
    private func json(_ text: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    }

    @Test func emptyLoginStatusStillWaits() {
        #expect(P115Auth.status([:]) == .waiting)
        #expect(P115Auth.status(["status": 2]) == .confirmed)
        #expect(P115Auth.status(["status": -1]) == .expired)
    }

    @Test func readsPendingVideo() throws {
        let data = try json(#"{"file_id":"1","file_sha1":"AB","pick_code":"pc","transcode_price":100,"video_push_state":false}"#)
        #expect(P115Client.transcode(data) == P115Transcode(pickcode: "pc", sha1: "AB", accelerated: false))
        let pushed = try json(#"{"file_id":"1","file_sha1":"AB","pick_code":"pc","transcode_price":100,"video_push_state":true}"#)
        #expect(P115Client.transcode(pushed).accelerated)
    }

    @Test func readsQueuePlace() throws {
        #expect(P115Client.transcodeQueue(try json(#"{"count":1135,"priority":1,"result":0,"status":1,"time":2848}"#)) == .init(rank: 1135, seconds: 2848))
        #expect(P115Client.transcodeQueue(try json(#"{"count":531,"priority":2,"result":0,"status":3,"time":1890}"#)) == .init(rank: 531, seconds: 1890))
        #expect(P115Client.transcodeQueue(try json(#"{"count":0,"priority":2,"result":0,"status":3,"time":1211}"#)) == .init(rank: 0, seconds: 1211))
        #expect(P115Client.transcodeQueue(try json(#"{"count":0,"priority":0,"result":0,"status":2,"time":0}"#)) == nil)
        #expect(P115Client.transcodeQueue(try json(#"{"count":0,"priority":0,"result":0,"status":127,"time":0}"#)) == nil)
    }
}

struct P115ImportTests {
    /// A fake 115 tree: cid → entries.
    static let tree: [String: [RemoteEntry]] = [
        "root": [
            RemoteEntry(id: "c1", path: "c1", name: "[社团] RJ01000001", kind: .folder, sourceId: "p115"),
            RemoteEntry(id: "c2", path: "c2", name: "合集", kind: .folder, sourceId: "p115"),
        ],
        "c1": [
            RemoteEntry(id: "c11", path: "c11", name: "特典", kind: .folder, sourceId: "p115"),
            RemoteEntry(id: "f1", path: "f1", name: "01.mp3", kind: .audio, size: 100, pickcode: "pc1", sourceId: "p115"),
            RemoteEntry(id: "f2", path: "f2", name: "01.mp3.vtt", kind: .subtitle, size: 10, pickcode: "pc2", sourceId: "p115"),
        ],
        "c11": [RemoteEntry(id: "f3", path: "f3", name: "おまけ.wav", kind: .audio, size: 50, pickcode: "pc3", sourceId: "p115")],
        "c2": [RemoteEntry(id: "c21", path: "c21", name: "RJ01000002", kind: .folder, sourceId: "p115")],
        "c21": [RemoteEntry(id: "f4", path: "f4", name: "a.flac", kind: .audio, size: 10, pickcode: "pc4", sourceId: "p115")],
    ]

    func importer(_ db: AppDatabase, failing: Set<String> = [], subtitle: String = "はい", blocked: Bool = false) -> RemoteImport {
        RemoteImport(database: db, source: .p115(
            list: { cid in
                if failing.contains(cid) { throw P115Error.failed("限流") }
                return Self.tree[cid]!
            },
            download: { _ in
                if blocked { throw P115Error.blocked }
                return Data("WEBVTT\n\n00:00.000 --> 00:01.000\n\(subtitle)\n".utf8)
            }
        ))
    }

    let root = RemoteEntry(id: "root", path: "root", name: "ASMR", kind: .folder, sourceId: "p115")

    @Test func importsWorksWithPickcodesAndSubtitles() async throws {
        let db = try AppDatabase.inMemory()
        let imported = try await importer(db).importFolder(root, catalog: .dlsite)
        #expect(imported.summary.worksInserted == 2)
        #expect(imported.subtitleCount == 1)
        #expect(try await db.reader.read { try Subtitle.fetchCount($0) } == 0)
        #expect(try await importer(db).importSubtitles(imported) == 1)
        let (work, tracks, subtitle, source) = try await db.reader.read { db in
            (
                try Work.fetchOne(db, key: "RJ01000001")!,
                try Track.filter(Column("work_id") == "RJ01000001").order(Column("relative_path")).fetchAll(db),
                try Subtitle.fetchOne(db, key: "RJ01000001|01.mp3")!,
                try ImportedFolder.fetchOne(db)!
            )
        }
        #expect(work.localFolderPath == "c1")
        #expect(tracks.map(\.filePath) == ["pc1", "pc3"])
        #expect(tracks.map(\.categoryHint) == [nil, "bonus"])
        #expect(tracks.map(\.parentDirName) == ["[社团] RJ01000001", "特典"])
        #expect(subtitle.originalLinesJson.map(\.text) == ["はい"])
        #expect(source.displayName == "115 网盘 / ASMR")
        #expect(work.importedFolderId == source.id)
    }

    @Test func reimportSkipsExistingWorksWhileScanning() async throws {
        let db = try AppDatabase.inMemory()
        _ = try await importer(db).importFolder(root, catalog: .dlsite)
        let again = try await importer(db).importFolder(root, catalog: .dlsite)
        #expect(again.summary.worksInserted == 0)
        #expect(again.summary.worksSkipped == 2)
        #expect(again.subtitleCount == 0)
        #expect(try await db.reader.read { try ImportedFolder.fetchCount($0) } == 1)
    }

    @Test func failedSubfolderMarksWorkIncomplete() async throws {
        let db = try AppDatabase.inMemory()
        let imported = try await importer(db, failing: ["c11"]).importFolder(root, catalog: .dlsite)
        #expect(imported.summary.incompleteWorks == ["RJ01000001"])
        #expect(imported.summary.resultText.hasSuffix("可稍后重新导入：RJ01000001"))
        #expect(imported.subtitleCount == 0)
        #expect(try await db.reader.read { try Work.fetchOne($0, key: "RJ01000001") } == nil)
    }

    @Test func blockedSubtitleDownloadKeepsWorksAndOldSubtitles() async throws {
        let db = try AppDatabase.inMemory()
        try await importer(db).importSubtitles(try await importer(db).importFolder(root, catalog: .dlsite))
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01000001")! }
        await #expect(throws: P115Error.blocked) {
            try await importer(db, blocked: true).reimportWork(work)
        }
        let (tracks, subtitle) = try await db.reader.read { db in
            (try Track.filter(Column("work_id") == "RJ01000001").fetchCount(db), try Subtitle.fetchOne(db, key: "RJ01000001|01.mp3")!)
        }
        #expect(tracks == 2)
        #expect(subtitle.originalLinesJson.map(\.text) == ["はい"])
    }

    @Test func rescanReplacesSubtitles() async throws {
        let db = try AppDatabase.inMemory()
        try await importer(db).importSubtitles(try await importer(db).importFolder(root, catalog: .dlsite))
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01000001")! }
        _ = try await importer(db, subtitle: "いいえ").reimportWork(work)
        let subtitle = try await db.reader.read { try Subtitle.fetchOne($0, key: "RJ01000001|01.mp3")! }
        #expect(subtitle.originalLinesJson.map(\.text) == ["いいえ"])
    }

    @Test func singleWorkRescanRevivesTombstone() async throws {
        let db = try AppDatabase.inMemory()
        _ = try await importer(db).importFolder(root, catalog: .dlsite)
        try db.removeWork("RJ01000002")
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01000002")! }
        let summary = try await importer(db).reimportWork(work)
        #expect(summary.workIds == ["RJ01000002"])
        #expect(try await db.reader.read { try Track.filter(Column("work_id") == "RJ01000002").fetchCount($0) } == 1)
    }

    @Test func cookieMergeKeepsSessionAndAddsRedirectCookies() {
        #expect(P115Client.mergeCookies("UID=u; CID=c", ["acw_tc=x; Path=/", "CID=c2"]) == "UID=u; CID=c2; acw_tc=x")
    }

    @Test func renameByPickcodeKeepsProgressDurationSubtitleOffsetAndLastPlayed() async throws {
        let db = try AppDatabase.inMemory()
        try await importer(db).importSubtitles(try await importer(db).importFolder(root, catalog: .dlsite))
        try await db.writer.write { db in
            try db.execute(sql: """
                UPDATE tracks SET last_position_ms = 42000, play_count = 3, duration_ms = 300000,
                user_category = 'main', title_zh = '第一轨' WHERE id = 'RJ01000001|01.mp3'
                """)
            try db.execute(sql: """
                UPDATE tracks SET last_position_ms = 12000, title_zh = '特典轨' WHERE id = 'RJ01000001|特典/おまけ.wav'
                """)
            try db.execute(sql: "UPDATE works SET last_played_track_id = 'RJ01000001|01.mp3' WHERE product_id = 'RJ01000001'")
            try db.execute(sql: "UPDATE subtitles SET time_offset_ms = 750 WHERE id = 'RJ01000001|01.mp3'")
        }

        // Rename 01.mp3 -> track_one.mp3 (same pickcode pc1) and move おまけ.wav into root (same title, pc3).
        let renamedTree: [String: [RemoteEntry]] = [
            "c1": [
                RemoteEntry(id: "f1", path: "f1", name: "track_one.mp3", kind: .audio, size: 100, pickcode: "pc1", sourceId: "p115"),
                RemoteEntry(id: "f2", path: "f2", name: "track_one.mp3.vtt", kind: .subtitle, size: 10, pickcode: "pc2", sourceId: "p115"),
                RemoteEntry(id: "f3", path: "f3", name: "おまけ.wav", kind: .audio, size: 50, pickcode: "pc3", sourceId: "p115"),
            ],
        ]
        let renamedImporter = RemoteImport(database: db, source: .p115(
            list: { renamedTree[$0]! },
            download: { _ in Data("WEBVTT\n\n00:00.000 --> 00:01.000\nはい\n".utf8) }
        ))
        let work = try await db.reader.read { try Work.fetchOne($0, key: "RJ01000001")! }
        _ = try await renamedImporter.reimportWork(work)

        let (refreshedWork, renamed, moved, subtitle, trackCount) = try await db.reader.read { db in
            (
                try Work.fetchOne(db, key: "RJ01000001")!,
                try Track.fetchOne(db, key: "RJ01000001|track_one.mp3")!,
                try Track.fetchOne(db, key: "RJ01000001|おまけ.wav")!,
                try Subtitle.fetchOne(db, key: "RJ01000001|track_one.mp3")!,
                try Track.filter(Column("work_id") == "RJ01000001").fetchCount(db)
            )
        }
        #expect(trackCount == 2)
        #expect(renamed.lastPositionMs == 42000 && renamed.playCount == 3 && renamed.durationMs == 300000)
        #expect(renamed.userCategory == "main" && renamed.titleZh == nil)
        #expect(moved.lastPositionMs == 12000 && moved.titleZh == "特典轨")
        #expect(refreshedWork.lastPlayedTrackId == "RJ01000001|track_one.mp3")
        #expect(subtitle.timeOffsetMs == 750)
    }

    @Test func syncSourceAddsNewDetectsMissingAndAvoidsScanningExisting() async throws {
        let db = try AppDatabase.inMemory()
        _ = try await importer(db).importFolder(root, catalog: .dlsite)
        let source = try await db.reader.read { try ImportedFolder.fetchOne($0)! }

        // RJ01000002 removed from cloud; RJ01000003 added; RJ01000001 untouched.
        let updatedTree: [String: [RemoteEntry]] = [
            "root": [
                RemoteEntry(id: "c1", path: "c1", name: "[社团] RJ01000001", kind: .folder, sourceId: "p115"),
                RemoteEntry(id: "c3", path: "c3", name: "RJ01000003", kind: .folder, sourceId: "p115"),
            ],
            "c3": [
                RemoteEntry(id: "f5", path: "f5", name: "new.mp3", kind: .audio, size: 20, pickcode: "pc5", sourceId: "p115"),
            ],
        ]
        final class Visited: @unchecked Sendable {
            private let lock = NSLock()
            private var cids: [String] = []
            func record(_ cid: String) { lock.withLock { cids.append(cid) } }
            var all: [String] { lock.withLock { cids } }
        }
        let visited = Visited()
        let syncer = RemoteImport(database: db, source: .p115(
            list: { cid in
                visited.record(cid)
                return updatedTree[cid]!
            },
            download: { _ in Data() }
        ))

        let synced = try await syncer.syncSource(source)
        #expect(synced.imported.summary.worksInserted == 1)
        #expect(synced.imported.summary.worksSkipped == 1)
        #expect(synced.missingWorks.map(\.productId) == ["RJ01000002"])
        // Existing work folder c1 was never descended into.
        #expect(visited.all == ["root", "c3"])
        // Missing work is reported, never auto-deleted.
        #expect(try await db.reader.read { try Work.fetchOne($0, key: "RJ01000002")?.isRemoved } == false)
        #expect(try await db.reader.read { try ImportedFolder.fetchOne($0, key: source.id)?.lastScannedAt } != nil)
    }

    @Test func syncSourceSuppressesMissingWhenSubfolderListingFails() async throws {
        let db = try AppDatabase.inMemory()
        _ = try await importer(db).importFolder(root, catalog: .dlsite)
        let source = try await db.reader.read { try ImportedFolder.fetchOne($0)! }
        let synced = try await importer(db, failing: ["c2"]).syncSource(source)
        #expect(synced.missingWorks.isEmpty)
    }

    @Test func reimportWorkReportsMissingFolderAndBatchRescanPausesOnBlock() async throws {
        let db = try AppDatabase.inMemory()
        _ = try await importer(db).importFolder(root, catalog: .dlsite)
        let source = try await db.reader.read { try ImportedFolder.fetchOne($0)! }
        let works = try await db.reader.read { try Work.order(Column("product_id")).fetchAll($0) }

        let missingImporter = RemoteImport(database: db, source: .p115(
            list: { _ in throw P115Error.notFound },
            download: { _ in Data() }
        ))
        await #expect(throws: RescanError.workFolderMissing("RJ01000001")) {
            try await missingImporter.reimportWork(works[0])
        }

        // First work missing, second hits 115 block -> processed == 1, interruptedError == .blocked.
        let mixedImporter = RemoteImport(database: db, source: .p115(
            list: { cid in
                if cid == "c1" { throw P115Error.notFound }
                throw P115Error.blocked
            },
            download: { _ in Data() }
        ))
        let result = await mixedImporter.rescanWorks(works, of: source) { _, _, _ in }
        #expect(result.processed == 1)
        #expect(result.missingWorks.map(\.productId) == ["RJ01000001"])
        #expect(result.interruptedError as? P115Error == .blocked)
    }
}

struct RemoteSortTests {
    static func entry(_ name: String, folder: Bool = false, size: Int? = nil, modified: TimeInterval) -> RemoteEntry {
        RemoteEntry(id: name, path: name, name: name, kind: folder ? .folder : .audio, size: size, modifiedAt: Date(timeIntervalSince1970: modified), sourceId: "p115")
    }

    static let entries = [
        entry("b.mp3", size: 30, modified: 300),
        entry("Beta", folder: true, modified: 100),
        entry("a.mp3", size: 10, modified: 200),
        entry("alpha", folder: true, modified: 400),
        entry("c.mp3", size: 20, modified: 200),
    ]

    @Test(arguments: [
        (RemoteSort.name, true, ["alpha", "Beta", "a.mp3", "b.mp3", "c.mp3"]),
        (.name, false, ["Beta", "alpha", "c.mp3", "b.mp3", "a.mp3"]),
        (.modifiedAt, false, ["alpha", "Beta", "b.mp3", "a.mp3", "c.mp3"]),
        (.modifiedAt, true, ["Beta", "alpha", "a.mp3", "c.mp3", "b.mp3"]),
        (.size, false, ["alpha", "Beta", "b.mp3", "c.mp3", "a.mp3"]),
        (.size, true, ["alpha", "Beta", "a.mp3", "c.mp3", "b.mp3"]),
    ])
    func keepsFoldersFirst(sort: RemoteSort, ascending: Bool, names: [String]) {
        #expect(sort.sorted(Self.entries, ascending: ascending).map(\.name) == names)
    }

    @Test func parsesModifiedTimeOfFilesAndFolders() {
        let entries = P115Client.entries(["data": [
            ["cid": "10", "n": "RJ01000001", "te": "1700000000"],
            ["fid": "20", "cid": "10", "n": "01.mp3", "s": 1024, "pc": "pc", "te": "1700000100"],
        ]])
        #expect(entries.map(\.modifiedAt) == [Date(timeIntervalSince1970: 1_700_000_000), Date(timeIntervalSince1970: 1_700_000_100)])
    }
}
