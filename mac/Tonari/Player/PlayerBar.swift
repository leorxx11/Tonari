import SwiftUI
import TonariCore

/// The capsule floating over the bottom of every page, for whichever player
/// is in front. In a narrow window it drops shuffle, repeat and volume.
struct PlayerBar: View {
    static let height: CGFloat = 58
    static let margin: CGFloat = 16

    @Environment(NowPlaying.self) private var nowPlaying
    @State private var isWide = true

    var body: some View {
        HStack(spacing: 14) {
            switch nowPlaying.front {
            case .audio: AudioBar(isWide: isWide)
            case .video: VideoBar(isWide: isWide)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .frame(height: Self.height)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 760)
        .padding(.horizontal, 20)
        .padding(.bottom, Self.margin)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 680 } action: { isWide = $0 }
    }
}

extension NowPlaying {
    var hasCurrent: Bool { front == .video ? video.hasCurrent : audio.hasCurrent }
}

/// The video in front; its picture and the last button go to its window.
private struct VideoBar: View {
    let isWide: Bool

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video

    var body: some View {
        let step = player.prefs.seekStep
        HStack(spacing: 12) {
            Button("后退 \(step) 秒", systemImage: skipSymbol("gobackward", step)) { video.skip(seconds: -step) }
            Button(video.isPlaying ? "暂停" : "播放", systemImage: video.isPlaying ? "pause.fill" : "play.fill", action: video.togglePlay)
                .font(.system(size: 24))
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
            Button("前进 \(step) 秒", systemImage: skipSymbol("goforward", step)) { video.skip(seconds: step) }
        }
        .font(.system(size: 16))
        .labelStyle(.iconOnly)
        .disabled(video.isLoading)
        HStack(spacing: 10) {
            Button { model.showingVideo = true } label: {
                VideoThumbnail(coverPath: video.cover, seed: video.video?.id, cornerRadius: 6).frame(height: 39)
            }
            .accessibilityLabel("显示视频窗口")
            VStack(alignment: .leading, spacing: 1) {
                Text(video.title).font(.system(size: 12.5, weight: .semibold))
                Text([video.detail, player.sleep.statusText].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                VideoScrubber()
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 12) {
            BarSleepButton()
            if isWide { VolumeSlider() }
            Button("显示视频窗口", systemImage: "macwindow") { model.showingVideo = true }.help("显示视频窗口")
        }
        .font(.system(size: 16))
        .foregroundStyle(.secondary)
        .labelStyle(.iconOnly)
    }
}

private struct BarSleepButton: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        SleepMenu {
            Image(systemName: player.sleep.isActive ? "moon.fill" : "moon")
                .foregroundStyle(player.sleep.isActive ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
        }
        .fixedSize()
    }
}

/// One volume for both players.
private struct VolumeSlider: View {
    @AppStorage("player.volume") private var volume = 1.0

    var body: some View {
        Slider(value: $volume).controlSize(.mini).frame(width: 72).accessibilityLabel("音量")
    }
}

private struct AudioBar: View {
    let isWide: Bool

    @Environment(MainWindow.self) private var window
    @Environment(PlaybackController.self) private var player
    @AppStorage("player.volume") private var volume = 1.0

    var body: some View {
        transport
        nowPlaying
        extras.onChange(of: volume, initial: true) { player.volume = Float(volume) }
    }

    private var transport: some View {
        @Bindable var prefs = player.prefs
        return HStack(spacing: 12) {
            if isWide {
                modeButton("随机播放", "shuffle", active: prefs.mode == .shuffle) { prefs.mode.toggleShuffle() }
            }
            Button("上一首", systemImage: "backward.fill", action: player.previous).disabled(!player.hasPrevious)
            Button(player.isPlaying ? "暂停" : "播放", systemImage: player.isPlaying ? "pause.fill" : "play.fill", action: player.togglePlay)
                .font(.system(size: 24))
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
            Button("下一首", systemImage: "forward.fill", action: player.next).disabled(!player.hasNext)
            if isWide {
                modeButton(prefs.mode.repeatLabel, prefs.mode.repeatSymbol, active: prefs.mode.repeats) { prefs.mode.cycleRepeat() }
            }
        }
        .font(.system(size: 16))
        .labelStyle(.iconOnly)
    }

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            Button { window.showsPlayer = true } label: {
                LocalImage(path: player.work?.mainImageLocalPath, seed: player.work?.productId)
                    .frame(width: 52, height: 39)
                    .clipShape(.rect(cornerRadius: 6))
            }
            .accessibilityLabel("展开播放页")
            .contextMenu { PlayingSourceItem() }
            VStack(alignment: .leading, spacing: 1) {
                Text(player.title).font(.system(size: 12.5, weight: .semibold))
                Text([player.subtitle, player.sleep.statusText].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                AudioScrubber()
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var extras: some View {
        HStack(spacing: 12) {
            panelButton(.lyrics, "字幕", "quote.bubble")
            panelButton(.queue, "播放队列", "list.bullet")
            BarSleepButton()
            RouteButton()
            if isWide { VolumeSlider() }
        }
        .font(.system(size: 16))
        .foregroundStyle(.secondary)
        .labelStyle(.iconOnly)
    }

    private func modeButton(_ title: String, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(active ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
            .help(title)
    }

    private func panelButton(_ panel: MainWindow.Panel, _ title: String, _ symbol: String) -> some View {
        Button(title, systemImage: symbol) { window.toggle(panel) }
            .foregroundStyle(window.panel == panel ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
            .help(title)
    }
}

/// Read the clocks themselves, so only the bar redraws as they tick.
private struct AudioScrubber: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        BarScrubber(position: player.positionMs, duration: player.durationMs, seek: player.seek)
    }
}

private struct VideoScrubber: View {
    @Environment(VideoController.self) private var video

    var body: some View {
        BarScrubber(position: video.positionMs, duration: video.durationMs, seek: video.seek)
    }
}

/// A thin bar to click or drag, thicker under the pointer.
private struct BarScrubber: View {
    let position: Int
    let duration: Int
    let seek: (Int) -> Void

    @State private var dragged: Double?
    @State private var hovering = false

    var body: some View {
        let shown = dragged.map { Int($0 * Double(duration)) } ?? position
        let expanded = hovering || dragged != nil
        HStack(spacing: 6) {
            ScrubTrack(height: expanded ? 6 : 3, position: position, duration: duration, dragged: $dragged, seek: seek)
            if expanded {
                Text("\(Formatting.trackTime(ms: shown)) / \(Formatting.trackTime(ms: duration))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .frame(height: 12)
        .onHover { hovering = $0 }
        .disabled(duration == 0)
    }
}

/// How far playback is, to click or drag along; the seek waits for the
/// release.
struct ScrubTrack: View {
    let height: CGFloat
    let position: Int
    /// Where what is loaded ends.
    var buffered = 0
    let duration: Int
    @Binding var dragged: Double?
    let seek: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if buffered > 0 { Capsule().fill(.quaternary).frame(width: proxy.size.width * fraction(buffered)) }
                Capsule().fill(.secondary).frame(width: proxy.size.width * (dragged ?? fraction(position)))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { dragged = fraction($0, in: proxy.size.width) }
                    .onEnded {
                        seek(Int(fraction($0, in: proxy.size.width) * Double(duration)))
                        dragged = nil
                    }
            )
        }
    }

    private func fraction(_ drag: DragGesture.Value, in width: CGFloat) -> Double {
        min(1, max(0, drag.location.x / width))
    }

    private func fraction(_ ms: Int) -> Double {
        duration > 0 ? min(1, Double(ms) / Double(duration)) : 0
    }
}

extension PlaybackMode {
    var repeats: Bool { self == .loopAll || self == .loopOne }
    var repeatLabel: String { self == .loopOne ? "单曲循环" : "列表循环" }
    var repeatSymbol: String { self == .loopOne ? "repeat.1" : "repeat" }

    mutating func toggleShuffle() {
        self = self == .shuffle ? .sequence : .shuffle
    }

    mutating func cycleRepeat() {
        self = switch self {
        case .loopAll: .loopOne
        case .loopOne: .sequence
        case .sequence, .shuffle: .loopAll
        }
    }
}
