import Foundation

/// Saves covers and sample images, straight from each site's image host.
public struct ImageDownloader: Sendable {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
    }

    /// DLsite's image host expects a DLsite referer.
    public func download(_ url: URL, to target: URL) async throws {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://www.dlsite.com/", forHTTPHeaderField: "Referer")
        let (temp, response) = try await session.download(for: request)
        let status = (response as! HTTPURLResponse).statusCode
        guard status == 200 else { throw MetadataEnrichment.Failure("下载图片失败 \(status)：\(url.lastPathComponent)") }
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.moveItem(at: temp, to: target)
    }
}
