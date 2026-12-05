import Foundation
import GRDB
import Testing
@testable import TonariCore

struct GDriveAuthTests {
    /// RFC 7636, appendix B.
    @Test func challengeIsTheVerifiersSHA256InBase64URL() {
        #expect(GDriveAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func requestAsksForReadOnlyDriveWithPKCE() {
        let request = GDriveAuth.request(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s1")
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: request.url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        #expect(request.url.host() == "accounts.google.com")
        #expect(items["client_id"] == GDriveAuth.clientId)
        #expect(items["redirect_uri"] == "\(GDriveAuth.callbackScheme):/oauthredirect")
        #expect(items["scope"] == "https://www.googleapis.com/auth/drive.readonly")
        #expect(items["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["state"] == "s1")
    }

    @Test func callbackYieldsTheCodeOnlyForItsOwnState() throws {
        let scheme = GDriveAuth.callbackScheme
        #expect(try GDriveAuth.code(from: URL(string: "\(scheme):/oauthredirect?state=s1&code=4/abc")!, state: "s1") == "4/abc")
        #expect(throws: GDriveError.failed("登录校验失败，请重新登录")) {
            try GDriveAuth.code(from: URL(string: "\(scheme):/oauthredirect?state=other&code=4/abc")!, state: "s1")
        }
        #expect(throws: GDriveError.failed("已取消授权")) {
            try GDriveAuth.code(from: URL(string: "\(scheme):/oauthredirect?error=access_denied&state=s1")!, state: "s1")
        }
    }
}

struct GDriveClientTests {
    @Test func listingKeepsFoldersAndFilesAndFollowsShortcuts() throws {
        let json: [String: Any] = ["files": [
            ["id": "f1", "name": "RJ01000001", "mimeType": GDriveClient.folderType, "modifiedTime": "2026-01-02T03:04:05.678Z"],
            ["id": "a1", "name": "01.wav", "mimeType": "audio/wav", "size": "1234", "modifiedTime": "2026-01-02T03:04:05.000Z"],
            ["id": "s1", "name": "合集", "mimeType": "application/vnd.google-apps.shortcut", "modifiedTime": "2026-01-02T03:04:05.000Z",
             "shortcutDetails": ["targetId": "t1", "targetMimeType": GDriveClient.folderType]],
            ["id": "d1", "name": "说明", "mimeType": "application/vnd.google-apps.document", "modifiedTime": "2026-01-02T03:04:05.000Z"],
        ]]
        let entries = try GDriveClient.entries(json)
        #expect(entries.map(\.id) == ["f1", "a1", "t1"])
        #expect(entries.map(\.kind) == [.folder, .audio, .folder])
        #expect(entries[1].size == 1234 && entries[1].path == "a1" && entries[1].pickcode == nil)
        #expect(abs(entries[0].modifiedAt!.timeIntervalSince1970 - 1_767_323_045.678) < 0.001)
        #expect(entries.allSatisfy { $0.remoteKind == .gdrive })
    }

    @Test func mediaLinkAsksForTheBytes() {
        #expect(GDriveClient.mediaURL("a1").absoluteString == "https://www.googleapis.com/drive/v3/files/a1?alt=media&supportsAllDrives=true")
    }

    @Test func apiErrorsCarryGooglesMessage() {
        let body = Data(#"{"error": {"code": 404, "message": "File not found: x."}}"#.utf8)
        #expect(GDriveClient.apiError(body, status: 404) == .failed("Google 云端硬盘返回 404：File not found: x."))
        #expect(GDriveClient.apiError(Data(), status: 401) == .authExpired)
        #expect(GDriveClient.apiError(Data("<html>".utf8), status: 503) == .failed("Google 云端硬盘返回 503"))
    }
}

struct GDriveImportTests {
    static let tree: [String: [RemoteEntry]] = [
        "root": [RemoteEntry(id: "c1", path: "c1", name: "RJ01000001", kind: .folder, sourceId: "gdrive")],
        "c1": [
            RemoteEntry(id: "a1", path: "a1", name: "01.mp3", kind: .audio, size: 100, sourceId: "gdrive"),
            RemoteEntry(id: "v1", path: "v1", name: "特典.mp4", kind: .video, size: 10, sourceId: "gdrive"),
        ],
    ]

    func importer(_ db: AppDatabase) -> RemoteImport {
        RemoteImport(database: db, source: .gdrive(list: { Self.tree[$0]! }, download: { _ in Data() }))
    }

    @Test func importsWorksWithFileIds() async throws {
        let db = try AppDatabase.inMemory()
        let root = RemoteEntry(id: "root", path: "root", name: GDriveClient.sourceName, kind: .folder, sourceId: "gdrive")
        let imported = try await importer(db).importFolder(root, catalog: .dlsite)
        #expect(imported.summary.worksInserted == 1)
        let (work, tracks, source) = try await db.reader.read { db in
            (
                try Work.fetchOne(db, key: "RJ01000001")!,
                try Track.filter(Column("work_id") == "RJ01000001").fetchAll(db),
                try ImportedFolder.fetchOne(db)!
            )
        }
        #expect(work.localFolderPath == "c1")
        #expect(tracks.map(\.filePath) == ["a1"])
        #expect(source.type == "gdrive" && source.serverId == "gdrive" && source.remotePath == "root")
        #expect(source.displayName == "Google 云端硬盘")
        #expect(source.isRemote && source.remoteKind == .gdrive)

        let file = RemoteEntry(file: "a1", name: "01.mp3", of: source)
        #expect(file.sourceId == "gdrive" && file.pickcode == nil && file.remoteKind == .gdrive)
    }

    @Test func playedFilesComeBackFromHistory() throws {
        let db = try AppDatabase.inMemory()
        let store = PlaybackStore(database: db)
        let entry = RemoteEntry(id: "a1", path: "a1", name: "01.mp3", kind: .audio, size: 100, sourceId: "gdrive")
        #expect(PlaybackStore.historyId(entry) == "gdrive:a1")
        try store.recordFile(entry, sourceName: GDriveClient.sourceName, at: Fixtures.date)
        let row = try db.reader.read { try PlayHistoryEntry.fetchOne($0, key: "gdrive:a1")! }
        #expect(row.sourceKind == "gdrive")
        #expect(row.remoteFile == RemoteEntry(id: "a1", path: "a1", name: "01.mp3", kind: .audio, size: 100, sourceId: "gdrive"))

        let video = PlayableVideo(remote: RemoteEntry(id: "v1", path: "v1", name: "特典.mp4", kind: .video, size: 10, sourceId: "gdrive"), sourceName: GDriveClient.sourceName)
        #expect(video == PlayableVideo(gdriveFileId: "v1", fileName: "特典.mp4", size: 10))
        #expect(video.id == "gdrive:v1" && video.remoteKind == .gdrive && !video.isWebdav)
        try store.recordVideo(video, at: Fixtures.date)
        let videoRow = try db.reader.read { try PlayHistoryEntry.fetchOne($0, key: "gdrive:v1")! }
        #expect(PlayableVideo(history: videoRow) == video)
    }

    @Test func sourceIdsNameTheirKind() {
        #expect(RemoteKind(sourceId: "p115") == .p115)
        #expect(RemoteKind(sourceId: "gdrive") == .gdrive)
        #expect(RemoteKind(sourceId: "3f2c-server") == .webdav)
    }
}
