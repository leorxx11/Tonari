import SwiftUI
import TonariCore

/// The player filling the window (docs/design/mac-player.html): the cover
/// over the controls, with subtitles or the queue beside them. With neither,
/// the cover takes the middle.
struct FullPlayer: View {
    @Environment(MainWindow.self) private var window
    @Environment(PlaybackController.self) private var player
    @AppStorage("player.volume") private var volume = 1.0

    private var hasSubtitle: Bool { player.currentSubtitle?.originalLinesJson.isEmpty == false }

    private var panel: MainWindow.Panel? {
        window.playerPanel == .lyrics && !hasSubtitle ? nil : window.playerPanel
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                cover
                titles.padding(.top, 20)
                FullScrubber().padding(.top, 12)
                transport.padding(.top, 8)
                volumeRow.padding(.top, 14)
            }
            .frame(maxWidth: panel == nil ? 600 : 520)
            .padding(.leading, panel == nil ? 40 : 56)
            .padding(.trailing, panel == nil ? 40 : 20)
            .padding(.top, 52)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let panel {
                Group {
                    switch panel {
                    case .lyrics: LyricsPanel(subtitle: player.currentSubtitle, fontSize: 28)
                    case .queue: QueuePanel().padding(.top, 52)
                    }
                }
                .padding(.trailing, 32)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) { topBar }
        .background { background }
        .animation(.spring(duration: 0.45), value: panel)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.primary)
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            roundButton("收起", "chevron.down", active: false) { window.showsPlayer = false }
                .keyboardShortcut(.cancelAction)
            Spacer()
            roundButton("字幕", "quote.bubble", active: panel == .lyrics) { window.toggle(.lyrics) }
                .disabled(!hasSubtitle)
            roundButton("播放队列", "list.bullet", active: panel == .queue) { window.toggle(.queue) }
        }
        // Clear of the window's own buttons.
        .padding(.leading, 88)
        .padding(.trailing, 14)
        .padding(.top, 10)
    }

    private func roundButton(_ title: String, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(.white.opacity(active ? 0.26 : 0.1), in: .circle)
                .contentShape(.circle)
        }
        .help(title)
        .accessibilityLabel(title)
    }

    /// The cover blurred into a dark tint, which also moves the window: the
    /// title bar is covered.
    private var background: some View {
        ZStack {
            Color(white: 0.2)
            if let path = player.work?.mainImageLocalPath {
                LocalImage(path: path).blur(radius: 60).opacity(0.85)
            }
            LinearGradient(colors: [.black.opacity(0.34), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }

    private var cover: some View {
        LocalImage(path: player.work?.mainImageLocalPath, seed: player.work?.productId)
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 12))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 12)
    }

    private var titles: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(player.title).font(.system(size: 18, weight: .bold))
                Text([player.subtitle, player.sleep.statusText].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Picker("播放速度", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(PlayerPrefs.rates, id: \.self) { Text("\($0.formatted())x") }
            }
            .pickerStyle(.menu)
            if let subtitle = player.currentSubtitle {
                Divider()
                SubtitleOffsetItems(subtitle: subtitle)
            }
            Divider()
            PlayingSourceItem()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.1), in: .circle)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("更多")
    }

    private var transport: some View {
        let step = player.prefs.seekStep
        return HStack {
            Button("上一首", systemImage: "backward.fill", action: player.previous).disabled(!player.hasPrevious)
            Spacer()
            Button("后退 \(step) 秒", systemImage: skipSymbol("gobackward", step)) { player.skip(seconds: -step) }
            Spacer()
            Button(player.isPlaying ? "暂停" : "播放", systemImage: player.isPlaying ? "pause.fill" : "play.fill", action: player.togglePlay)
                .font(.system(size: 40))
                .frame(width: 48, height: 48)
                .contentTransition(.symbolEffect(.replace))
            Spacer()
            Button("前进 \(step) 秒", systemImage: skipSymbol("goforward", step)) { player.skip(seconds: step) }
            Spacer()
            Button("下一首", systemImage: "forward.fill", action: player.next).disabled(!player.hasNext)
        }
        .font(.system(size: 22))
        .labelStyle(.iconOnly)
        .padding(.horizontal, 14)
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            Slider(value: $volume).controlSize(.mini).tint(.white).accessibilityLabel("音量")
            Image(systemName: "speaker.wave.3.fill")
            SleepMenu { Image(systemName: player.sleep.isActive ? "moon.fill" : "moon").font(.system(size: 16)) }
                .fixedSize()
                .padding(.leading, 12)
            RouteButton().font(.system(size: 16))
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }
}

/// SF Symbols has numbered skip glyphs for common steps only.
func skipSymbol(_ base: String, _ seconds: Int) -> String {
    [5, 10, 15, 30, 45, 60, 75, 90].contains(seconds) ? "\(base).\(seconds)" : base
}

/// The page's own bar, the times under it.
private struct FullScrubber: View {
    @Environment(PlaybackController.self) private var player
    @State private var dragged: Double?

    var body: some View {
        let duration = player.durationMs
        let position = dragged.map { Int($0 * Double(duration)) } ?? player.positionMs
        VStack(spacing: 3) {
            ScrubTrack(height: 6, position: player.positionMs, duration: duration, dragged: $dragged, seek: player.seek).frame(height: 14)
            HStack {
                Text(Formatting.trackTime(ms: position))
                Spacer()
                Text("-" + Formatting.trackTime(ms: max(0, duration - position)))
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .disabled(duration == 0)
    }
}
