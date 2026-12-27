import SwiftUI
import TonariCore

/// A DLsite or chobit image, from the URL cache whenever it holds one:
/// these images don't change, so once fetched they're never asked for
/// again, even when the server's cache headers would have it revalidated.
/// Clearing DLsite's online cache in storage drops them.
///
/// Decoded images are also kept in memory: a lazy stack rebuilds a row that
/// scrolls back in, and a row whose image arrives a frame late first lays
/// out at the placeholder's height, shifting the page.
struct RemoteImage<Content: View, Placeholder: View>: View {
    let url: URL
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: NativeImage?

    init(url: URL, @ViewBuilder content: @escaping (Image) -> Content, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.content = content
        self.placeholder = placeholder
        _image = State(initialValue: RemoteImages.memory.object(forKey: url as NSURL))
    }

    var body: some View {
        // ZStack stays a concrete view even when placeholder is EmptyView;
        // Group distributes .task over its children, so an outer conditional
        // view (if / if-let) in an overlay would apply it to zero views.
        ZStack {
            if let image { content(Image(native: image)) } else { placeholder() }
        }
        .task(id: url) {
            if let cached = RemoteImages.memory.object(forKey: url as NSURL) { return image = cached }
            image = nil
            image = await RemoteImages.image(url)
        }
    }
}

enum RemoteImages {
    static let memory = {
        let cache = NSCache<NSURL, NativeImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    /// The image at `url`, from memory, else fetched and kept there.
    static func image(_ url: URL) async -> NativeImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        guard let loaded = await load(url) else { return nil }
        let bitmap = loaded.cgImage!
        memory.setObject(loaded, forKey: url as NSURL, cost: bitmap.bytesPerRow * bitmap.height)
        return loaded
    }

    /// Decoded off the main thread, ready to draw.
    @concurrent
    private static func load(_ url: URL) async -> NativeImage? {
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let image = NativeImage(data: data) else {
                URLCache.shared.removeCachedResponse(for: request)
                let status = (response as! HTTPURLResponse).statusCode
                DiagnosticLog.shared.write("discover", "image_unreadable", ["url": url.absoluteString, "status": status, "bytes": data.count])
                return nil
            }
            return await image.byPreparingForDisplay()
        } catch {
            DiagnosticLog.shared.write("discover", "image_failed", ["url": url.absoluteString, "error": "\(error)"])
            return nil
        }
    }
}
