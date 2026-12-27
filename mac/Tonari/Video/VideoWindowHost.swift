import AppKit
import Observation
import SwiftUI

/// The AppKit window around the video, for what a SwiftUI scene can't ask of
/// it: keeping the picture's ratio, full screen and hiding the window's
/// buttons with the controls.
@Observable
final class VideoWindowHost {
    private(set) var isFullScreen = false
    private(set) var closings = 0
    @ObservationIgnored private(set) weak var window: NSWindow?
    @ObservationIgnored private var videoSize: CGSize?

    func attach(_ window: NSWindow) {
        self.window = window
        window.backgroundColor = .black
        // The buttons of an inactive window vanish on black in light mode.
        window.appearance = NSAppearance(named: .darkAqua)
        fit(videoSize)
    }

    func willClose() {
        closings += 1
    }

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }

    /// Takes the picture's shape at about the size the window had, whole on
    /// its screen.
    func fit(_ size: CGSize?) {
        videoSize = size
        guard let window, let size, !isFullScreen else { return }
        let ratio = size.width / size.height
        let screen = (window.screen ?? .main!).visibleFrame
        let old = window.frame
        let width = min((old.width * old.height * ratio).squareRoot(), screen.width, screen.height * ratio).rounded()
        let height = (width / ratio).rounded()
        window.contentAspectRatio = size
        window.setFrame(CGRect(
            x: min(max(old.midX - width / 2, screen.minX), screen.maxX - width),
            y: min(max(old.midY - height / 2, screen.minY), screen.maxY - height),
            width: width, height: height
        ), display: true)
    }

    /// Full screen fills the screen, whatever its shape; setting increments
    /// is how AppKit drops a window's ratio.
    func willEnterFullScreen() {
        isFullScreen = true
        window!.contentResizeIncrements = CGSize(width: 1, height: 1)
    }

    func didExitFullScreen() {
        isFullScreen = false
        fit(videoSize)
    }

    func showButtons(_ shown: Bool) {
        window?.standardWindowButton(.closeButton)?.superview?.animator().alphaValue = shown || isFullScreen ? 1 : 0
    }
}

/// Reports the window it is put in.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(found) }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        private let found: (NSWindow) -> Void

        init(_ found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // The window is still being put together around this view.
            Task { found(window) }
        }
    }
}
