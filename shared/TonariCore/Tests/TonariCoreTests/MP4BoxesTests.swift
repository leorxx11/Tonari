import Foundation
import Testing
@testable import TonariCore

struct MP4BoxesTests {
    @Test func findsDataSplitIntoManyBoxes() async throws {
        let file = box("ftyp", 24) + box("moov", 5000) + box("mdat", 3000) + box("mdat", 200) + box("mdat", 3000)
        #expect(try await splits(file).recording != nil)
    }

    @Test func oneDataBoxIsNotSplit() async throws {
        #expect(try await splits(box("ftyp", 24) + box("moov", 5000) + box("uuid", 900) + box("free", 8) + box("mdat", 9000)).recording == nil)
        #expect(try await splits(box("ftyp", 24) + box("free", 8) + box("mdat", 9000) + box("moov", 5000)).recording == nil)
    }

    @Test func fragmentedFilesAreNotSplit() async throws {
        let file = box("ftyp", 24) + box("moov", 5000) + box("moof", 300) + box("mdat", 3000) + box("moof", 300) + box("mdat", 3000)
        #expect(try await splits(file).recording == nil)
    }

    @Test func readsLongSizesAndADataBoxRunningToTheEnd() async throws {
        #expect(try await splits(box("ftyp", 24) + longBox("mdat", 3000) + box("mdat", 200)).recording != nil)
        #expect(try await splits(box("ftyp", 24) + header("mdat", 0) + Data(count: 3000)).recording == nil)
    }

    @Test func readsOnlyTheHeaders() async throws {
        let file = box("ftyp", 24) + box("moov", 50_000) + box("mdat", 90_000) + box("mdat", 90_000) + box("mdat", 90_000)
        #expect(try await splits(file).reads == 4)
    }

    @Test func keepsWhatComesBeforeTheData() async throws {
        let head = box("ftyp", 24) + box("moov", 5000)
        let file = head + box("mdat", 3000) + box("mdat", 200)
        let recording = try #require(try await splits(file).recording)
        #expect(recording.head == head)
        #expect(recording.length == Int64(file.count))
    }

    @Test func hidesOnlySyncTablesWithoutEntries() {
        let video = table("stts", [1, 9]) + table("stss", [1, 31])
        let audio = table("stts", [1, 9]) + table("stss", []) + table("stsz", [4])
        let corrected = table("stts", [1, 9]) + table("free", []) + table("stsz", [4])
        #expect(MP4Boxes.withoutEmptySyncTables(movie(video, audio)) == movie(video, corrected))
    }

    @Test func somethingElseIsNotSplit() async throws {
        #expect(try await splits(Data(count: 5000)).recording == nil)
        #expect(try await splits(Data()).recording == nil)
    }

    private func splits(_ file: Data) async throws -> (recording: SplitRecording?, reads: Int) {
        var reads = 0
        let recording = try await MP4Boxes.splitRecording { offset, count in
            reads += 1
            return (Data(file.dropFirst(Int(offset)).prefix(count)), Int64(file.count))
        }
        return (recording, reads)
    }

    private func movie(_ tables: Data...) -> Data {
        box("ftyp", 24) + container("moov", tables.reduce(box("mvhd", 108)) {
            $0 + container("trak", box("tkhd", 92) + container("mdia", box("hdlr", 45) + container("minf", container("stbl", $1))))
        })
    }

    private func container(_ type: String, _ content: Data) -> Data {
        header(type, UInt32(content.count + 8)) + content
    }

    private func table(_ type: String, _ entries: [UInt32]) -> Data {
        container(type, ([0, UInt32(entries.count)] + entries).reduce(Data()) { data, value in
            data + withUnsafeBytes(of: value.bigEndian) { Data($0) }
        })
    }

    private func header(_ type: String, _ size: UInt32) -> Data {
        withUnsafeBytes(of: size.bigEndian) { Data($0) } + Data(type.utf8)
    }

    private func box(_ type: String, _ size: Int) -> Data {
        header(type, UInt32(size)) + Data(count: size - 8)
    }

    private func longBox(_ type: String, _ size: Int) -> Data {
        header(type, 1) + withUnsafeBytes(of: UInt64(size).bigEndian) { Data($0) } + Data(count: size - 16)
    }
}
