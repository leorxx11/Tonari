import SwiftUI
import TonariCore

struct RecentTile: View {
    let item: RecentItem
    var width: CGFloat = 150
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(AppModel.self) private var model

    var body: some View {
        let tile = VStack(alignment: .leading, spacing: 2) {
            LocalImage(path: item.coverPath, seed: item.workId ?? item.entry.id)
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .padding(.bottom, 4)
            Text(item.title).font(.subheadline).lineLimit(1)
            Text(item.caption).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width)
        .contentShape(.rect)
        if let workId = item.workId {
            NavigationLink(value: Route.work(workId)) { tile }.buttonStyle(.plain)
        } else if let playable = PlayableVideo(history: item.entry) {
            Button { model.playVideo(playable, with: video) } label: { tile }
                .buttonStyle(.plain)
        } else if let file = item.entry.remoteFile {
            Button {
                player.play(files: [file], at: 0, sourceName: item.entry.sourceName ?? P115Client.sourceName)
            } label: {
                tile
            }
            .buttonStyle(.plain)
        } else {
            tile
        }
    }
}
