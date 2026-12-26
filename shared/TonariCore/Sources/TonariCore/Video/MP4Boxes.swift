import Foundation

/// An mp4 whose media data comes as one box after another. Some live
/// recordings hold thousands; FFmpeg walks them all, a request each over
/// the network, to open the file and again on every seek.
public struct SplitRecording: Sendable {
    /// All that comes before the media data, ready for AVPlayer.
    public let head: Data
    /// Of the whole file.
    public let length: Int64
}

enum MP4Boxes {
    nonisolated(nonsending) static func splitRecording(_ read: (_ offset: Int64, _ count: Int) async throws -> (data: Data, total: Int64)) async throws -> SplitRecording? {
        guard let start = try await splitDataStart(read) else { return nil }
        let (head, total) = try await read(0, Int(start))
        return SplitRecording(head: withoutEmptySyncTables(head), length: total)
    }

    /// Hides sync sample tables without entries. These recordings have one on
    /// the audio track; it says there is no sample to start decoding from, so
    /// AVPlayer stays silent after a seek. No table means any sample will do.
    static func withoutEmptySyncTables(_ head: Data) -> Data {
        var head = head
        var ranges = [0..<head.count]
        while let range = ranges.popLast() {
            var offset = range.lowerBound
            while offset + 16 <= range.upperBound {
                let size = Int(integer(head[offset..<offset + 4]))
                guard size >= 8, offset + size <= range.upperBound else { break }
                switch String(decoding: head[offset + 4..<offset + 8], as: UTF8.self) {
                case "moov", "trak", "mdia", "minf", "stbl":
                    ranges.append(offset + 8..<offset + size)
                case "stss" where integer(head[offset + 12..<offset + 16]) == 0:
                    head.replaceSubrange(offset + 4..<offset + 8, with: Data("free".utf8))
                default: break
                }
                offset += size
            }
        }
        return head
    }

    /// Where the first data box starts when another one follows it, read
    /// without the media in between; nil for any other file.
    private nonisolated(nonsending) static func splitDataStart(_ read: (_ offset: Int64, _ count: Int) async throws -> (data: Data, total: Int64)) async throws -> Int64? {
        var (window, total) = try await read(0, windowSize)
        var windowStart: Int64 = 0
        var offset: Int64 = 0
        var dataStart: Int64?
        while offset + 16 <= total {
            if offset + 16 > windowStart + Int64(window.count) {
                window = try await read(offset, windowSize).data
                windowStart = offset
            }
            let header = window.dropFirst(Int(offset - windowStart)).prefix(16)
            let type = String(decoding: header.dropFirst(4).prefix(4), as: UTF8.self)
            if let dataStart { return type == "mdat" ? dataStart : nil }
            if type == "mdat" { dataStart = offset }
            let size = switch integer(header.prefix(4)) {
            case 0: total - offset
            case 1: integer(header.suffix(8))
            case let size: size
            }
            guard size >= 8 else { return nil }
            offset += size
        }
        return nil
    }

    /// Takes in the small boxes around the big ones with one read.
    private static let windowSize = 1024

    private static func integer(_ bytes: Data) -> Int64 {
        Int64(truncatingIfNeeded: bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
}
