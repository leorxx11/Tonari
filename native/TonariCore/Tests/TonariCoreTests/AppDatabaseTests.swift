import Foundation
import GRDB
import Testing
@testable import TonariCore

struct AppDatabaseTests {
    @Test func freshDatabaseGetsTheLatestSchema() throws {
        let db = try AppDatabase.inMemory()
        let (version, tables) = try db.reader.read { db in
            (
                try AppDatabase.userVersion(db),
                try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
            )
        }
        #expect(version == 23)
        #expect(tables == [
            "app_events", "collection_videos", "collection_works", "collections", "imported_folders",
            "listen_logs", "llm_providers", "offline_works", "play_history_entries", "subtitles", "tracks",
            "video_items", "wanted_works", "webdav_servers", "work_files", "works",
        ])
    }

    @Test func flutterSchemaMigratesKeepingData() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.configuration)
        try queue.write { db in
            for sql in Schema.tables { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = 17")
            try Self.insertFlutterWork("RJ01000001", db)
        }
        let (version, works, wanted) = try AppDatabase(queue).reader.read { db in
            (try AppDatabase.userVersion(db), try Work.fetchAll(db), try db.tableExists("wanted_works"))
        }
        #expect(version == 23 && works.map(\.productId) == ["RJ01000001"] && wanted)
        #expect(works[0].fanzaContentId == nil && works[0].fanzaDetail == nil && works[0].metadataVersion == 0)
    }

    @Test func migrationSetsBaselineMetadataVersionOnlyOnScrapedWorks() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.configuration)
        try queue.write { db in
            for sql in Schema.tables { try db.execute(sql: sql) }
            for sql in Schema.migrations.prefix(4) { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = 21")
            try Self.insertFlutterWork("RJ01000001", db)
            try Self.insertFlutterWork("RJ01000002", db)
            try db.execute(sql: "UPDATE works SET scraped_at = 1700000000 WHERE product_id = 'RJ01000001'")
            try db.execute(sql: """
                INSERT INTO imported_folders (id, display_name, bookmark_base64, type, catalog, created_at, updated_at)
                VALUES ('f1', 'ASMR', '', 'p115', 'dlsite', 0, 0)
                """)
        }
        let db = try AppDatabase(queue)
        let (scraped, pending, folder) = try db.reader.read { db in
            (
                try Work.fetchOne(db, key: "RJ01000001")!,
                try Work.fetchOne(db, key: "RJ01000002")!,
                try ImportedFolder.fetchOne(db, key: "f1")!
            )
        }
        #expect(scraped.metadataVersion == 1)
        #expect(pending.metadataVersion == 0)
        #expect(folder.lastScannedAt == nil)
    }

    @Test func migrationMarksExistingSourcesAsDLsite() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.configuration)
        try queue.write { db in
            for sql in Schema.tables { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = 17")
            try db.execute(sql: """
                INSERT INTO imported_folders (id, display_name, bookmark_base64, type, created_at, updated_at)
                VALUES ('f1', 'ASMR', '', 'local', 0, 0)
                """)
        }
        let folder = try AppDatabase(queue).reader.read { try ImportedFolder.fetchOne($0, key: "f1") }
        #expect(folder?.catalog == .dlsite)
    }

    @Test func fanzaDetailRoundTrips() throws {
        let db = try AppDatabase.inMemory()
        var work = Fixtures.work("SSIS-001")
        work.fanzaContentId = "ssis00001"
        work.fanzaDetail = FanzaDetail(
            number: "SSIS-001", releaseStatus: "new", exclusive: true, contentType: "2d", deliveryStartAt: Date(timeIntervalSince1970: 1_613_610_000),
            durationSeconds: 8826, label: FanzaNamed(id: "1", name: "L"), directors: [], relatedTags: [[FanzaNamed(id: "t", name: "T")]],
            actresses: [FanzaActress(id: "a", name: "A", ruby: "あ", imageUrl: "https://x/a.jpg")],
            ratingDistribution: [0, 1, 5, 5, 12], hasSampleMovie: true
        )
        try db.writer.write { try work.insert($0) }
        let raw = try db.reader.read { try String.fetchOne($0, sql: "SELECT fanza_detail FROM works") }
        #expect(raw?.contains("\"deliveryStartAt\":1613610000") == true)
        #expect(try db.reader.read { try Work.fetchOne($0, key: "SSIS-001") } == work)
    }

    @Test func migrationKeepsTheNumberAsTheMatchedWorksCode() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.configuration)
        try queue.write { db in
            for sql in Schema.tables { try db.execute(sql: sql) }
            for sql in Schema.migrations.prefix(5) { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = 22")
            try Self.insertFlutterWork("SSIS-001", db)
            try Self.insertFlutterWork("SSIS-002", db)
            try db.execute(sql: """
                UPDATE works SET fanza_content_id = 'ssis00001', fanza_detail = '{"releaseStatus":null,"exclusive":false,"contentType":"2d","deliveryStartAt":1613610000,"durationSeconds":1,"label":null,"directors":[],"relatedTags":[],"actresses":[],"ratingDistribution":[0,0,0,0,0],"hasSampleMovie":false}'
                WHERE product_id = 'SSIS-001'
                """)
        }
        let works = try AppDatabase(queue).reader.read { try Work.fetchAll($0) }
        #expect(works.map(\.fanzaDetail?.number) == ["SSIS-001", nil])
    }

    /// A works row as the Flutter build's schema has it, without the columns
    /// migrations add since.
    static func insertFlutterWork(_ id: String, _ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO works (product_id, title, local_imported_at, local_folder_path, created_at, updated_at)
            VALUES (?, ?, 0, '', 0, 0)
            """, arguments: [id, id])
    }

    @Test func migrationFilesScannedPDFsAsDocuments() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.configuration)
        try queue.write { db in
            for sql in Schema.tables { try db.execute(sql: sql) }
            for sql in Schema.migrations.prefix(1) { try db.execute(sql: sql) }
            try db.execute(sql: "PRAGMA user_version = 18")
            try Self.insertFlutterWork("RJ01000001", db)
            for (id, name) in [("a", "Script.PDF"), ("b", "notes.bin")] {
                try db.execute(sql: """
                    INSERT INTO work_files VALUES (?, 'RJ01000001', ?, ?, ?, 'other', 1, 0, 0)
                    """, arguments: [id, name, name, name])
            }
        }
        let kinds = try AppDatabase(queue).reader.read { db in
            try String.fetchAll(db, sql: "SELECT file_kind FROM work_files ORDER BY id")
        }
        #expect(kinds == ["document", "other"])
    }

    @Test func reopeningKeepsData() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try AppDatabase.open(in: dir).writer.write { try Fixtures.work("RJ01000001").insert($0) }
        let count = try AppDatabase.open(in: dir).reader.read { try Work.fetchCount($0) }
        #expect(count == 1)
    }

    @Test func recordsRoundTripInDriftEncoding() throws {
        let db = try AppDatabase.inMemory()
        var work = Fixtures.work("RJ01000001")
        work.voiceActors = ["柚木つばめ", "大山チロル"]
        work.genresJson = [.init(id: "500", name: "舔耳")]
        work.sampleImageLocalPaths = ["images/RJ01000001/smp1.jpg"]
        work.isFavorite = true
        let subtitle = Subtitle(
            id: "s1", trackId: "t1", filePath: "/a.srt", fileFormat: "srt", fileHash: "h", timeOffsetMs: 0,
            originalLinesJson: [.init(startMs: 100, endMs: 900, text: "こんにちは")], translatedLinesJson: nil,
            translatedAt: nil, translatedByModel: nil, createdAt: Fixtures.date, updatedAt: Fixtures.date
        )
        try db.writer.write { db in
            try work.insert(db)
            try subtitle.insert(db)
        }

        let raw = try db.reader.read { db in
            try Row.fetchOne(db, sql: """
                SELECT w.voice_actors, w.sample_image_local_paths, w.is_favorite, w.created_at, s.original_lines_json
                FROM works w, subtitles s
                """)!
        }
        #expect(raw["voice_actors"] as String == #"["柚木つばめ","大山チロル"]"#)
        #expect(raw["sample_image_local_paths"] as String == #"["images/RJ01000001/smp1.jpg"]"#)
        #expect(raw["is_favorite"] as Int64 == 1)
        #expect(raw["created_at"] as Int64 == Int64(Fixtures.date.timeIntervalSince1970))
        #expect((raw["original_lines_json"] as String).contains(#""t":"こんにちは""#))

        let fetched = try db.reader.read { try Work.fetchOne($0, key: "RJ01000001")! }
        #expect(fetched == work)
    }
}

enum Fixtures {
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    static func work(_ id: String) -> Work {
        Work(
            productId: id, title: "作品 \(id)", titleRomaji: nil, translatedTitle: nil, originalProductId: nil,
            circleId: nil, circleName: "社团", releaseDate: date, voiceActors: [], illustrators: [],
            scenarioWriters: [], musicians: [], ageRating: nil, workType: nil, workTypeName: nil, fileFormats: [],
            genresJson: [], fileSize: nil, seriesId: nil, seriesName: nil, descriptionHtml: nil, titleZh: nil,
            descriptionHtmlZh: nil, mainImageUrl: nil, sampleImageUrls: [], mainImageLocalPath: nil,
            sampleImageLocalPaths: [], descriptionImageLocalPaths: [], officialPrice: nil, currentPrice: nil,
            discountRate: nil, rating: nil, ratingCount: nil, dlCount: nil, wishlistCount: nil, reviewCount: nil,
            rankDay: nil, rankWeek: nil, rankMonth: nil, supportedLanguages: [], scrapedAt: nil,
            localImportedAt: date, localFolderPath: "/music/\(id)", importedFolderId: nil, lastPlayedAt: nil,
            lastPlayedTrackId: nil, isFavorite: false, isRemoved: false, needsRescan: false, userRating: nil,
            userTags: [], notes: nil, createdAt: date, updatedAt: date
        )
    }
}
