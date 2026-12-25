import AVFoundation
import CoreImage
import MDKPlayer
import SwiftUI
import TonariCore

/// AVPlayer as a video engine. It goes by an mp4's sample tables alone, so it
/// opens and seeks in recordings whose data is split into thousands of boxes,
/// which FFmpeg, and mdk with it, has to walk one by one.
final class SystemVideoPlayer: VideoEngine {
    /// Shows the picture; the view on screen takes it in.
    let layer = AVPlayerLayer()
    private let player = AVPlayer()
    private var headers: [String: String] = [:]
    /// The file the next `open` plays.
    var recording: SplitRecording!
    private var loader: SplitRecordingLoader?
    private(set) var pictureSize: CGSize?
    private var ended = false
    private var pendingSeeks = 0
    private var stateHandler: (@Sendable (MDKPlayer.State) -> Void)?
    private var statusHandler: (@Sendable (MDKPlayer.MediaStatus) -> Void)?
    private var reportedState = MDKPlayer.State.stopped
    private var reportedStatus: MDKPlayer.MediaStatus = []
    private var playerObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var endTask: Task<Void, Never>?

    init() {
        // As with mdk, the sound goes on in the background, and AirPlay only
        // takes the sound: the link needs headers a receiver doesn't get.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player.allowsExternalPlayback = false
        layer.player = player
        playerObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.report() }
        }
    }

    /// The layer may stay on screen until SwiftUI's next update.
    func close() {
        endTask?.cancel()
        itemObservation = nil
        playerObservation = nil
        player.replaceCurrentItem(with: nil)
        loader?.close()
    }

    func onStateChanged(_ handler: @escaping @Sendable (MDKPlayer.State) -> Void) {
        stateHandler = handler
    }

    func onMediaStatus(_ handler: @escaping @Sendable (MDKPlayer.MediaStatus) -> Void) {
        statusHandler = handler
    }

    func setHTTPHeaders(_ headers: [(name: String, value: String)]) {
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.name, $0.value) })
    }

    // MARK: - Playback

    func open(_ url: String, from position: Int64) async -> Bool {
        player.pause()
        ended = false
        loader?.close()
        let loader = SplitRecordingLoader(recording, url: URL(string: url)!, headers: headers)
        self.loader = loader
        let item = AVPlayerItem(asset: loader.asset)
        let (statuses, continuation) = AsyncStream.makeStream(of: AVPlayerItem.Status.self)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            continuation.yield(item.status)
            Task { @MainActor in self?.report() }
        }
        endTask?.cancel()
        endTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                self?.ended = true
                self?.report()
            }
        }
        player.replaceCurrentItem(with: item)
        var ready = false
        for await status in statuses where status != .unknown {
            ready = status == .readyToPlay
            break
        }
        guard ready else { return false }
        if position > 0 {
            await item.seek(to: Self.time(position), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        guard !Task.isCancelled else { return false }
        pictureSize = item.presentationSize
        return true
    }

    var state: MDKPlayer.State {
        get { player.timeControlStatus == .paused ? .paused : .playing }
        set {
            guard newValue == .playing else { return player.pause() }
            // Like mdk, playing again after the end starts over.
            if ended { seek(toMs: 0) { _ in } }
            player.play()
        }
    }

    func seek(toMs position: Int64, done: @escaping @Sendable (Int64) -> Void) {
        ended = false
        pendingSeeks += 1
        report()
        player.seek(to: Self.time(position), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                self?.pendingSeeks -= 1
                self?.report()
                done(finished ? position : -1)
            }
        }
    }

    var positionMs: Int64 { Self.ms(player.currentTime()) }

    var durationMs: Int64 { Self.ms(player.currentItem!.duration) }

    var bufferedMs: Int64 {
        let now = player.currentTime()
        let loaded = player.currentItem?.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(now) }
        return loaded.map { Self.ms($0.end - now) } ?? 0
    }

    var playbackRate: Float {
        get { player.defaultRate }
        set {
            player.defaultRate = newValue
            if state == .playing { player.rate = newValue }
        }
    }

    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }

    var formats: [String: String] {
        ["codec": "system", "video": pictureSize.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none"]
    }

    func snapshot(to url: URL) async -> Bool {
        guard let buffer = layer.displayedPixelBuffer() else { return false }
        let image = CIImage(cvPixelBuffer: buffer)
        try! CIContext().writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return true
    }

    // MARK: - Reporting

    private func report() {
        let state = state
        if state != reportedState {
            reportedState = state
            stateHandler?(state)
        }
        var status: MDKPlayer.MediaStatus = switch player.currentItem?.status {
        case .readyToPlay: .loaded
        case .failed: .invalid
        default: .loading
        }
        if pendingSeeks > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate { status.insert(.buffering) }
        if ended { status.insert(.end) }
        if status != reportedStatus {
            reportedStatus = status
            statusHandler?(status)
        }
    }

    private static func time(_ ms: Int64) -> CMTime { CMTime(value: ms, timescale: 1000) }

    private static func ms(_ time: CMTime) -> Int64 { Int64(time.seconds * 1000) }
}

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
