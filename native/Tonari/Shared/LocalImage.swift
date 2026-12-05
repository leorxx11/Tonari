import ImageIO
import SwiftUI
import UIKit

/// Image stored under Documents (paths like `images/RJ01234567/main.jpg`),
/// decoded off the main thread at the size it is shown and cached. Without
/// one, a gradient picked by `seed` (the work's RJ number) stands in.
struct LocalImage: View {
    let path: String?
    var seed: String?
    var contentMode = ContentMode.fill

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = image ?? ThumbnailCache.shared.anySize(path: path) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else if path == nil || failed {
                    CoverPlaceholder(seed: seed)
                } else {
                    // Still decoding: a gradient here would flash across every cell of a scrolling grid.
                    Color(.secondarySystemBackground)
                }
            }
            .task(id: TaskKey(path: path, width: proxy.size.width, generation: ThumbnailCache.shared.generation)) {
                image = await ThumbnailCache.shared.image(path: path, size: proxy.size, scale: displayScale)
                failed = image == nil
            }
        }
        .clipped()
    }

    private struct TaskKey: Hashable {
        let path: String?
        let width: CGFloat
        let generation: Int
    }
}

/// One of a few soft gradients with a light bloom, the same for a work every launch.
struct CoverPlaceholder: View {
    let seed: String?

    private static let palettes: [[Color]] = [
        [Color(red: 0.953, green: 0.776, blue: 0.788), Color(red: 0.718, green: 0.412, blue: 0.490), Color(red: 0.369, green: 0.227, blue: 0.361)],
        [Color(red: 0.812, green: 0.890, blue: 0.945), Color(red: 0.494, green: 0.635, blue: 0.788), Color(red: 0.247, green: 0.302, blue: 0.471)],
        [Color(red: 0.965, green: 0.886, blue: 0.753), Color(red: 0.847, green: 0.635, blue: 0.424), Color(red: 0.486, green: 0.310, blue: 0.227)],
        [Color(red: 0.851, green: 0.918, blue: 0.859), Color(red: 0.525, green: 0.702, blue: 0.573), Color(red: 0.239, green: 0.369, blue: 0.310)],
        [Color(red: 0.902, green: 0.839, blue: 0.949), Color(red: 0.647, green: 0.545, blue: 0.788), Color(red: 0.310, green: 0.239, blue: 0.447)],
    ]

    var body: some View {
        let colors = Self.palettes[(seed ?? "").unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.palettes.count]
        LinearGradient(colors: colors, startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.75, y: 1))
            .overlay {
                EllipticalGradient(colors: [.white.opacity(0.35), .clear], center: UnitPoint(x: 0.7, y: 0.3), endRadiusFraction: 0.45)
            }
    }
}

/// Full-width image at its natural aspect ratio, for inline pictures.
struct FittedLocalImage: View {
    let path: String

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color(.secondarySystemBackground).aspectRatio(16 / 9, contentMode: .fit)
            }
        }
        .task(id: "\(path)#\(ThumbnailCache.shared.generation)") {
            image = await ThumbnailCache.shared.fitted(path: path, width: 440, scale: displayScale)
        }
    }
}

@Observable
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    /// Bumped when images on disk are replaced, so views reload them.
    private(set) var generation = 0
    @ObservationIgnored private var keys: Set<String> = []
    @ObservationIgnored private var sizes: [String: CGSize] = [:]

    /// Drops cached thumbnails of files under `prefix`, e.g. `images/RJ01234567/`.
    func evict(prefix: String) {
        for key in keys where key.hasPrefix(prefix) {
            cache.removeObject(forKey: key as NSString)
            keys.remove(key)
        }
        for path in sizes.keys where path.hasPrefix(prefix) {
            sizes[path] = nil
        }
        generation += 1
    }

    /// Whatever size of `path` was prepared last, to show while the right
    /// size decodes, e.g. the library thumbnail on the way into a detail page.
    func anySize(path: String?) -> UIImage? {
        path.flatMap { cache.object(forKey: $0 as NSString) }
    }

    /// Pixel size of an image under Documents, read from its header alone.
    func pixelSize(path: String) -> CGSize? {
        if let size = sizes[path] { return size }
        let url = URL.documentsDirectory.appending(path: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let size = CGSize(width: width, height: height)
        sizes[path] = size
        return size
    }

    func fitted(path: String, width: CGFloat, scale: CGFloat) async -> UIImage? {
        let url = URL.documentsDirectory.appending(path: path)
        guard let source = UIImage(contentsOfFile: url.path) else { return nil }
        let height = width * source.size.height / source.size.width
        return await image(path: path, size: CGSize(width: width, height: height), scale: scale)
    }

    func image(path: String?, size: CGSize, scale: CGFloat) async -> UIImage? {
        guard let path, size.width > 0, size.height > 0 else { return nil }
        let key = "\(path)@\(Int(size.width * scale))x\(Int(size.height * scale))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let url = URL.documentsDirectory.appending(path: path)
        guard let source = UIImage(contentsOfFile: url.path) else { return nil }
        // Aspect-fill target so a cropped thumbnail stays sharp.
        let factor = max(size.width / source.size.width, size.height / source.size.height) * scale
        let target = CGSize(width: source.size.width * factor, height: source.size.height * factor)
        guard let thumbnail = await source.byPreparingThumbnail(ofSize: target) else { return nil }
        cache.setObject(thumbnail, forKey: key)
        cache.setObject(thumbnail, forKey: path as NSString)
        keys.insert(key as String)
        keys.insert(path)
        return thumbnail
    }
}
