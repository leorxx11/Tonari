import AVKit
import SwiftUI
import TonariCore

/// A FANZA trailer or a chobit video in a window of its own; it stays out of
/// the play history and off the lock screen's controls.
final class PreviewVideo {
    let player: AVPlayer

    init(url: URL) {
        player = AVPlayer(url: url)
    }

    func toggle() {
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }
}

extension MainWindow {
    func playPreview(_ url: URL, yielding nowPlaying: NowPlaying) {
        nowPlaying.yieldToPreview()
        preview = PreviewVideo(url: url)
    }
}

/// The preview in a window that keeps the picture's shape, so resizing scales
/// the picture and never leaves black around it. Esc closes it.
struct PreviewWindow: View {
    @Environment(MainWindow.self) private var mainWindow
    @Environment(PlaybackController.self) private var audio
    @Environment(VideoController.self) private var video
    @State private var host = VideoWindowHost()

    var body: some View {
        ZStack {
            Color.black
            if let preview = mainWindow.preview {
                PreviewPicture(player: preview.player)
                    .id(ObjectIdentifier(preview))
                    .onAppear { preview.player.play() }
                    .onDisappear { preview.player.pause() }
                    .onReceive(preview.player.publisher(for: \.currentItem?.presentationSize)) { size in
                        // Zero until the video has loaded.
                        if let size, size != .zero { host.fit(size) }
                    }
            }
        }
        .frame(minWidth: 460, minHeight: 260)
        .ignoresSafeArea()
        .background {
            Button("关闭", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
        .background(WindowReader(found: host.attach))
        // The player's own button goes full screen.
        .windowFullScreenBehavior(.disabled)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if note.object as? NSWindow === host.window { close() }
        }
        // The bar or a media key can start either player meanwhile.
        .onChange(of: audio.isPlaying || video.isPlaying) { _, playing in if playing { close() } }
    }

    private func close() {
        mainWindow.preview = nil
    }
}

private struct PreviewPicture: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = false
        view.updatesNowPlayingInfoCenter = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

/// Plays a FANZA work's trailer: a fresh signed link each time, checked
/// before the player opens since its CDN serves only Japanese IPs.
struct FanzaPreviewButton: View {
    let cid: String
    let hasMovie: Bool
    var kind = PillButtonStyle.Kind.plain

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(NowPlaying.self) private var nowPlaying
    @State private var loading = false

    var body: some View {
        Button(action: play) {
            // The label keeps its width while the spinner stands in.
            Label(hasMovie ? "预览" : "没有预览", systemImage: "film")
                .opacity(loading ? 0 : 1)
                .overlay { if loading { spinner } }
        }
        .buttonStyle(PillButtonStyle(kind: kind))
        .disabled(!hasMovie || loading)
    }

    /// A spinner is drawn for the window's background, which the solid button inverts.
    @ViewBuilder private var spinner: some View {
        let spinner = ProgressView().controlSize(.small)
        if kind == .solid { spinner.colorInvert() } else { spinner }
    }

    private func play() {
        loading = true
        Task {
            do {
                let url = try await TonariServer.configured().sampleURL(cid)
                try await Fanza.checkSample(url)
                window.playPreview(url, yielding: nowPlaying)
            } catch {
                model.notices.show(error.localizedDescription, .failure)
            }
            loading = false
        }
    }
}
