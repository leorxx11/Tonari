import AppKit
import Combine
import SwiftUI
import TonariCore

/// The video in a window of its own shape (docs/design/mac-video.html). The
/// floating controls, the title and the window's buttons leave together once
/// the pointer rests or the picture is clicked.
struct VideoPlayerWindow: View {
    @Environment(MainWindow.self) private var mainWindow
    @Environment(VideoController.self) private var video
    @Environment(PlaybackController.self) private var audio
    @AppStorage("player.volume") private var volume = 1.0
    @State private var host = VideoWindowHost()
    @State private var notices = Notices()
    @State private var controlsVisible = true
    /// Where the controls were dragged to, from the bottom center.
    @State private var controlsOffset = CGSize.zero
    @State private var movingControls = false
    @State private var menuOpen = false
    @State private var stage = CGSize.zero
    @State private var pointer: CGPoint?
    /// Where a click put the controls away, until the pointer leaves the spot.
    @State private var dismissedAt: CGPoint?
    @State private var dragged: Double?
    @State private var hideTask: Task<Void, Never>?
    /// Delayed while playing, so brief stalls don't flash.
    @State private var showsSpinner = false
    /// Still loading after `slowLoadAfter`: a file that never opens just
    /// keeps loading without an error, so a tip points at the transcode.
    @State private var slowLoad = false
    @State private var accelerating = false
    @FocusState private var focused: Bool

    private static let hideAfter: Duration = .seconds(3)
    /// How far the pointer slips in a click without meaning to move.
    private static let clickSlip: CGFloat = 24
    private static let slowLoadAfter: Duration = .seconds(15)
    private static let volumeStep = 0.05
    private static let heldRate: Float = 2

    var body: some View {
        ZStack {
            Color.black.onGeometryChange(for: CGSize.self) { $0.size } action: { stage = $0 }
            VideoPicture(host: host)
            // Over the picture, whose view would keep the clicks.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(count: 2) { host.toggleFullScreen() }
                .onTapGesture {
                    if controlsVisible {
                        dismissedAt = pointer
                        hide()
                    } else {
                        reveal()
                    }
                }
                .simultaneousGesture(WindowDragGesture())
            if let transcoding = video.transcoding {
                transcodeStatus(transcoding)
            } else if showsSpinner {
                ProgressView().padding(16).glassEffect(.regular, in: .circle).allowsHitTesting(false)
            }
            if controlsVisible {
                titleBar
                VideoControls(host: host, notices: notices, dragged: $dragged)
                    .modifier(MovableControls(stage: stage, offset: $controlsOffset, moving: $movingControls))
                    .transition(.opacity)
            }
            VStack(spacing: 8) {
                if let rate = video.temporaryRate { badge("\(rate.formatted())×") }
                if controlsVisible && (slowLoad || video.offersTranscode) && video.video?.isP115 == true && !video.usesTranscode {
                    badge("\(video.offersTranscode ? "无法播放" : "加载较慢")？可在 ⋯ 里改播转码版")
                }
            }
            .padding(.top, 64)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            NoticeBanner(notices: notices).padding(.top, 48).animation(.snappy, value: notices.current)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 460, minHeight: 260)
        .ignoresSafeArea()
        .background(WindowReader(found: host.attach))
        // Only an app's first window goes full screen by default.
        .windowFullScreenBehavior(.enabled)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .all, action: press)
        .onContinuousHover { phase in
            // Hiding the controls reports the pointer again where it was.
            guard case .active(let point) = phase, point != pointer else { return }
            pointer = point
            if let dismissedAt, hypot(point.x - dismissedAt.x, point.y - dismissedAt.y) < Self.clickSlip { return }
            reveal()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { track($0, open: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { track($0, open: false) }
        .onChange(of: holdsControls) { reveal() }
        .onAppear {
            focused = true
            mainWindow.showsVideo = true
            video.willEnterForeground()
            reveal()
        }
        .modifier(VideoWindowEvents(host: host))
        .onChange(of: controlsVisible) { host.showButtons(controlsVisible) }
        .onChange(of: host.isFullScreen) { host.showButtons(controlsVisible) }
        .onChange(of: video.videoSize, initial: true) { host.fit(video.videoSize) }
        .onChange(of: volume, initial: true) {
            video.volume = Float(volume)
            reveal()
        }
        .onChange(of: [video.isPlaying, video.isLoading]) { reveal() }
        .onChange(of: video.offersTranscode) { reveal() }
        .task(id: video.transcoding) { await video.watchTranscode() }
        .task(id: video.isPlaying) { await keepDisplayAwake() }
        .task(id: video.isLoading) {
            slowLoad = false
            guard video.isLoading else { return }
            try? await Task.sleep(for: Self.slowLoadAfter)
            guard !Task.isCancelled else { return }
            DiagnosticLog.shared.write("video", "slow_load", ["transcode": video.usesTranscode])
            slowLoad = true
            reveal()
        }
        .task(id: [video.isLoading, video.isBuffering]) {
            guard !video.isLoading else { return showsSpinner = true }
            guard video.isBuffering else { return showsSpinner = false }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showsSpinner = true }
        }
        .alert("无法播放", isPresented: Binding(get: { video.errorMessage != nil }, set: { if !$0 { video.errorMessage = nil } })) {} message: {
            Text(video.errorMessage ?? "")
        }
    }

    private var titleBar: some View {
        VStack(spacing: 1) {
            Text(video.title).font(.system(size: 13, weight: .semibold))
            Text(video.detail).font(.system(size: 11.5)).opacity(0.7)
        }
        .lineLimit(1)
        // Clear of the window's own buttons.
        .padding(.horizontal, 88)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: 78, alignment: .top)
        .background(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
    }

    /// 115's queue gives a place and a wait, but no progress.
    private func transcodeStatus(_ transcoding: P115Transcode) -> some View {
        let queue = video.transcodeQueue
        let waiting = queue.map { $0.rank > 0 } ?? false
        return VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text(waiting ? "115 排队中" : "115 正在转码").font(.headline)
                if let queue {
                    Text("\(waiting ? "第 \(queue.rank) 位 · " : "")约 \(Formatting.listening(ms: queue.seconds * 1000))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if !transcoding.accelerated {
                Button("VIP 加速") {
                    accelerating = true
                    Task {
                        await video.accelerateTranscode()
                        accelerating = false
                    }
                }
                .buttonStyle(.glass)
                .disabled(accelerating)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    // MARK: - Behaviour

    /// Something in the controls is in use, whatever the pointer does.
    private var holdsControls: Bool { dragged != nil || movingControls || menuOpen }

    private func track(_ note: Notification, open: Bool) {
        // A submenu closes before the menu it belongs to.
        if (note.object as! NSMenu).supermenu == nil { menuOpen = open }
    }

    private func hide() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private func reveal() {
        dismissedAt = nil
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible = true }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: Self.hideAfter)
            // The tip about the transcode shows with the controls.
            guard !Task.isCancelled, !holdsControls, !video.isLoading, !video.offersTranscode else { return }
            hide()
        }
    }

    /// The right arrow skips when let go, since held down it plays faster.
    private func press(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        let step = audio.prefs.seekStep
        switch (press.key, press.phase) {
        case (.rightArrow, .down): break
        case (.rightArrow, .repeat):
            if video.isPlaying, video.temporaryRate == nil { video.setTemporaryRate(Self.heldRate) }
        case (.rightArrow, .up):
            if video.temporaryRate == nil {
                video.skip(seconds: step)
                reveal()
            } else {
                video.setTemporaryRate(nil)
            }
        case (_, .up): return .ignored
        case (.leftArrow, _):
            video.skip(seconds: -step)
            reveal()
        case (.upArrow, _):
            volume = min(1, volume + Self.volumeStep)
            reveal()
        case (.downArrow, _):
            volume = max(0, volume - Self.volumeStep)
            reveal()
        case ("f", .down): host.toggleFullScreen()
        case (.escape, .down):
            guard host.isFullScreen else { return .ignored }
            host.toggleFullScreen()
        default: return .ignored
        }
        return .handled
    }

    /// mdk draws frames the system doesn't know to be a video.
    private func keepDisplayAwake() async {
        guard video.isPlaying else { return }
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing a video")
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        ProcessInfo.processInfo.endActivity(activity)
    }
}

/// What AppKit reports about the window: closing pauses, and an engine left
/// paused behind a closed window is let go after a while.
private struct VideoWindowEvents: ViewModifier {
    let host: VideoWindowHost

    @Environment(MainWindow.self) private var mainWindow
    @Environment(VideoController.self) private var video

    func body(content: Content) -> some View {
        content
            .onReceive(events(NSWindow.willCloseNotification)) { _ in
                host.willClose()
                mainWindow.showsVideo = false
                video.setTemporaryRate(nil)
                if video.isPlaying || video.isLoading { video.pause() }
                video.enteredBackground()
            }
            .onReceive(events(NSWindow.didBecomeKeyNotification)) { _ in
                mainWindow.showsVideo = true
                video.willEnterForeground()
            }
            // The key's release goes to the window that took over.
            .onReceive(events(NSWindow.didResignKeyNotification)) { _ in video.setTemporaryRate(nil) }
            .onReceive(events(NSWindow.willEnterFullScreenNotification)) { _ in host.willEnterFullScreen() }
            .onReceive(events(NSWindow.didExitFullScreenNotification)) { _ in host.didExitFullScreen() }
    }

    private func events(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name).filter { [host] in $0.object as? NSWindow === host.window }
    }
}
