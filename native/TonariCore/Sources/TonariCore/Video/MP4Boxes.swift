import Foundation

/// The top-level boxes of an mp4, read without the media in between.
enum MP4Boxes {
    /// Whether the media data comes as one box after another. Some live
    /// recordings hold thousands; FFmpeg walks them all, a request each over
    /// the network, to open the file and again on every seek.
    nonisolated(nonsending) static func splitsData(_ read: (_ offset: Int64, _ count: Int) async throws -> (data: Data, total: Int64)) async throws -> Bool {
        var (window, total) = try await read(0, windowSize)
        var windowStart: Int64 = 0
        var offset: Int64 = 0
        var previous = ""
        while offset + 16 <= total {
            if offset + 16 > windowStart + Int64(window.count) {
                window = try await read(offset, windowSize).data
                windowStart = offset
            }
            let header = window.dropFirst(Int(offset - windowStart)).prefix(16)
            let type = String(decoding: header.dropFirst(4).prefix(4), as: UTF8.self)
            if previous == "mdat" { return type == "mdat" }
            previous = type
            let size = switch integer(header.prefix(4)) {
            case 0: total - offset
            case 1: integer(header.suffix(8))
            case let size: size
            }
            guard size >= 8 else { return false }
            offset += size
        }
        return false
    }

    /// Takes in the small boxes around the big ones with one read.
    private static let windowSize = 1024

    private static func integer(_ bytes: Data) -> Int64 {
        Int64(truncatingIfNeeded: bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
}
