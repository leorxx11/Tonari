import SwiftUI
import TonariCore

/// The capsule floating over the bottom of every page. In a narrow window it
/// drops shuffle, repeat and volume.
struct PlayerBar: View {
    static let height: CGFloat = 58
    static let margin: CGFloat = 16

    @Environment(MainWindow.self) private var window
    @Environment(PlaybackController.self) private var player
    @AppStorage("player.volume") private var volume = 1.0
    @State private var isWide = true

    var body: some View {
        HStack(spacing: 14) {
            transport
            nowPlaying
            extras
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
        .onChange(of: volume, initial: true) { player.volume = Float(volume) }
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
                Scrubber()
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var extras: some View {
        HStack(spacing: 12) {
            panelButton(.lyrics, "字幕", "quote.bubble")
            panelButton(.queue, "播放队列", "list.bullet")
            SleepMenu {
                Image(systemName: player.sleep.isActive ? "moon.fill" : "moon")
                    .foregroundStyle(player.sleep.isActive ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
            }
            .fixedSize()
            RouteButton()
            if isWide {
                Slider(value: $volume).controlSize(.mini).frame(width: 72).accessibilityLabel("音量")
            }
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

/// A thin bar to click or drag, thicker under the pointer. It reads the clock
/// itself, so only the bar redraws as it ticks.
private struct Scrubber: View {
    @Environment(PlaybackController.self) private var player
    @State private var dragged: Double?
    @State private var hovering = false

    var body: some View {
        let duration = player.durationMs
        let position = dragged.map { Int($0 * Double(duration)) } ?? player.positionMs
        let expanded = hovering || dragged != nil
        HStack(spacing: 6) {
            ScrubTrack(height: expanded ? 6 : 3, dragged: $dragged)
            if expanded {
                Text("\(Formatting.trackTime(ms: position)) / \(Formatting.trackTime(ms: duration))")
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

/// How far the track is, to click or drag along; the seek waits for the
/// release.
struct ScrubTrack: View {
    let height: CGFloat
    @Binding var dragged: Double?

    @Environment(PlaybackController.self) private var player

    var body: some View {
        let duration = Double(player.durationMs)
        let live = duration > 0 ? min(1, Double(player.positionMs) / duration) : 0
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.secondary).frame(width: proxy.size.width * (dragged ?? live))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { dragged = min(1, max(0, $0.location.x / proxy.size.width)) }
                    .onEnded { _ in
                        player.seek(to: Int(dragged! * duration))
                        dragged = nil
                    }
            )
        }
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
