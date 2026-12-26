import MDKPlayer
import MetalKit
import SwiftUI

struct VideoSurface: UIViewRepresentable {
    let renderer: VideoRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = renderer.makeView()
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}
}
