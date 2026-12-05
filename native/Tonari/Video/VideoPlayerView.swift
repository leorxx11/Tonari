import MDKPlayer
import SwiftUI
import TonariCore
import UIKit

/// Full-screen video on black (docs/design/video-player.html). The picture
/// stays unobstructed in both orientations: portrait places transport controls
/// in the lower letterbox thumb zone, landscape tucks them into the bottom bar.
/// Sliding sideways anywhere (portrait or landscape) scrubs and seeks on
/// release (slide up to cancel); holding the scrubber and sliding up enters
/// fine-scrubbing; long-pressing while playing holds 2.0x and slides across
/// 1.0x–3.0x in 0.1x steps until release.
struct VideoPlayerView: View {
    @Environment(VideoController.self) private var video
    @Environment(PlaybackController.self) private var audio
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var locked = false
    @State private var showingSleep = false
    @State private var showRemaining = false
    /// Active while dragging the bottom scrubber; fades surrounding chrome.
    @State private var barScrub: BarScrub?
    /// Active while panning horizontally across the picture / letterbox.
    @State private var panScrub: PanScrub?
    /// Active while long-pressing the picture to play faster.
    @State private var holdRate: Float?
    /// Cumulative double-tap skip indicator.
    @State private var skipFlash: SkipFlash?
    @State private var skipTask: Task<Void, Never>?
    /// Delayed spinner for mid-play buffering so brief stalls don't flash.
    @State private var showBuffering = false
    /// A one-line result, e.g. after taking a cover.
    @State private var notice: String?
    /// Still loading after `slowLoadAfter`: a file that never opens just
    /// keeps loading without an error, so a tip points at the transcode.
    @State private var slowLoad = false

    private struct SkipFlash: Equatable {
        let forward: Bool
        let totalSeconds: Int
        let id = UUID()
    }

    struct BarScrub: Equatable {
        let targetMs: Int
        let deltaMs: Int
        let fineLabel: String?
    }

    private struct PanScrub: Equatable {
        let targetMs: Int
        let deltaMs: Int
        let cancelling: Bool
    }

    /// A full-width sideways pan moves this far.
    private static let scrubSpanMs = 90_000
    private static let slowLoadAfter: Duration = .seconds(15)

    private var step: Int { audio.prefs.seekStep }
    private var landscape: Bool { verticalSizeClass == .compact }
    private var isScrubbingBar: Bool { barScrub != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            picture.ignoresSafeArea()
            gestureSurface.ignoresSafeArea()

            if showBuffering {
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
                    .padding(16)
                    .glassEffect(.regular, in: .circle)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let skipFlash {
                skipBadge(skipFlash)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let holdRate {
                VStack {
                    speedHoldBadge(holdRate)
                        .padding(.top, landscape ? 14 : 12)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            if let panScrub {
                panScrubOverlay(panScrub)
                    .allowsHitTesting(false)
            }

            if let notice {
                VStack {
                    Text(notice)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, landscape ? 60 : 68)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if slowLoad, controlsVisible, !locked, !isScrubbingBar, video.video?.isP115 == true, !video.usesTranscode {
                slowLoadTip.transition(.opacity)
            }

            if locked {
                if controlsVisible { unlockOverlay.transition(.opacity) }
            } else if (controlsVisible || isScrubbingBar), panScrub == nil, holdRate == nil {
                controls.transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!controlsVisible || isScrubbingBar || holdRate != nil || panScrub != nil)
        .persistentSystemOverlays(controlsVisible && !isScrubbingBar ? .automatic : .hidden)
        .interactiveDismissDisabled(locked || isScrubbingBar || panScrub != nil || holdRate != nil)
        .sheet(isPresented: $showingSleep) { SleepTimerSheet() }
        .onAppear {
            AppDelegate.allow(.allButUpsideDown)
            scheduleHide()
        }
        .onDisappear {
            video.setTemporaryRate(nil)
            AppDelegate.allow(.portrait, turningTo: .portrait)
        }
        .onChange(of: video.hasCurrent) { _, hasCurrent in if !hasCurrent { dismiss() } }
        .onChange(of: video.isPlaying) { _, playing in
            if !playing, holdRate != nil {
                holdRate = nil
                video.setTemporaryRate(nil)
            }
        }
        .task(id: video.isLoading) {
            slowLoad = false
            guard video.isLoading else { return }
            try? await Task.sleep(for: Self.slowLoadAfter)
            guard !Task.isCancelled else { return }
            DiagnosticLog.shared.write("video", "slow_load", ["transcode": video.usesTranscode])
            withAnimation {
                slowLoad = true
                controlsVisible = true
            }
        }
        .task(id: BufferingKey(loading: video.isLoading, buffering: video.isBuffering)) {
            if video.isLoading {
                showBuffering = true
                return
            }
            guard video.isBuffering else {
                withAnimation(.easeOut(duration: 0.15)) { showBuffering = false }
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.15)) { showBuffering = true }
        }
    }

    private struct BufferingKey: Equatable {
        let loading: Bool
        let buffering: Bool
    }

    // MARK: - Picture and gestures

    @ViewBuilder private var picture: some View {
        if let renderer = video.renderer {
            VideoSurface(renderer: renderer)
                .id(ObjectIdentifier(renderer))
                .aspectRatio(video.videoSize.map { $0.width / $0.height } ?? 16 / 9, contentMode: .fit)
        }
    }

    private var gestureSurface: some View {
        VideoGestureSurface(
            isLocked: locked,
            canPan: !locked && video.durationMs > 0 && !isScrubbingBar,
            canHoldSpeed: !locked && video.isPlaying && !video.isLoading && !isScrubbingBar,
            scrubSpanMs: Self.scrubSpanMs,
            positionProvider: { video.positionMs },
            durationProvider: { video.durationMs },
            onSingleTap: toggleControls,
            onDoubleTap: handleDoubleTap,
            onPanChanged: { target, delta, cancelling in
                panScrub = PanScrub(targetMs: target, deltaMs: delta, cancelling: cancelling)
            },
            onPanEnded: { target in
                if let target { video.seek(to: target) }
                panScrub = nil
            },
            onHoldSpeedChanged: { rate in
                withAnimation(.easeOut(duration: 0.15)) {
                    holdRate = rate
                    if rate != nil { controlsVisible = false }
                }
                video.setTemporaryRate(rate)
            }
        )
    }

    private func handleDoubleTap(forward: Bool) {
        guard !locked else { return }
        video.skip(seconds: forward ? step : -step)
        let total = (skipFlash?.forward == forward ? skipFlash!.totalSeconds : 0) + step
        withAnimation(.easeOut(duration: 0.15)) {
            skipFlash = SkipFlash(forward: forward, totalSeconds: total)
        }
        skipTask?.cancel()
        skipTask = Task {
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { skipFlash = nil }
        }
    }

    // MARK: - Floating HUDs

    private func skipBadge(_ flash: SkipFlash) -> some View {
        HStack {
            if flash.forward { Spacer() }
            Label("\(flash.forward ? "+" : "-")\(flash.totalSeconds) 秒", systemImage: flash.forward ? "goforward" : "gobackward")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .capsule)
            if !flash.forward { Spacer() }
        }
        .padding(.horizontal, 40)
    }

    /// Top speed pill while long-pressing; shows the live rate across 1.0x–3.0x
    /// (0.1x steps) with a compact gauge so sliding left or right feels precise.
    private func speedHoldBadge(_ current: Float) -> some View {
        let progress = Double((current - 1.0) / 2.0)
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "forward.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.yellow)
                Text(String(format: "%.1fx", current))
                    .font(.headline.bold().monospacedDigit())
                    .foregroundStyle(.white)
                Text("倍速")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
            HStack(spacing: 6) {
                Text("1x")
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22)).frame(height: 3)
                        // Center tick marks the default 2.0x anchor.
                        Rectangle()
                            .fill(.white.opacity(0.5))
                            .frame(width: 1.5, height: 7)
                            .offset(x: width / 2 - 0.75)
                        Capsule()
                            .fill(.yellow)
                            .frame(width: max(4, width * progress), height: 3)
                        Circle()
                            .fill(.yellow)
                            .frame(width: 8, height: 8)
                            .offset(x: width * progress - 4)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(width: 112, height: 10)
                Text("3x")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func panScrubOverlay(_ scrub: PanScrub) -> some View {
        let fraction = video.durationMs > 0 ? Double(scrub.targetMs) / Double(video.durationMs) : 0
        return VStack {
            Spacer()
            scrubTimeHUD(
                targetMs: scrub.targetMs,
                deltaMs: scrub.deltaMs,
                subtitle: scrub.cancelling ? nil : "上滑取消跳转",
                cancelling: scrub.cancelling
            )
            .padding(.bottom, landscape ? 44 : 150)
            // Thin bottom progress line gives spatial context while controls stay hidden.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 20)
            .padding(.bottom, landscape ? 10 : 16)
        }
    }

    private func scrubTimeHUD(targetMs: Int, deltaMs: Int, subtitle: String?, cancelling: Bool = false) -> some View {
        Group {
            if cancelling {
                Label("松手取消跳转", systemImage: "arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.red.opacity(0.28), in: .capsule)
                    .overlay(Capsule().strokeBorder(.red.opacity(0.45), lineWidth: 0.5))
            } else {
                let sign = deltaMs < 0 ? "-" : "+"
                VStack(spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Formatting.trackTime(ms: targetMs))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(.white)
                        Text("/ \(Formatting.trackTime(ms: video.durationMs))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    HStack(spacing: 6) {
                        Text("\(sign)\(Formatting.trackTime(ms: abs(deltaMs)))")
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(red: 0.4, green: 0.82, blue: 1))
                        if let subtitle {
                            Text("·").foregroundStyle(.white.opacity(0.45))
                            Text(subtitle)
                                .foregroundStyle(subtitle.hasPrefix("↑") ? Color.yellow : .white.opacity(0.7))
                        }
                    }
                    .font(.caption.monospacedDigit())
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
            }
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
                .opacity(isScrubbingBar ? 0 : 1)
                .allowsHitTesting(!isScrubbingBar)
            Spacer()
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.top, landscape ? 10 : 6)
        .padding(.bottom, landscape ? 10 : 14)
        .background {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(isScrubbingBar ? 0 : 0.6), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.68),
                    .init(color: .black.opacity(0.75), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// Points at the more menu, where the transcode is.
    private var slowLoadTip: some View {
        VStack(alignment: .trailing) {
            Text("加载较慢？可在 \(Image(systemName: "ellipsis.circle")) 里改播转码版")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, landscape ? 56 : 58)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 16)
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        let size: CGFloat = landscape ? 38 : 42
        return HStack(spacing: 10) {
            glassButton("收起", systemImage: "chevron.down", size: size) { dismiss() }
            Text(video.title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(landscape ? 1 : 2)
            Spacer(minLength: 0)
            ZStack {
                Image(systemName: "airplay.video").font(.body.weight(.semibold)).foregroundStyle(.white)
                RoutePicker()
            }
            .frame(width: size, height: size)
            .glassEffect(.regular.interactive(), in: .circle)
            moreMenu(size: size)
        }
    }

    private func moreMenu(size: CGFloat) -> some View {
        Menu {
            Button("截取画面设为封面", systemImage: "camera") {
                Task {
                    let saved = await video.captureCover()
                    flash(saved ? "已设为封面" : "截图失败，请稍后再试")
                }
            }
            .disabled(video.engine == nil || video.isLoading)
            if video.video?.isP115 == true {
                Button(video.usesTranscode ? "播放原视频" : "播放转码版", systemImage: video.usesTranscode ? "film" : "wand.and.sparkles") {
                    video.setTranscode(!video.usesTranscode)
                }
            }
            if video.libraryItem != nil {
                // Removing an import deletes its file; that belongs to the library page.
                if video.video?.isLocal == false {
                    Button("移出视频库", systemImage: "minus.circle") { video.setInLibrary(false) }
                }
            } else if video.video?.isInFolder == false {
                // A video in a work's folder is reached through the work.
                Button("加入视频库", systemImage: "plus.circle") {
                    video.setInLibrary(true)
                    flash("已加入视频库")
                }
            }
            if let origin = video.origin {
                Button("查看所在文件夹", systemImage: "folder") {
                    dismiss()
                    model.browsePath = NavigationPath(origin.indices.map { Route.remoteFolder(Array(origin.prefix($0 + 1))) })
                    model.tab = .browse
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private func flash(_ message: String) {
        withAnimation { notice = message }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if notice == message { withAnimation { notice = nil } }
        }
    }

    /// Portrait puts scrubber + thumb transport + tools in the lower letterbox;
    /// landscape puts a full-width scrubber over a single compact control row.
    @ViewBuilder private var bottomBar: some View {
        if landscape {
            VStack(spacing: 8) {
                scrubberRow(showsTimes: false)
                HStack(spacing: 10) {
                    playButton(size: 38, iconSize: 16)
                    glassButton("后退 \(step) 秒", systemImage: PlayerView.skipSymbol("gobackward", step), size: 36) {
                        video.skip(seconds: -step)
                        scheduleHide()
                    }
                    glassButton("前进 \(step) 秒", systemImage: PlayerView.skipSymbol("goforward", step), size: 36) {
                        video.skip(seconds: step)
                        scheduleHide()
                    }
                    timeLabel
                        .padding(.leading, 4)
                    Spacer(minLength: 0)
                    rateMenu(height: 36)
                    sleepButton(size: 36)
                    lockButton(size: 36)
                    rotateButton(size: 36)
                }
                .opacity(isScrubbingBar ? 0 : 1)
                .allowsHitTesting(!isScrubbingBar)
            }
        } else {
            VStack(spacing: 16) {
                scrubberRow(showsTimes: true)
                HStack(spacing: 36) {
                    glassButton("后退 \(step) 秒", systemImage: PlayerView.skipSymbol("gobackward", step), size: 48) {
                        video.skip(seconds: -step)
                        scheduleHide()
                    }
                    playButton(size: 64, iconSize: 28)
                    glassButton("前进 \(step) 秒", systemImage: PlayerView.skipSymbol("goforward", step), size: 48) {
                        video.skip(seconds: step)
                        scheduleHide()
                    }
                }
                .opacity(isScrubbingBar ? 0 : 1)
                .allowsHitTesting(!isScrubbingBar)
                HStack(spacing: 12) {
                    sleepButton(size: 42)
                    rateMenu(height: 42)
                    Spacer()
                    lockButton(size: 42)
                    rotateButton(size: 42)
                }
                .opacity(isScrubbingBar ? 0 : 1)
                .allowsHitTesting(!isScrubbingBar)
            }
        }
    }

    private func scrubberRow(showsTimes: Bool) -> some View {
        VideoScrubber(showsTimes: showsTimes, showRemaining: $showRemaining) { state in
            if let state {
                hideTask?.cancel()
                barScrub = state
            } else {
                barScrub = nil
                scheduleHide()
            }
        }
        .overlay(alignment: .top) {
            if let barScrub {
                scrubTimeHUD(
                    targetMs: barScrub.targetMs,
                    deltaMs: barScrub.deltaMs,
                    subtitle: barScrub.fineLabel ?? "向上滑精细调节"
                )
                .fixedSize()
                .offset(y: landscape ? -76 : -80)
                .allowsHitTesting(false)
            }
        }
    }

    /// Landscape inline time label; tapping toggles total vs remaining duration.
    private var timeLabel: some View {
        let elapsed = Formatting.trackTime(ms: video.positionMs)
        let tail = showRemaining
            ? "-" + Formatting.trackTime(ms: max(0, video.durationMs - video.positionMs))
            : Formatting.trackTime(ms: video.durationMs)
        return Button {
            showRemaining.toggle()
            scheduleHide()
        } label: {
            HStack(spacing: 4) {
                Text(elapsed).foregroundStyle(.white.opacity(0.92))
                Text("/ \(tail)").foregroundStyle(.white.opacity(0.55))
            }
            .font(.caption.monospacedDigit().weight(.medium))
        }
        .buttonStyle(.plain)
    }

    private func playButton(size: CGFloat, iconSize: CGFloat) -> some View {
        Button {
            video.togglePlay()
            scheduleHide()
        } label: {
            Image(systemName: video.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: iconSize, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .disabled(video.isLoading)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(video.isPlaying ? "暂停" : "播放")
    }

    private func sleepButton(size: CGFloat) -> some View {
        glassButton("睡眠定时", systemImage: audio.sleep.isActive ? "moon.zzz.fill" : "moon.zzz", size: size) {
            showingSleep = true
            scheduleHide()
        }
    }

    private func rateMenu(height: CGFloat) -> some View {
        Menu {
            Picker("播放速度", selection: Binding(get: { video.rate }, set: {
                video.setRate($0)
                scheduleHide()
            })) {
                ForEach(PlayerView.rates, id: \.self) { Text("\($0.formatted())x") }
            }
        } label: {
            Text("\(video.rate.formatted())x")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(minWidth: height, minHeight: height)
                .padding(.horizontal, 6)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func lockButton(size: CGFloat) -> some View {
        glassButton("锁定", systemImage: "lock.open", size: size) {
            withAnimation { locked = true }
            video.setTemporaryRate(nil)
            holdRate = nil
            scheduleHide()
        }
    }

    private func rotateButton(size: CGFloat) -> some View {
        glassButton(landscape ? "切回竖屏" : "切换横屏", systemImage: landscape ? "rotate.left" : "rotate.right", size: size, action: rotate)
    }

    private var unlockOverlay: some View {
        Group {
            if landscape {
                HStack {
                    glassButton("解锁", systemImage: "lock.fill", size: 48) {
                        withAnimation { locked = false }
                        scheduleHide()
                    }
                    .padding(.leading, 20)
                    Spacer()
                }
            } else {
                VStack {
                    Spacer()
                    Button {
                        withAnimation { locked = false }
                        scheduleHide()
                    } label: {
                        Label("点击解锁", systemImage: "lock.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .padding(.bottom, 44)
                }
            }
        }
    }

    private func glassButton(_ title: String, systemImage: String, size: CGFloat = 42, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(size >= 48 ? .title3.weight(.semibold) : .body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(title)
    }

    // MARK: - Behaviour

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !isScrubbingBar, video.isPlaying || locked else { return }
            withAnimation(.easeInOut(duration: 0.3)) { controlsVisible = false }
        }
    }

    private func rotate() {
        let isLandscape = AppDelegate.activeWindowScene?.effectiveGeometry.interfaceOrientation.isLandscape ?? landscape
        AppDelegate.allow(.allButUpsideDown, turningTo: isLandscape ? .portrait : .landscapeRight)
        scheduleHide()
    }
}

/// Video progress bar with buffered track, direct tap-to-position, upward
/// fine-scrubbing deceleration (1x / 0.5x / 0.25x / 0.1x) and seek-on-release.
private struct VideoScrubber: View {
    let showsTimes: Bool
    @Binding var showRemaining: Bool
    let onScrubChange: (VideoPlayerView.BarScrub?) -> Void

    @Environment(VideoController.self) private var video
    @State private var dragFraction: Double?
    @State private var startMs = 0
    @State private var lastX: CGFloat?

    var body: some View {
        let duration = video.durationMs
        let live = duration > 0 ? Double(min(video.positionMs, duration)) / Double(duration) : 0
        let buffered = duration > 0 ? Double(min(video.positionMs + video.bufferedMs, duration)) / Double(duration) : 0
        let fraction = dragFraction ?? live
        let shownMs = Int(fraction * Double(duration))
        let dragging = dragFraction != nil

        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule()
                        .fill(.white.opacity(0.26))
                        .frame(width: width * buffered)
                    Capsule()
                        .fill(.white.opacity(dragging ? 1 : 0.85))
                        .frame(width: width * fraction)
                    if dragging {
                        Circle()
                            .fill(.white)
                            .frame(width: 16, height: 16)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                            .offset(x: width * fraction - 8)
                    }
                }
                .frame(height: dragging ? 10 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            let upward = max(0, -value.translation.height)
                            let (factor, fineLabel) = Self.fineFactor(upward: upward)
                            let updated: Double
                            if let current = dragFraction, let prevX = lastX {
                                let deltaFraction = Double((value.location.x - prevX) * factor / width)
                                updated = min(1, max(0, current + deltaFraction))
                            } else {
                                startMs = video.positionMs
                                updated = min(1, max(0, Double(value.startLocation.x / width)))
                            }
                            lastX = value.location.x
                            dragFraction = updated
                            let targetMs = Int(updated * Double(duration))
                            onScrubChange(.init(targetMs: targetMs, deltaMs: targetMs - startMs, fineLabel: fineLabel))
                        }
                        .onEnded { _ in
                            if let final = dragFraction {
                                video.seek(to: Int(final * Double(duration)))
                            }
                            dragFraction = nil
                            lastX = nil
                            onScrubChange(nil)
                        }
                )
            }
            .frame(height: 28)
            .animation(.spring(duration: 0.2), value: dragging)

            if showsTimes {
                HStack {
                    Text(Formatting.trackTime(ms: shownMs))
                    Spacer()
                    Button {
                        showRemaining.toggle()
                    } label: {
                        Text(showRemaining
                            ? "-" + Formatting.trackTime(ms: max(0, duration - shownMs))
                            : Formatting.trackTime(ms: duration))
                    }
                    .buttonStyle(.plain)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(dragging ? 0.4 : 0.8))
            }
        }
        .disabled(duration == 0)
    }

    private static func fineFactor(upward: CGFloat) -> (CGFloat, String?) {
        switch upward {
        case ..<40: (1.0, nil)
        case 40..<90: (0.5, "↑ 半速精调")
        case 90..<140: (0.25, "↑ 1/4 速精调")
        default: (0.1, "↑ 极精细调节")
        }
    }
}

/// Coordinates single tap, double tap, sideways scrub pan (with slide-up
/// cancel) and long-press speed hold (with sideways rate switching) via UIKit
/// recognizers so vertical downward drags always pass through to the system's
/// zoom-dismiss gesture.
private struct VideoGestureSurface: UIViewRepresentable {
    let isLocked: Bool
    let canPan: Bool
    let canHoldSpeed: Bool
    let scrubSpanMs: Int
    let positionProvider: () -> Int
    let durationProvider: () -> Int
    let onSingleTap: () -> Void
    let onDoubleTap: (_ forward: Bool) -> Void
    let onPanChanged: (_ targetMs: Int, _ deltaMs: Int, _ cancelling: Bool) -> Void
    let onPanEnded: (_ targetMs: Int?) -> Void
    let onHoldSpeedChanged: (_ rate: Float?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator

        let singleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)

        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = coordinator
        pan.maximumNumberOfTouches = 1

        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.allowableMovement = 15
        longPress.delegate = coordinator

        coordinator.panRecognizer = pan
        coordinator.longPressRecognizer = longPress

        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.panRecognizer?.isEnabled = canPan
        context.coordinator.longPressRecognizer?.isEnabled = canHoldSpeed
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: VideoGestureSurface
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var longPressRecognizer: UILongPressGestureRecognizer?

        private var panStartMs = 0
        private var panTargetMs = 0
        private var panCancelling = false
        private var holdAnchorX: CGFloat = 0
        /// Rate stored in tenths (10 = 1.0x ... 30 = 3.0x) to avoid float drift.
        private var currentHoldTenths: Int?

        private static let edgeInset: CGFloat = 24
        private static let cancelUpwardThreshold: CGFloat = 60
        private static let rateDeadzone: CGFloat = 10
        private static let pointsPerTenth: CGFloat = 12

        init(_ parent: VideoGestureSurface) {
            self.parent = parent
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let view = recognizer.view else { return false }
            if recognizer === panRecognizer {
                guard parent.canPan else { return false }
                if let lp = longPressRecognizer, lp.state == .began || lp.state == .changed { return false }
                let pan = recognizer as! UIPanGestureRecognizer
                let location = pan.location(in: view)
                // Stay clear of system screen-edge gestures.
                guard location.x >= Self.edgeInset, location.x <= view.bounds.width - Self.edgeInset else { return false }
                let translation = pan.translation(in: view)
                return abs(translation.x) > abs(translation.y)
            }
            if recognizer === longPressRecognizer {
                guard parent.canHoldSpeed else { return false }
                if let pan = panRecognizer, pan.state == .began || pan.state == .changed { return false }
                return true
            }
            return true
        }

        @objc func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard !parent.isLocked, let view = recognizer.view else { return }
            let forward = recognizer.location(in: view).x > view.bounds.width / 2
            parent.onDoubleTap(forward)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let duration = parent.durationProvider()
            guard duration > 0 else { return }
            switch recognizer.state {
            case .began:
                panStartMs = parent.positionProvider()
                panTargetMs = panStartMs
                panCancelling = false
            case .changed:
                let translation = recognizer.translation(in: view)
                let width = max(view.bounds.width, 1)
                let delta = Int(translation.x / width * Double(parent.scrubSpanMs))
                let target = min(duration, max(0, panStartMs + delta))
                let cancelling = translation.y < -Self.cancelUpwardThreshold
                if cancelling != panCancelling {
                    UISelectionFeedbackGenerator().selectionChanged()
                    panCancelling = cancelling
                }
                panTargetMs = target
                parent.onPanChanged(target, target - panStartMs, cancelling)
            case .ended:
                parent.onPanEnded(panCancelling ? nil : panTargetMs)
                panCancelling = false
            case .cancelled, .failed:
                parent.onPanEnded(nil)
                panCancelling = false
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                holdAnchorX = recognizer.location(in: view).x
                currentHoldTenths = 20
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                parent.onHoldSpeedChanged(2.0)
            case .changed:
                let dx = recognizer.location(in: view).x - holdAnchorX
                let tenths = Self.tenths(for: dx)
                if tenths != currentHoldTenths {
                    currentHoldTenths = tenths
                    UISelectionFeedbackGenerator().selectionChanged()
                    parent.onHoldSpeedChanged(Float(tenths) / 10)
                }
            case .ended, .cancelled, .failed:
                currentHoldTenths = nil
                parent.onHoldSpeedChanged(nil)
            default:
                break
            }
        }

        private static func tenths(for dx: CGFloat) -> Int {
            guard abs(dx) > Self.rateDeadzone else { return 20 }
            let effective = dx > 0 ? dx - Self.rateDeadzone : dx + Self.rateDeadzone
            let steps = Int((effective / Self.pointsPerTenth).rounded(.towardZero))
            return min(30, max(10, 20 + steps))
        }
    }
}
