import AVFoundation
import SwiftUI

struct SystemVideoSurface: UIViewRepresentable {
    let player: SystemVideoPlayer

    func makeUIView(context: Context) -> LayerView {
        LayerView(player.layer)
    }

    func updateUIView(_ view: LayerView, context: Context) {}

    final class LayerView: UIView {
        private let picture: AVPlayerLayer

        init(_ picture: AVPlayerLayer) {
            self.picture = picture
            super.init(frame: .zero)
            backgroundColor = .black
            layer.addSublayer(picture)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            // A bare layer would otherwise animate to its new size on its own.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            CATransaction.commit()
        }
    }
}
