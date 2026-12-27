import AVFoundation
import MDKPlayer
import MetalKit
import SwiftUI

/// The picture of whichever engine is playing, at its own ratio.
struct VideoPicture: View {
    let host: VideoWindowHost

    @Environment(VideoController.self) private var video

    var body: some View {
        Group {
            if let renderer = video.renderer {
                RendererSurface(renderer: renderer).id(Surface(renderer: ObjectIdentifier(renderer), closings: host.closings))
            } else if let player = video.engine as? SystemVideoPlayer {
                LayerSurface(player: player).id(ObjectIdentifier(player))
            }
        }
        .aspectRatio(video.videoSize.map { $0.width / $0.height } ?? 16 / 9, contentMode: .fit)
    }

    /// An `MTKView` never draws again once its window has closed, though the
    /// window comes back with the same views: each closing takes a new one.
    private struct Surface: Hashable {
        let renderer: ObjectIdentifier
        let closings: Int
    }
}

private struct RendererSurface: NSViewRepresentable {
    let renderer: VideoRenderer

    func makeNSView(context: Context) -> MTKView {
        let view = renderer.makeView()
        // Paused, it would stay black until the video plays on.
        Task { view.draw() }
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {}
}

private struct LayerSurface: NSViewRepresentable {
    let player: SystemVideoPlayer

    func makeNSView(context: Context) -> LayerView { LayerView(player.layer) }

    func updateNSView(_ view: LayerView, context: Context) {}

    final class LayerView: NSView {
        private let picture: AVPlayerLayer

        init(_ picture: AVPlayerLayer) {
            self.picture = picture
            super.init(frame: .zero)
            wantsLayer = true
            layer!.addSublayer(picture)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            // A bare layer would otherwise animate to its new size on its own.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            CATransaction.commit()
        }
    }
}
