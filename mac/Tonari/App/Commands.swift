import SwiftUI
import TonariCore

struct ImportCommand: View {
    let window: MainWindow
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Button("导入 DLsite 作品…") { pick(.works(.dlsite)) }.keyboardShortcut("o")
            Button("导入 FANZA 作品…") { pick(.works(.fanza)) }.keyboardShortcut("o", modifiers: [.command, .shift])
            Button("导入视频…") { pick(.videos) }
        }
        .disabled(model.tasks.isBusy)
    }

    private func pick(_ kind: ImportKind) {
        openWindow(id: "main")
        window.pickFiles(for: kind)
    }
}

struct SearchCommand: View {
    let window: MainWindow
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("搜索") {
            openWindow(id: "main")
            window.search(in: model)
        }
        .keyboardShortcut("f")
    }
}

/// Works whichever player is in front, or the preview while one is open.
struct PlaybackMenu: View {
    let window: MainWindow
    let model: AppModel
    let nowPlaying: NowPlaying

    var body: some View {
        if let preview = window.preview {
            Button("播放 / 暂停", action: preview.toggle).keyboardShortcut(.space, modifiers: [])
        } else {
            switch nowPlaying.front {
            case .audio: AudioMenu(window: window, player: nowPlaying.audio)
            case .video: VideoMenu(model: model, video: nowPlaying.video, step: nowPlaying.audio.prefs.seekStep)
            }
        }
    }
}

private struct VideoMenu: View {
    let model: AppModel
    let video: VideoController
    let step: Int

    var body: some View {
        Group {
            Button(video.isPlaying ? "暂停" : "播放", action: video.togglePlay)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(video.isLoading)
            Divider()
            Button("快进 \(step) 秒") { video.skip(seconds: step) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("快退 \(step) 秒") { video.skip(seconds: -step) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button("显示视频窗口") { model.showingVideo = true }
        }
        .disabled(!video.hasCurrent)
    }
}

private struct AudioMenu: View {
    let window: MainWindow
    let player: PlaybackController

    var body: some View {
        let step = player.prefs.seekStep
        Group {
            Button(player.isPlaying ? "暂停" : "播放", action: player.togglePlay)
                .keyboardShortcut(.space, modifiers: [])
            Button("下一首", action: player.next)
                .keyboardShortcut(.rightArrow)
                .disabled(!player.hasNext)
            Button("上一首", action: player.previous)
                .keyboardShortcut(.leftArrow)
                .disabled(!player.hasPrevious)
            Divider()
            Button("快进 \(step) 秒") { player.skip(seconds: step) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("快退 \(step) 秒") { player.skip(seconds: -step) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button(window.shownPanel == .lyrics ? "隐藏字幕" : "显示字幕") { window.toggle(.lyrics) }
            Button(window.shownPanel == .queue ? "隐藏播放队列" : "显示播放队列") { window.toggle(.queue) }
        }
        .disabled(!player.hasCurrent)
    }
}
