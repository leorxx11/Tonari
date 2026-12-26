import SwiftUI
import UIKit

typealias NativeImage = UIImage

extension Image {
    init(native image: NativeImage) {
        self.init(uiImage: image)
    }
}

extension Color {
    /// Behind a picture still loading.
    static let imageBackground = Color(.secondarySystemBackground)
}
