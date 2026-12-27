import AVKit
import SwiftUI
import TonariCore

struct SleepMenu<Icon: View>: View {
    @ViewBuilder let icon: () -> Icon

    @Environment(PlaybackController.self) private var player

    var body: some View {
        @Bindable var prefs = player.prefs
        let sleep = player.sleep
        Menu {
            if let status = sleep.statusText {
                Text(status)
                Button("取消定时") { sleep.cancel() }
                Divider()
            }
            ForEach(SleepTimer.presetMinutes, id: \.self) { minutes in
                Button("\(minutes) 分钟") { sleep.start(seconds: minutes * 60) }
            }
            Divider()
            ForEach(SleepTimer.presetTrackCounts, id: \.self) { count in
                Button(count == 1 ? "播完本曲" : "播完 \(count) 曲") { sleep.stopAfter(tracks: count) }
            }
            Divider()
            Toggle("到时间后播完当前曲目", isOn: $prefs.sleepFinishCurrentTrack)
        } label: {
            icon()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("睡眠定时")
        .accessibilityLabel("睡眠定时")
    }
}

/// The output device's own glyph under a see-through system route picker,
/// which opens the AirPlay menu.
struct RouteButton: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        Image(systemName: player.route.symbol)
            .frame(width: 22, height: 22)
            .overlay { RoutePicker(player: player.player) }
            .help(player.route.name ?? "隔空播放")
    }
}

private struct RoutePicker: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        for state in [AVRoutePickerView.ButtonState.normal, .normalHighlighted, .active, .activeHighlighted] {
            view.setRoutePickerButtonColor(.clear, for: state)
        }
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
