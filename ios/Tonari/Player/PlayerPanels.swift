import SwiftUI
import TonariCore

/// Subtitles as Apple Music shows lyrics: the current line bright, the rest
/// dimmed, scrolling along with playback. Scrolling by hand pauses the
/// follow for a few seconds; tapping a line jumps there.
struct LyricsPanel: View {
    let subtitle: Subtitle?
    /// Height of the controls floating over the bottom; lines fade out above
    /// them instead of the panel shrinking.
    var bottomCover: CGFloat = 0
    /// A tap between lines, which brings the controls back.
    var onBlankTap: () -> Void = {}
    /// The finger is dragging on toward later lines, which hides the controls.
    var onScrollOn: () -> Void = {}
    /// The finger let go while the lyrics still glide back toward earlier
    /// lines, which brings the controls back. As in Apple Music, a drag that
    /// stops before letting go, or one still held, never does.
    var onFlickBack: () -> Void = {}

    @Environment(PlaybackController.self) private var player
    @State private var holdUntil: Date?
    @State private var dragging = false
    @State private var lastDragStep: CGFloat = 0

    var body: some View {
        if let subtitle, !subtitle.originalLinesJson.isEmpty {
            let current = subtitle.lineIndex(at: player.positionMs)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(Array(subtitle.originalLinesJson.enumerated()), id: \.offset) { index, line in
                            Text(line.text)
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(.primary)
                                .opacity(index == current ? 1 : 0.28)
                                .scaleEffect(index == current ? 1 : 0.97, anchor: .leading)
                                .animation(.spring(duration: 0.4), value: current)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 28)
                                .contentShape(.rect)
                                .onTapGesture {
                                    holdUntil = nil
                                    player.seek(to: subtitle.positionMs(ofLine: index))
                                }
                                .id(index)
                        }
                    }
                    .padding(.vertical, 120)
                }
                .scrollIndicators(.hidden)
                .background { Color.clear.contentShape(.rect).onTapGesture(perform: onBlankTap) }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { old, new in
                    guard dragging, new != old else { return }
                    lastDragStep = new - old
                    if lastDragStep > 1 { onScrollOn() }
                }
                // Gliding on after the finger lifts means it let go still moving.
                // The phase context's velocity can't tell the direction: it often
                // reads zero on that change, so the last step of the drag does.
                .onScrollPhaseChange { old, phase in
                    dragging = phase == .interacting
                    if old == .interacting, phase == .decelerating, lastDragStep < 0 {
                        onFlickBack()
                    }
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
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 48)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 72)
                    Color.clear.frame(height: bottomCover)
                }
            }
        } else {
            ContentUnavailableView("此音轨没有字幕", systemImage: "quote.bubble")
                .contentShape(.rect)
                .onTapGesture(perform: onBlankTap)
        }
    }
}

/// Apple Music's queue: playback options as capsules, then what plays next.
struct QueuePanel: View {
    @Binding var showingSleep: Bool
    @Environment(PlaybackController.self) private var player

    var body: some View {
        @Bindable var prefs = player.prefs
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                option("随机播放", symbol: "shuffle", active: prefs.mode == .shuffle) {
                    prefs.mode = prefs.mode == .shuffle ? .sequence : .shuffle
                }
                option(
                    prefs.mode == .loopOne ? "单曲循环" : "列表循环", symbol: prefs.mode == .loopOne ? "repeat.1" : "repeat",
                    active: prefs.mode == .loopAll || prefs.mode == .loopOne
                ) {
                    prefs.mode = switch prefs.mode {
                    case .loopAll: .loopOne
                    case .loopOne: .sequence
                    case .sequence, .shuffle: .loopAll
                    }
                }
                option("睡眠定时", symbol: player.sleep.isActive ? "moon.zzz.fill" : "moon.zzz", active: player.sleep.isActive) {
                    showingSleep = true
                }
                Menu {
                    Picker("播放速度", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                        ForEach(PlayerPrefs.rates, id: \.self) { Text("\($0.formatted())x") }
                    }
                } label: {
                    capsule(active: player.rate != 1) {
                        Text("\(player.rate.formatted())x").font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding(.top, 18)
            VStack(alignment: .leading, spacing: 2) {
                Text("继续播放").font(.title3.bold())
                Text("来自 \(player.subtitle)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.top, 20)
            .padding(.bottom, 8)
            let upcoming = Array(player.index + 1..<player.count)
            if upcoming.isEmpty {
                Text("已经是最后一首").foregroundStyle(.secondary).padding(.top, 12)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(upcoming, id: \.self) { index in
                            Button {
                                player.play(at: index)
                            } label: {
                                row(index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 12) {
            PlayerArtwork(path: player.work?.mainImageLocalPath, seed: player.work?.productId, cornerRadius: 6)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.title(at: index)).font(.body).lineLimit(1)
                let ms = player.durationMs(at: index)
                if ms > 0 {
                    Text(Formatting.trackTime(ms: ms)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    private func option(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            capsule(active: active) {
                Image(systemName: symbol).font(.body.weight(.semibold)).contentTransition(.symbolEffect(.replace))
            }
        }
        .accessibilityLabel(title)
    }

    private func capsule(active: Bool, @ViewBuilder content: () -> some View) -> some View {
        content()
            .foregroundStyle(active ? Color.primary : .secondary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(.primary.opacity(active ? 0.16 : 0.06), in: .capsule)
    }
}

struct SleepTimerSheet: View {
    @Environment(PlaybackController.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var prefs = player.prefs
        let sleep = player.sleep
        NavigationStack {
            List {
                if let status = sleep.statusText {
                    Section {
                        LabeledContent("当前", value: status)
                        Button("取消定时", role: .destructive) {
                            sleep.cancel()
                            dismiss()
                        }
                    }
                }
                Section {
                    ForEach(SleepTimer.presetMinutes, id: \.self) { minutes in
                        Button("\(minutes) 分钟") { start(seconds: minutes * 60) }
                    }
                    NavigationLink("自定义") { CustomSleepView(start: start) }
                    Toggle("播完当前曲目再停止", isOn: $prefs.sleepFinishCurrentTrack)
                        // The list tints rows with the label color, which is white here.
                        .tint(.green)
                } header: {
                    Text("按时间")
                }
                Section("按曲数") {
                    ForEach(SleepTimer.presetTrackCounts, id: \.self) { count in
                        Button(count == 1 ? "播完本曲" : "播完 \(count) 曲") {
                            sleep.stopAfter(tracks: count)
                            dismiss()
                        }
                    }
                }
            }
            .tint(.primary)
            .navigationTitle("睡眠定时")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func start(seconds: Int) {
        player.sleep.start(seconds: seconds)
        dismiss()
    }
}

private struct CustomSleepView: View {
    let start: (Int) -> Void
    @State private var hours = 0
    @State private var minutes = 30

    var body: some View {
        VStack {
            HStack(spacing: 0) {
                Picker("小时", selection: $hours) {
                    ForEach(0..<6) { Text("\($0) 小时") }
                }
                Picker("分钟", selection: $minutes) {
                    ForEach(0..<60) { Text("\($0) 分钟") }
                }
            }
            .pickerStyle(.wheel)
            Button("开始") { start(hours * 3600 + minutes * 60) }
                .buttonStyle(.borderedProminent)
                .disabled(hours == 0 && minutes == 0)
            Spacer()
        }
        .navigationTitle("自定义")
        .navigationBarTitleDisplayMode(.inline)
    }
}
