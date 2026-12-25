import AVFoundation
import MDKPlayer
import MediaPlayer
import TonariCore
import UIKit

/// The app's video player, an engine of its own beside the audio player. One of
/// the two is "in front" (mini player, lock screen, sleep timer); starting
/// either pauses the other. Videos resume where they were left, saved in
/// the play history the way the Flutter build did.
@Observable
final class VideoController: SleepTarget {
    private(set) var video: PlayableVideo?
    /// The library row for the current video, when it has one: custom
    /// title, cover, favorite.
    private(set) var libraryItem: VideoItem?
    /// The title, second line, cover and work the video shows.
    private(set) var label: VideoLabel?
    /// The 115 folders the video was opened from, to find it again.
    private(set) var origin: [RemoteEntry]?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var isBuffering = false
    private(set) var positionMs = 0
    private(set) var bufferedMs = 0
    private(set) var durationMs = 0
    private(set) var rate: Float = 1
    /// Active while long-pressing the picture; nil returns to `rate`.
    private(set) var temporaryRate: Float?
    /// Pixel size of the picture, for laying it out at its own ratio.
    private(set) var videoSize: CGSize?
    /// Playing 115's transcode instead of the file itself; remembered per
    /// video, since a file that won't open never will.
    private(set) var usesTranscode = false
    /// The last failure was the file itself, which 115's transcode may get past.
    private(set) var offersTranscode = false
    /// The transcode asked for isn't made yet; stays while checking again.
    private(set) var transcoding: P115Transcode? {
        didSet { if transcoding == nil { transcodeQueue = nil } }
    }
    private(set) var transcodeQueue: P115Transcode.Queue?
    /// Replaced when a released engine is rebuilt, or when the next file takes
    /// the other kind; the surface re-attaches.
    private(set) var engine: (any VideoEngine)?
    /// Draws an mdk engine's frames; created with it and dropped after it.
    private(set) var renderer: VideoRenderer?
    var errorMessage: String?

    var hasCurrent: Bool { video != nil }
    var title: String { label?.title ?? "" }
    var detail: String { label?.detail ?? "" }
    var cover: String? { label?.cover }
    var workId: String? { label?.workId }

    /// Set while this player owns Now Playing and the remote commands.
    @ObservationIgnored var isFront = false
    /// Called before a video starts, so the audio player steps aside.
    @ObservationIgnored var willPlay: (() -> Void)?

    @ObservationIgnored private let store: PlaybackStore
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private var libraryTask: Task<Void, Never>?
    @ObservationIgnored private let sleep: SleepTimer
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var expiresAt: Date?
    /// The imported folder a `folder` video plays from, held open meanwhile.
    @ObservationIgnored private var scopedFolder: URL?
    /// When the stream was last reopened after breaking off.
    @ObservationIgnored private var reopenedAt: Date?
    @ObservationIgnored private var pausedByUser = true
    @ObservationIgnored private var seekingUntil: Date?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var lastTick: Date?
    /// Seconds played since the last save, for the work's playing time.
    @ObservationIgnored private var watched: TimeInterval = 0
    @ObservationIgnored private var lastStatus: MDKPlayer.MediaStatus = []
    @ObservationIgnored private var artwork: (path: String, artwork: MPMediaItemArtwork)?

    /// Paused in the background this long, the engine is let go (as the
    /// Flutter build did); playing again reopens it where it was.
    private static let releaseAfter: Duration = .seconds(600)

    init(database: AppDatabase, sleep: SleepTimer) {
        store = PlaybackStore(database: database)
        self.database = database
        self.sleep = sleep
        observeApp()
        restore()
    }

    /// Brings back the video watched last, paused; nothing opens until play,
    /// since its 115 link has to be fetched anyway.
    private func restore() {
        guard let last = try! store.lastPlayedVideo() else { return }
        video = last.video
        usesTranscode = Self.transcodedVideos.contains(last.video.id)
        observeLibrary()
        positionMs = last.positionMs
        durationMs = last.durationMs
        DiagnosticLog.shared.write("video", "restore", ["positionMs": positionMs])
    }

    // MARK: - Transport

    func play(_ video: PlayableVideo, origin: [RemoteEntry]? = nil, fromStart: Bool = false) {
        willPlay?()
        if self.video?.id == video.id {
            if let origin { self.origin = origin }
            if fromStart { seek(to: 0) }
            play()
            return
        }
        saveProgress()
        self.video = video
        self.origin = origin
        observeLibrary()
        try! store.recordVideo(video)
        let resume = fromStart ? 0 : try! store.videoResumeMs(video)
        positionMs = resume
        durationMs = 0
        videoSize = nil
        reopenedAt = nil
        transcoding = nil
        usesTranscode = Self.transcodedVideos.contains(video.id)
        DiagnosticLog.shared.write("video", "play", ["file": video.fileName, "source": video.sourceKind, "resumeMs": resume])
        load(from: resume, andPlay: true)
    }

    func play() {
        willPlay?()
        pausedByUser = false
        releaseTask?.cancel()
        if engine == nil || linkExpiring {
            load(from: positionMs, andPlay: true)
        } else {
            engine!.state = .playing
        }
    }

    func pause() {
        pausedByUser = true
        engine?.state = .paused
        saveProgress()
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func seek(to ms: Int) {
        positionMs = max(0, durationMs > 0 ? min(ms, durationMs) : ms)
        // The clock keeps reporting the old time for a moment after a seek.
        seekingUntil = .now.addingTimeInterval(0.6)
        let target = positionMs
        let requested = Date.now
        engine?.seek(toMs: Int64(target)) { result in
            DiagnosticLog.shared.write("video", "seek", [
                "targetMs": target, "result": result, "tookMs": Int(Date.now.timeIntervalSince(requested) * 1000),
            ])
        }
        // A paused picture still has to show where the seek landed.
        renderer?.isRunning = true
        publishNowPlaying()
    }

    func skip(seconds: Int) {
        seek(to: positionMs + seconds * 1000)
    }

    /// Reopens the current 115 video as its transcode or as the file,
    /// carrying on from where it is.
    func setTranscode(_ on: Bool) {
        usesTranscode = on
        transcoding = nil
        var remembered = Self.transcodedVideos
        if on { remembered.insert(video!.id) } else { remembered.remove(video!.id) }
        UserDefaults.standard.set(Array(remembered), forKey: Self.transcodedKey)
        reopenedAt = nil
        DiagnosticLog.shared.write("video", "transcode", ["on": on])
        load(from: positionMs, andPlay: !pausedByUser)
    }

    /// Follows 115's queue while the player is open, and opens the video once
    /// its transcode has left the queue.
    func watchTranscode() async {
        while !Task.isCancelled, let transcoding {
            do {
                transcodeQueue = try await P115Client.shared.transcodeQueue(transcoding)
                try Task.checkCancellation()
                if transcodeQueue == nil, !isLoading { load(from: positionMs, andPlay: true) }
            } catch is CancellationError {
                return
            } catch {
                DiagnosticLog.shared.write("video", "transcode_queue_error", ["error": "\(error)"])
            }
            try? await Task.sleep(for: Self.transcodeCheckEvery)
        }
    }

    func accelerateTranscode() async {
        do {
            try await P115Client.shared.accelerate(transcoding!)
            load(from: positionMs, andPlay: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static let transcodeCheckEvery: Duration = .seconds(20)
    private static let transcodedKey = "video.transcoded"

    private static var transcodedVideos: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: transcodedKey) ?? [])
    }

    func setRate(_ rate: Float) {
        self.rate = rate
        if temporaryRate == nil { engine?.playbackRate = rate }
        publishNowPlaying()
    }

    func setTemporaryRate(_ rate: Float?) {
        temporaryRate = rate
        engine?.playbackRate = rate ?? self.rate
    }

    var volume: Float {
        get { engine?.volume ?? 1 }
        set { engine?.volume = newValue }
    }

    /// Ends the video session: progress saved, engine and mini player gone.
    func close() {
        saveProgress()
        releaseFolder()
        loadTask?.cancel()
        clock?.cancel()
        releaseEngine()
        libraryTask?.cancel()
        video = nil
        libraryItem = nil
        label = nil
        origin = nil
        isBuffering = false
        bufferedMs = 0
        temporaryRate = nil
        transcoding = nil
        publishNowPlaying()
    }

    // MARK: - Loading

    private var linkExpiring: Bool {
        expiresAt.map { Date.now > $0.addingTimeInterval(-120) } ?? false
    }

    private func load(from startMs: Int, andPlay: Bool) {
        loadTask?.cancel()
        isLoading = true
        isBuffering = false
        bufferedMs = 0
        offersTranscode = false
        let video = video!
        let transcode = usesTranscode
        loadTask = Task { [weak self] in
            do {
                guard let self else { return }
                try accessFolder(of: video)
                let (url, headers, expiresAt, splitsData) = try await Self.source(of: video, transcode: transcode, database: database)
                try Task.checkCancellation()
                self.expiresAt = expiresAt
                let engine = readyEngine(system: splitsData)
                renderer?.isRunning = true
                engine.setHTTPHeaders(headers)
                let opened = await engine.open(url, from: Int64(startMs))
                try Task.checkCancellation()
                guard opened else { throw VideoError.cannotOpen }
                durationMs = Int(engine.durationMs)
                videoSize = engine.pictureSize
                engine.playbackRate = temporaryRate ?? rate
                isLoading = false
                transcoding = nil
                DiagnosticLog.shared.write("video", "loaded", [
                    "startMs": startMs, "durationMs": durationMs, "transcode": transcode,
                ].merging(engine.formats) { $1 })
                if andPlay {
                    pausedByUser = false
                    engine.state = .playing
                }
                publishNowPlaying()
            } catch is CancellationError {
            } catch {
                self?.isLoading = false
                await self?.fail(error)
            }
        }
    }

    /// Imports play from Documents; 115 files from a signed link that
    /// needs its cookies along and expires; WebDAV files with Basic auth;
    /// Google Drive files with an access token that expires. `splitsData` is
    /// a 115 mp4 only the system player can seek in.
    private static func source(of video: PlayableVideo, transcode: Bool, database: AppDatabase) async throws -> (url: String, headers: [(name: String, value: String)], expiresAt: Date?, splitsData: Bool) {
        if video.isLocal {
            return (URL.documentsDirectory.appending(path: video.path).path, [], nil, false)
        }
        if video.isInFolder {
            return (video.path, [], nil, false)
        }
        let media = switch video.remoteKind! {
        case .p115:
            transcode
                ? try await P115Client.shared.transcoded(pickcode: video.pickcode!)
                : try await P115Client.shared.resolve(pickcode: video.pickcode!)
        case .webdav: try database.webdavClient(video.sourceId).media(video.path)
        case .gdrive: try await GDriveClient.shared.media(video.path)
        case .baidu: try await BaiduClient.shared.media(video.path)
        }
        let isMP4 = ["mp4", "m4v", "mov"].contains((video.fileName as NSString).pathExtension.lowercased())
        let splitsData = video.isP115 && !transcode && isMP4 ? try await P115Client.shared.splitsData(media) : false
        return (media.url.absoluteString, media.headers, media.expiresAt, splitsData)
    }

    /// Opens the security scope of the folder a `folder` video sits in; mdk
    /// reads the file as it plays, so the scope stays open until the next
    /// video or close.
    private func accessFolder(of video: PlayableVideo) throws {
        releaseFolder()
        guard video.isInFolder else { return }
        guard let folder = try database.reader.read({ try ImportedFolder.fetchOne($0, key: video.sourceId) }) else {
            throw VideoError.folderGone
        }
        let url = try folder.scopedURL()
        if url.startAccessingSecurityScopedResource() { scopedFolder = url }
    }

    private func releaseFolder() {
        scopedFolder?.stopAccessingSecurityScopedResource()
        scopedFolder = nil
    }

    /// Follows the library row and the label, so renames and new covers
    /// show at once. The first label is read in place: the file's name would
    /// flash by otherwise.
    private func observeLibrary() {
        libraryTask?.cancel()
        libraryItem = nil
        let video = video!
        label = try! database.reader.read { try VideoQueries.labels([video], $0)[video.id] }
        libraryTask = Task { [weak self, database] in
            await database.observe({ db in
                (try VideoItem.fetchOne(db, key: video.id), try VideoQueries.labels([video], db)[video.id])
            }) {
                self?.libraryItem = $0.0
                self?.label = $0.1
                self?.publishNowPlaying()
            }
        }
    }

    /// The engine there is, when it is of the kind the file takes, or a new one.
    private func readyEngine(system: Bool) -> any VideoEngine {
        if let engine, engine is SystemVideoPlayer == system { return engine }
        releaseEngine()
        let engine: any VideoEngine = system ? SystemVideoPlayer() : makeMDKPlayer()
        // A replaced engine's last reports may still be on their way.
        engine.onStateChanged { [weak self, weak engine] state in
            Task { @MainActor in
                guard let self, let engine, engine === self.engine else { return }
                self.stateChanged(state)
            }
        }
        engine.onMediaStatus { [weak self, weak engine] status in
            Task { @MainActor in
                guard let self, let engine, engine === self.engine else { return }
                self.statusChanged(status)
            }
        }
        self.engine = engine
        return engine
    }

    private func makeMDKPlayer() -> MDKPlayer {
        let engine = MDKPlayer()
        engine.setVideoDecoders(["VT", "FFmpeg"])
        engine.onEvent { event in
            // Which decoder won (VT hardware or FFmpeg software) explains
            // frame rate problems; errors explain the rest.
            guard event.error < 0 || event.category.hasPrefix("decoder") else { return }
            DiagnosticLog.shared.write("video", "engine_event", ["error": event.error, "category": event.category, "detail": event.detail])
        }
        renderer = VideoRenderer(engine: engine)
        return engine
    }

    /// A WebDAV video that won't open usually means its server is off; one
    /// probe tells that apart from a bad file, and names the server in the
    /// alert and in 消息.
    private func fail(_ error: Error) async {
        DiagnosticLog.shared.write("video", "play_error", ["error": "\(error)", "transcode": usesTranscode])
        // The engine holds the half-opened media; playing it would run without
        // a duration, so the next play opens the video again.
        releaseEngine()
        if case P115Error.transcoding(let pending) = error {
            transcoding = pending
            return
        }
        transcoding = nil
        if let video, video.isWebdav, !(error is WebdavError), let client = try? database.webdavClient(video.sourceId),
           let message = await client.probe() {
            errorMessage = message
            try! database.logEvent(category: "network", title: message, detail: error.localizedDescription, sourceName: client.server.name)
            return
        }
        offersTranscode = error is VideoError && video?.isP115 == true && !usesTranscode
        // The player's own tip points at the transcode instead of an alert.
        guard !offersTranscode else { return }
        errorMessage = error is P115Error || error is WebdavError || error is GDriveError || error is BaiduError || error is VideoError
            ? error.localizedDescription : "无法播放：\(error.localizedDescription)"
    }

    /// The engine gave up on the media itself, not on reaching it.
    private enum VideoError: LocalizedError {
        case cannotOpen, interrupted, folderGone

        var errorDescription: String? {
            switch self {
            case .cannotOpen: "无法打开视频"
            case .interrupted: "播放中断"
            case .folderGone: "视频所在的文件夹已从媒体来源中移除"
            }
        }
    }

    // MARK: - Engine events

    private func stateChanged(_ state: MDKPlayer.State) {
        let playing = state == .playing
        guard playing != isPlaying else { return }
        isPlaying = playing
        // Opening pauses the engine on the way, yet it only settles once a
        // frame has been drawn, so keep drawing while loading.
        renderer?.isRunning = playing || isLoading
        DiagnosticLog.shared.write("video", "state", ["playing": playing, "positionMs": positionMs])
        if playing {
            startClock()
        } else {
            clock?.cancel()
            saveProgress()
            if UIApplication.shared.applicationState == .background { scheduleRelease() }
        }
        publishNowPlaying()
    }

    /// mdk reports the whole status set each time; act on flags as they
    /// appear, not on every later report that still carries them.
    private func statusChanged(_ status: MDKPlayer.MediaStatus) {
        let added = status.subtracting(lastStatus)
        let removed = lastStatus.subtracting(status)
        lastStatus = status
        if !added.union(removed).intersection([.buffering, .stalled]).isEmpty, let engine {
            DiagnosticLog.shared.write("video", "buffer", [
                "status": status.names, "bufferedMs": engine.bufferedMs, "positionMs": engine.positionMs,
            ])
        }
        isBuffering = !isLoading && !status.contains(.end) && (status.contains(.buffering) || status.contains(.stalled))
        if added.contains(.end) {
            let engineMs = Int(engine?.positionMs ?? 0)
            DiagnosticLog.shared.write("video", "end", ["positionMs": positionMs, "engineMs": engineMs, "durationMs": durationMs])
            // A read that fails during a seek reaches mdk as the end of the file.
            guard engineMs >= durationMs - PlaybackStore.videoEndSlackMs else { return reopen("end") }
            positionMs = durationMs
            saveProgress()
            if sleep.trackCompleted() { pause() }
            pausedByUser = true
        } else if added.contains(.invalid), !isLoading {
            // Mid-play failure: most likely the 115 link expired.
            reopen("invalid")
        }
    }

    /// Picks up where the stream broke off; opening fetches a new link.
    /// Breaking off again within a minute means reopening does not help.
    private func reopen(_ cause: String) {
        let again = reopenedAt.map { Date.now.timeIntervalSince($0) < 60 } ?? false
        DiagnosticLog.shared.write("video", "interrupted", ["cause": cause, "again": again, "positionMs": positionMs])
        if again {
            Task { await fail(VideoError.interrupted) }
        } else {
            reopenedAt = .now
            load(from: positionMs, andPlay: !pausedByUser)
        }
    }

    private func startClock() {
        clock?.cancel()
        lastTick = nil
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.tick()
            }
        }
    }

    private func tick() {
        // While loading, the engine may still be playing the previous video.
        guard let engine, isPlaying, !isLoading else {
            lastTick = nil
            return
        }
        let now = Date.now
        // A longer gap means the app was suspended; don't guess.
        if !isBuffering, let lastTick, now.timeIntervalSince(lastTick) <= 15 { watched += now.timeIntervalSince(lastTick) }
        lastTick = now
        if let seekingUntil, Date.now < seekingUntil { return }
        seekingUntil = nil
        positionMs = Int(engine.positionMs)
        bufferedMs = max(0, Int(engine.bufferedMs))
        if Date.now.timeIntervalSince(lastSave) > 5 { saveProgress() }
    }

    /// Without an engine nothing has played since the last save; a restored
    /// video isn't played by being replaced.
    private func saveProgress() {
        guard let video, engine != nil, durationMs > 0 else { return }
        lastSave = .now
        try! store.saveVideoPosition(positionMs, durationMs: durationMs, of: video)
        if watched > 0, let workId { try! store.addListening(Int(watched * 1000), to: workId, at: .now) }
        watched = 0
    }

    // MARK: - Background

    private func observeApp() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.engine != nil, !self.isPlaying else { return }
                self.scheduleRelease()
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseTask?.cancel() }
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self, let engine = self.engine else { return }
                if type == .began, self.isPlaying {
                    engine.state = .paused
                } else if type == .ended, options.contains(.shouldResume), !self.pausedByUser {
                    engine.state = .playing
                }
            }
        }
    }

    private func scheduleRelease() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: Self.releaseAfter)
            guard !Task.isCancelled, let self, !self.isPlaying else { return }
            DiagnosticLog.shared.write("video", "released", ["positionMs": self.positionMs])
            self.saveProgress()
            self.releaseEngine()
        }
    }

    // MARK: - Library

    /// Saves the frame on screen as the video's cover, adding the video to
    /// the library first if it isn't there. The renderer has to draw for mdk
    /// to take the picture, so it runs for the moment even when paused.
    func captureCover() async -> Bool {
        guard let video, let engine else { return false }
        if libraryItem == nil { try! database.addVideo(video) }
        let key = video.id.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        let relative = "video_covers/\(String(key))-\(Int(Date.now.timeIntervalSince1970 * 1000)).png"
        let url = URL.documentsDirectory.appending(path: relative)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        renderer?.isRunning = true
        let saved = await engine.snapshot(to: url)
        renderer?.isRunning = isPlaying
        DiagnosticLog.shared.write("video", "cover_captured", ["saved": saved])
        guard saved else { return false }
        let old = libraryItem?.coverPath
        try! database.setVideoCover(video.id, path: relative)
        if let old, old.hasPrefix("video_covers/") {
            try? FileManager.default.removeItem(at: URL.documentsDirectory.appending(path: old))
        }
        return true
    }

    func setInLibrary(_ keep: Bool) {
        guard let video else { return }
        if keep { try! database.addVideo(video) } else { try! database.removeVideo(video.id) }
    }

    private func releaseEngine() {
        renderer?.detach()
        renderer = nil
        (engine as? SystemVideoPlayer)?.close()
        engine = nil
        isPlaying = false
        lastStatus = []
    }

    // MARK: - Lock screen

    func handle(_ command: RemoteCommands.Command) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .toggle: togglePlay()
        case .next, .previous: break
        case .seek(let seconds): seek(to: Int(seconds * 1000))
        }
    }

    func publishNowPlaying() {
        guard isFront else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard hasCurrent else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: detail,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        let cover = cover ?? UserDefaults.standard.string(forKey: VideoThumbnail.defaultCoverKey)
        if let cover, let artwork, artwork.path == cover {
            info[MPMediaItemPropertyArtwork] = artwork.artwork
        } else if let cover {
            Task {
                guard let image = await ThumbnailCache.shared.image(path: cover, size: CGSize(width: 640, height: 360), scale: 1) else { return }
                artwork = (cover, RemoteCommands.artwork(image))
                publishNowPlaying()
            }
        }
        center.nowPlayingInfo = info
        RemoteCommands.update(hasPrevious: false, hasNext: false)
    }
}
