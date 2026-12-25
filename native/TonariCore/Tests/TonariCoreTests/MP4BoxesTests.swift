import Foundation
import Testing
@testable import TonariCore

struct MP4BoxesTests {
    @Test func findsDataSplitIntoManyBoxes() async throws {
        let file = box("ftyp", 24) + box("moov", 5000) + box("mdat", 3000) + box("mdat", 200) + box("mdat", 3000)
        #expect(try await splits(file).result)
    }

    @Test func oneDataBoxIsNotSplit() async throws {
        #expect(try await !splits(box("ftyp", 24) + box("moov", 5000) + box("uuid", 900) + box("free", 8) + box("mdat", 9000)).result)
        #expect(try await !splits(box("ftyp", 24) + box("free", 8) + box("mdat", 9000) + box("moov", 5000)).result)
    }

    @Test func fragmentedFilesAreNotSplit() async throws {
        let file = box("ftyp", 24) + box("moov", 5000) + box("moof", 300) + box("mdat", 3000) + box("moof", 300) + box("mdat", 3000)
        #expect(try await !splits(file).result)
    }

    @Test func readsLongSizesAndADataBoxRunningToTheEnd() async throws {
        #expect(try await splits(box("ftyp", 24) + longBox("mdat", 3000) + box("mdat", 200)).result)
        #expect(try await !splits(box("ftyp", 24) + header("mdat", 0) + Data(count: 3000)).result)
    }

    @Test func readsOnlyTheHeaders() async throws {
        let file = box("ftyp", 24) + box("moov", 50_000) + box("mdat", 90_000) + box("mdat", 90_000) + box("mdat", 90_000)
        #expect(try await splits(file).reads == 3)
    }

    @Test func somethingElseIsNotSplit() async throws {
        #expect(try await !splits(Data(count: 5000)).result)
        #expect(try await !splits(Data()).result)
    }

    private func splits(_ file: Data) async throws -> (result: Bool, reads: Int) {
        var reads = 0
        let result = try await MP4Boxes.splitsData { offset, count in
            reads += 1
            return (Data(file.dropFirst(Int(offset)).prefix(count)), Int64(file.count))
        }
        return (result, reads)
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
