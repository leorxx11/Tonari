import SwiftUI
import TonariCore

struct ImportCommand: View {
    let window: MainWindow
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("导入文件夹…") {
            openWindow(id: "main")
            window.pickingFolder = true
        }
        .keyboardShortcut("o")
        .disabled(model.tasks.isBusy)
    }
}

struct PlaybackMenu: View {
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
