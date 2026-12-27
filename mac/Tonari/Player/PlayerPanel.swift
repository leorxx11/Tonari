import SwiftUI
import TonariCore

/// Subtitles or the queue, one at a time beside the page.
struct PlayerPanel: View {
    let panel: MainWindow.Panel?

    @Environment(PlaybackController.self) private var player

    var body: some View {
        switch panel {
        case .lyrics: LyricsPanel(subtitle: player.currentSubtitle)
        case .queue where player.hasCurrent: QueuePanel()
        default: Color.clear
        }
    }
}

/// Subtitles as Apple Music shows lyrics: the current line bright, the rest
/// dimmed, scrolling along with playback. Scrolling by hand pauses the
/// follow for a few seconds; clicking a line jumps there.
private struct LyricsPanel: View {
    let subtitle: Subtitle?

    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @State private var holdUntil: Date?

    var body: some View {
        if let subtitle, !subtitle.originalLinesJson.isEmpty {
            let current = subtitle.lineIndex(at: player.positionMs)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(Array(subtitle.originalLinesJson.enumerated()), id: \.offset) { index, line in
                            Text(line.text)
                                .font(.system(size: 21, weight: .bold))
                                .opacity(index == current ? 1 : 0.3)
                                .animation(.spring(duration: 0.4), value: current)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                                .onTapGesture {
                                    holdUntil = nil
                                    player.seek(to: subtitle.positionMs(ofLine: index))
                                }
                                .id(index)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 40)
                }
                .scrollIndicators(.never)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting {
                        holdUntil = .distantFuture
                    } else if phase == .idle, holdUntil == .distantFuture {
                        holdUntil = .now.addingTimeInterval(3)
                    }
                }
                .onChange(of: current) { _, current in
                    guard let current, holdUntil.map({ Date.now > $0 }) ?? true else { return }
                    withAnimation(.spring(duration: 0.6)) { proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: 0.3)) }
                }
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: 0.3)) }
                }
            }
            .id(subtitle.trackId)
            .contextMenu {
                let store = PlaybackStore(database: database)
                Text("字幕时间 \(Formatting.offset(ms: subtitle.timeOffsetMs))")
                Button("提前 0.1 秒") { try! store.shiftSubtitle(of: subtitle.trackId, byMs: -100) }
                Button("推后 0.1 秒") { try! store.shiftSubtitle(of: subtitle.trackId, byMs: 100) }
                Button("重置") { try! store.resetSubtitleOffset(of: subtitle.trackId) }
                    .disabled(subtitle.timeOffsetMs == 0)
            }
        } else {
            ContentUnavailableView("这首没有字幕", systemImage: "quote.bubble")
        }
    }
}

/// Playback options as capsules, then what plays next.
private struct QueuePanel: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        @Bindable var prefs = player.prefs
        let upcoming = Array(player.index + 1..<player.count)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { prefs.mode.toggleShuffle() } label: {
                    capsule(active: prefs.mode == .shuffle) { Image(systemName: "shuffle") }
                }
                .help("随机播放")
                Button { prefs.mode.cycleRepeat() } label: {
                    capsule(active: prefs.mode.repeats) { Image(systemName: prefs.mode.repeatSymbol) }
                }
                .help(prefs.mode.repeatLabel)
                SleepMenu {
                    capsule(active: player.sleep.isActive) { Image(systemName: player.sleep.isActive ? "moon.fill" : "moon") }
                }
                Menu {
                    Picker("播放速度", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                        ForEach(PlayerPrefs.rates, id: \.self) { Text("\($0.formatted())x") }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    capsule(active: player.rate != 1) { Text("\(player.rate.formatted())x") }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .help("播放速度")
            }
            .buttonStyle(.plain)
            .padding(.bottom, 20)
            Text("继续播放").font(.title3.bold()).padding(.bottom, 6)
            if upcoming.isEmpty {
                Text("已经是最后一首").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(upcoming, id: \.self) { index in
                            Button { player.play(at: index) } label: { row(index) }.buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.top, 20)
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 10) {
            LocalImage(path: player.work?.mainImageLocalPath, seed: player.work?.productId)
                .frame(width: 44, height: 33)
                .clipShape(.rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 1) {
                Text(player.title(at: index)).fontWeight(.medium)
                let ms = player.durationMs(at: index)
                if ms > 0 { Text(Formatting.trackTime(ms: ms)).font(.callout).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    private func capsule(active: Bool, @ViewBuilder content: () -> some View) -> some View {
        content()
            .fontWeight(.semibold)
            .foregroundStyle(active ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(.primary.opacity(active ? 0.16 : 0.06), in: .capsule)
            .contentShape(.capsule)
    }
}
