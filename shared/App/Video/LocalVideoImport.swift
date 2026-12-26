import Foundation
import TonariCore
import UniformTypeIdentifiers

/// Videos picked in Files are copied in, as the Flutter build did, under
/// `videos/<uuid>/<name>`, so they play without the original's permission.
enum LocalVideoImport {
    static let contentTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie]
        + ["mkv", "webm", "ts", "m4v"].compactMap { UTType(filenameExtension: $0) }

    @concurrent
    static func adopt(_ url: URL) async throws -> PlayableVideo {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let relative = "videos/\(UUID().uuidString.lowercased())/\(url.lastPathComponent)"
        let target = URL.appData.appending(path: relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: target)
        let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return PlayableVideo(localPath: relative, fileName: url.lastPathComponent, size: size)
    }

    /// Deletes an imported copy with the folder made for it.
    static func discard(_ relativePath: String) {
        let folder = URL.appData.appending(path: relativePath).deletingLastPathComponent()
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            DiagnosticLog.shared.write("video", "discard_failed", ["path": relativePath, "error": "\(error)"])
        }
    }
}
