import SwiftUI
import TonariCore

/// The glass panel over the picture: volume, transport and tools, then the
/// scrubber between its times.
struct VideoControls: View {
    let host: VideoWindowHost
    let notices: Notices
    @Binding var dragged: Double?

    @Environment(VideoController.self) private var video
    @Environment(PlaybackController.self) private var audio
    @AppStorage("player.volume") private var volume = 1.0

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                HStack(spacing: 8) {
                    Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
                    Slider(value: $volume).controlSize(.mini).tint(.white).frame(width: 74).accessibilityLabel("音量")
                    Spacer()
                    tools
                }
                .font(.system(size: 14))
                transport
            }
            scrubber
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 460)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var transport: some View {
        let step = audio.prefs.seekStep
        return HStack(spacing: 20) {
            Button("后退 \(step) 秒", systemImage: skipSymbol("gobackward", step)) { video.skip(seconds: -step) }
            Button(video.isPlaying ? "暂停" : "播放", systemImage: video.isPlaying ? "pause.fill" : "play.fill", action: video.togglePlay)
                .font(.system(size: 26))
                .frame(width: 30, height: 30)
                .contentTransition(.symbolEffect(.replace))
            Button("前进 \(step) 秒", systemImage: skipSymbol("goforward", step)) { video.skip(seconds: step) }
        }
        .font(.system(size: 18))
        .labelStyle(.iconOnly)
        .disabled(video.isLoading)
    }

    private var tools: some View {
        HStack(spacing: 13) {
            Menu {
                Picker("播放速度", selection: Binding(get: { video.rate }, set: { video.setRate($0) })) {
                    ForEach(PlayerPrefs.rates, id: \.self) { Text("\($0.formatted())x") }
                }
                .pickerStyle(.inline)
            } label: {
                Text("\(video.rate.formatted())x").font(.system(size: 12.5, weight: .semibold).monospacedDigit())
            }
            .modifier(BareMenu())
            .help("播放速度")
            SleepMenu { Image(systemName: audio.sleep.isActive ? "moon.fill" : "moon") }.fixedSize()
            Menu { VideoMoreItems(notices: notices) } label: { Image(systemName: "ellipsis").frame(width: 18, height: 18) }
                .modifier(BareMenu())
                .accessibilityLabel("更多")
            Button(host.isFullScreen ? "退出全屏" : "全屏", systemImage: host.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                host.toggleFullScreen()
            }
            .labelStyle(.iconOnly)
        }
    }

    private var scrubber: some View {
        let duration = video.durationMs
        let position = dragged.map { Int($0 * Double(duration)) } ?? video.positionMs
        return HStack(spacing: 10) {
            time(Formatting.trackTime(ms: position), alignment: .trailing)
            ScrubTrack(
                height: dragged == nil ? 5 : 8, position: video.positionMs, buffered: video.positionMs + video.bufferedMs,
                duration: duration, dragged: $dragged, seek: video.seek
            )
            time("-" + Formatting.trackTime(ms: max(0, duration - position)), alignment: .leading)
        }
        .font(.system(size: 11).monospacedDigit())
        .frame(height: 16)
        .disabled(duration == 0)
    }

    /// As wide as the longest it gets: a track that moves while dragged
    /// slips from under the pointer.
    private func time(_ text: String, alignment: Alignment) -> some View {
        Text("-" + Formatting.trackTime(ms: video.durationMs)).hidden().overlay(alignment: alignment) { Text(text).fixedSize() }
    }
}

/// Puts the controls at the bottom center and lets them be dragged from there
/// by any part that isn't a control, whole inside the window.
struct MovableControls: ViewModifier {
    let stage: CGSize
    @Binding var offset: CGSize
    @Binding var moving: Bool

    @State private var size = CGSize.zero
    @GestureState private var drag = CGSize.zero

    private static let bottom: CGFloat = 22
    private static let margin: CGFloat = 12
    /// Clear of the title, where a drag moves the window.
    private static let top: CGFloat = 48

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentShape(.rect(cornerRadius: 20))
            // Measured in the window: the controls move under the pointer.
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($drag) { value, drag, _ in drag = value.translation }
                    .onChanged { _ in moving = true }
                    .onEnded {
                        offset = placed($0.translation)
                        moving = false
                    }
            )
            .offset(placed(drag))
            .padding(.horizontal, 16)
            .padding(.bottom, Self.bottom)
            .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func placed(_ drag: CGSize) -> CGSize {
        let side = (stage.width - size.width) / 2 - Self.margin
        let up = stage.height - size.height - Self.bottom - Self.top
        return CGSize(
            width: min(max(offset.width + drag.width, -side), side),
            height: min(max(offset.height + drag.height, -up), Self.bottom - Self.margin)
        )
    }
}

private struct BareMenu: ViewModifier {
    func body(content: Content) -> some View {
        content.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

/// What the video playing offers beyond transport.
private struct VideoMoreItems: View {
    let notices: Notices

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("截取画面设为封面", systemImage: "camera") {
            Task {
                let saved = await video.captureCover()
                saved ? notices.show("已设为封面") : notices.show("截图失败，请稍后再试", .failure)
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
                notices.show("已加入视频库")
            }
        }
        if video.workId != nil || video.origin != nil { Divider() }
        if let workId = video.workId {
            Button("查看作品", systemImage: "info.circle") {
                window.openWork(workId, in: model)
                openWindow(id: "main")
            }
        }
        if let origin = video.origin {
            Button("查看所在文件夹", systemImage: "folder") {
                window.openFolder(origin, in: model)
                openWindow(id: "main")
            }
        }
    }
}
