import SwiftUI
import TonariCore

/// How a card frames a work's cover: DLsite's 4:3, or upright at the
/// shape of a FANZA poster on FANZA's own wall.
enum CoverShape {
    case landscape, poster

    var aspectRatio: CGFloat {
        switch self {
        case .landscape: 4 / 3
        case .poster: 1032 / 1468
        }
    }
}

/// A work's main image filling the frame it's given. A FANZA poster in a
/// wider frame sits whole in the middle, its sides a blur of itself.
struct WorkArtwork: View {
    let productId: String
    let path: String?
    var shape = CoverShape.landscape

    var body: some View {
        if shape == .landscape, Catalog.of(productId) == .fanza, let path {
            ZStack {
                LocalImage(path: path).blur(radius: 12, opaque: true)
                LocalImage(path: path, contentMode: .fit)
            }
        } else {
            LocalImage(path: path, seed: productId)
        }
    }
}

extension WorkArtwork {
    init(work: Work, shape: CoverShape = .landscape) {
        self.init(productId: work.productId, path: work.mainImageLocalPath, shape: shape)
    }
}
