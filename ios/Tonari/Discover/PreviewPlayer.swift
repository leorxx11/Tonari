import AVKit
import TonariCore
import UIKit

/// A preview video opens in the system player; leaving the app pauses it.
extension SamplePlayer {
    func play(_ video: ChobitSample.Video, yielding nowPlaying: NowPlaying) {
        stop()
        Self.present(video.url, yielding: nowPlaying)
    }

    /// Full screen in the system player, like a trailer; it stays out of
    /// the play history.
    static func present(_ url: URL, yielding nowPlaying: NowPlaying) {
        nowPlaying.yieldToPreview()
        let controller = AVPlayerViewController()
        let preview = AVPlayer(url: url)
        preview.audiovisualBackgroundPlaybackPolicy = .pauses
        controller.player = preview
        // A preview is watched and closed; it shouldn't float on after.
        controller.allowsPictureInPicturePlayback = false
        controller.updatesNowPlayingInfoCenter = false
        let scene = UIApplication.shared.connectedScenes.first as! UIWindowScene
        var top = scene.keyWindow!.rootViewController!
        while let presented = top.presentedViewController { top = presented }
        top.present(controller, animated: true) { controller.player?.play() }
    }
}
