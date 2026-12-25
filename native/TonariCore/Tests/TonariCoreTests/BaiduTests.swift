import Foundation
import GRDB
import Testing
@testable import TonariCore

struct BaiduAuthTests {
    @Test func deviceCodeOpensItsPageWithTheCodeFilledIn() {
        let json: [String: Any] = [
            "device_code": "d1", "user_code": "4m2xnpe5", "verification_url": "https://openapi.baidu.com/device",
            "qrcode_url": "https://openapi.baidu.com/device/qrcode/abc/4m2xnpe5", "expires_in": 300, "interval": 5,
        ]
        let code = BaiduAuth.deviceCode(json, now: Fixtures.date)
        #expect(code.userCode == "4m2xnpe5" && code.interval == .seconds(5))
        #expect(code.expiresAt == Fixtures.date.addingTimeInterval(300))
        #expect(code.pageURL.absoluteString == "https://openapi.baidu.com/device?display=mobile&code=4m2xnpe5")
    }

    @Test func tokenIsKeptAsJSON() throws {
        let token = BaiduToken(["access_token": "a1", "refresh_token": "r1", "expires_in": 2_592_000, "scope": "basic netdisk"], now: Fixtures.date)
        #expect(token.expiresAt == Fixtures.date.addingTimeInterval(2_592_000))
        #expect(try BaiduToken(stored: token.stored) == token)
    }

    @Test func missingKeysReportTheBuild() {
        #expect(throws: BaiduError.notConfigured) { try BaiduKeys(appKey: "", secretKey: "").checked() }
    }
}

struct BaiduClientTests {
    @Test func listingKeepsFoldersByPathAndFilesByFsId() {
        let list: [[String: Any]] = [
            ["fs_id": 208_521_574_488_755, "isdir": 0, "path": "/音声/RJ01000001/01.wav", "server_filename": "01.wav", "size": 1234, "server_mtime": 1_767_323_045],
            ["fs_id": 11, "isdir": 1, "path": "/音声/RJ01000001/SE なし", "server_filename": "SE なし", "size": 0, "server_mtime": 1_767_323_045],
        ]
        let entries = BaiduClient.entries(list)
        #expect(entries.map(\.path) == ["208521574488755", "/音声/RJ01000001/SE なし"])
        #expect(entries.map(\.kind) == [.audio, .folder])
        #expect(entries[0].size == 1234 && entries[0].pickcode == nil)
        #expect(entries[1].modifiedAt == Date(timeIntervalSince1970: 1_767_323_045))
        #expect(entries.allSatisfy { $0.remoteKind == .baidu })
    }

    @Test func queryEncodesEverythingButUnreserved() {
        #expect(BaiduClient.query([("dir", "/RJ01 【KU100+α】&a=b"), ("fsids", "[1]")])
            == "dir=%2FRJ01%20%E3%80%90KU100%2B%CE%B1%E3%80%91%26a%3Db&fsids=%5B1%5D")
    }

    @Test func errnoMapsToErrors() throws {
        #expect(try BaiduClient.checked(Data(#"{"errno": 0, "list": []}"#.utf8), status: 200)["list"] != nil)
        #expect(throws: BaiduError.authExpired) { try BaiduClient.checked(Data(#"{"errno": -6}"#.utf8), status: 200) }
        #expect(throws: BaiduError.notFound) { try BaiduClient.checked(Data(#"{"errno": -9}"#.utf8), status: 200) }
        #expect(throws: BaiduError.failed("百度网盘返回错误 31034")) { try BaiduClient.checked(Data(#"{"errno": 31034}"#.utf8), status: 200) }
        #expect(throws: BaiduError.failed("百度网盘返回 502")) { try BaiduClient.checked(Data("<html>".utf8), status: 502) }
    }
}

struct BaiduImportTests {
    static let tree: [String: [RemoteEntry]] = [
        "/": [RemoteEntry(id: "/RJ01000001", path: "/RJ01000001", name: "RJ01000001", kind: .folder, sourceId: "baidu")],
        "/RJ01000001": [
            RemoteEntry(id: "101", path: "101", name: "01.mp3", kind: .audio, size: 100, sourceId: "baidu"),
            RemoteEntry(id: "102", path: "102", name: "特典.mp4", kind: .video, size: 10, sourceId: "baidu"),
        ],
    ]

    @Test func importsWorksWithFsIds() async throws {
        let db = try AppDatabase.inMemory()
        let importer = RemoteImport(database: db, source: .baidu(list: { Self.tree[$0]! }, download: { _ in Data() }))
        let root = RemoteEntry(id: "/", path: "/", name: BaiduClient.sourceName, kind: .folder, sourceId: "baidu")
        let imported = try await importer.importFolder(root, catalog: .dlsite)
        #expect(imported.summary.worksInserted == 1)
        let (work, tracks, source) = try await db.reader.read { db in
            (
                try Work.fetchOne(db, key: "RJ01000001")!,
                try Track.filter(Column("work_id") == "RJ01000001").fetchAll(db),
                try ImportedFolder.fetchOne(db)!
            )
        }
        #expect(work.localFolderPath == "/RJ01000001")
        #expect(tracks.map(\.filePath) == ["101"])
        #expect(source.type == "baidu" && source.serverId == "baidu" && source.remotePath == "/")
        #expect(source.displayName == "百度网盘")
        #expect(source.remoteKind == .baidu)

        let file = RemoteEntry(file: "101", name: "01.mp3", of: source)
        #expect(file.sourceId == "baidu" && file.pickcode == nil && file.remoteKind == .baidu)
    }

    @Test func playedFilesComeBackFromHistory() throws {
        let db = try AppDatabase.inMemory()
        let store = PlaybackStore(database: db)
        let entry = RemoteEntry(id: "101", path: "101", name: "01.mp3", kind: .audio, size: 100, sourceId: "baidu")
        #expect(PlaybackStore.historyId(entry) == "baidu:101")
        try store.recordFile(entry, sourceName: BaiduClient.sourceName, at: Fixtures.date)
        let row = try db.reader.read { try PlayHistoryEntry.fetchOne($0, key: "baidu:101")! }
        #expect(row.sourceKind == "baidu")
        #expect(row.remoteFile == entry)

        let video = PlayableVideo(remote: RemoteEntry(id: "102", path: "102", name: "特典.mp4", kind: .video, size: 10, sourceId: "baidu"), sourceName: BaiduClient.sourceName)
        #expect(video == PlayableVideo(baiduFsId: "102", fileName: "特典.mp4", size: 10))
        #expect(video.id == "baidu:102" && video.remoteKind == .baidu)
        try store.recordVideo(video, at: Fixtures.date)
        let videoRow = try db.reader.read { try PlayHistoryEntry.fetchOne($0, key: "baidu:102")! }
        #expect(PlayableVideo(history: videoRow) == video)
    }

    @Test func sourceIdsNameTheirKind() {
        #expect(RemoteKind(sourceId: "p115") == .p115)
        #expect(RemoteKind(sourceId: "baidu") == .baidu)
        #expect(RemoteKind(sourceId: "3f2c-server") == .webdav)
    }
}
