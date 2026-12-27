import AppKit
import SwiftUI

typealias NativeImage = NSImage

extension Image {
    init(native image: NativeImage) {
        self.init(nsImage: image)
    }
}

extension Color {
    /// Behind a picture still loading.
    static let imageBackground = Color(nsColor: .quaternarySystemFill)
}

extension NSImage {
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    @concurrent
    nonisolated func byPreparingForDisplay() async -> NSImage? {
        guard let picture = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await byPreparingThumbnail(ofSize: CGSize(width: picture.width, height: picture.height))
    }

    /// The image decoded and scaled to `size` in pixels, off the main thread.
    @concurrent
    nonisolated func byPreparingThumbnail(ofSize size: CGSize) async -> NSImage? {
        let context = CGContext(
            data: nil, width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        guard let context, let picture = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return NSImage(cgImage: context.makeImage()!, size: size)
    }
}
