import SwiftUI
import TonariCore

/// What was played last, across the whole page over its own blurred cover:
/// the cover opens it, the button picks it up.
struct HomeBanner: View {
    let heading: String
    let title: String
    let detail: String
    let progress: Double?
    let cover: String?
    let seed: String
    /// The cover's width over its height.
    let ratio: CGFloat
    let playing: Bool
    let open: () -> Void
    let toggle: () -> Void

    private var coverWidth: CGFloat { min(380, 250 * ratio) }

    var body: some View {
        HStack(spacing: 30) {
            Button(action: open) {
                LocalImage(path: cover, seed: seed)
                    .frame(width: coverWidth, height: coverWidth / ratio)
                    .clipShape(.rect(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                Text(heading).foregroundStyle(.secondary)
                Text(title).font(.system(size: 26, weight: .bold)).lineLimit(3).padding(.top, 6)
                Text(detail).foregroundStyle(.secondary).lineLimit(1).padding(.top, 8)
                if let progress { ProgressLine(fraction: progress).frame(maxWidth: 320).frame(height: 4).padding(.top, 14) }
                Button(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill", action: toggle)
                    .buttonStyle(PillButtonStyle(kind: .seal))
                    .padding(.top, 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(28)
        .frame(minHeight: 290)
        .background {
            LocalImage(path: cover, seed: seed)
                .blur(radius: 50, opaque: true)
                .overlay(.black.opacity(0.5))
        }
        .clipShape(.rect(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
    }
}
