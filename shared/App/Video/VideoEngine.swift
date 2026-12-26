import Foundation
import MDKPlayer

/// What the video controller needs of a player. mdk plays nearly everything;
/// `SystemVideoPlayer` takes the files mdk can't seek in, and reports in mdk's
/// terms.
protocol VideoEngine: AnyObject, Sendable {
    var state: MDKPlayer.State { get set }
    var positionMs: Int64 { get }
    var durationMs: Int64 { get }
    /// How far past the position the media is loaded.
    var bufferedMs: Int64 { get }
    var playbackRate: Float { get set }
    var volume: Float { get set }
    var pictureSize: CGSize? { get }
    /// The formats, for the log.
    var formats: [String: String] { get }

    func onStateChanged(_ handler: @escaping @Sendable (MDKPlayer.State) -> Void)
    func onMediaStatus(_ handler: @escaping @Sendable (MDKPlayer.MediaStatus) -> Void)
    func setHTTPHeaders(_ headers: [(name: String, value: String)])
    /// Resolves once the media is loaded and paused at `position`; false when
    /// it can't be opened.
    func open(_ url: String, from position: Int64) async -> Bool
    /// `done` gets the time landed on, negative when the seek didn't finish.
    func seek(toMs position: Int64, done: @escaping @Sendable (Int64) -> Void)
    /// Writes the picture on screen as a PNG; false when there is none.
    func snapshot(to url: URL) async -> Bool
}

extension MDKPlayer: VideoEngine {
    var pictureSize: CGSize? {
        videoInfo.map { CGSize(width: $0.width, height: $0.height) }
    }

    var formats: [String: String] {
        [
            "codec": videoInfo?.codec ?? "none",
            "video": videoInfo.map { "\($0.width)x\($0.height) \($0.frameRate)fps \($0.pixelFormat)" } ?? "none",
            "audio": audioInfo.map { "\($0.codec) \($0.bitRate / 1000)kbps \($0.sampleRate)Hz \($0.channels)ch" } ?? "none",
        ]
    }
}
