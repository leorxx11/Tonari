import Observation
import SwiftUI

/// Outcomes worth a glance, not a tap: a banner slides in at the top and
/// leaves on its own. Failures of background tasks also land in the inbox.
@Observable
final class Notices {
    struct Notice: Equatable {
        enum Kind {
            case success, failure, info
        }

        let id = UUID()
        let text: String
        let kind: Kind
    }

    var current: Notice?

    func show(_ text: String, _ kind: Notice.Kind = .success) {
        current = Notice(text: text, kind: kind)
    }
}

struct NoticeBanner: View {
    let notices: Notices

    var body: some View {
        if let notice = notices.current {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                switch notice.kind {
                case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failure: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                case .info: Image(systemName: "info.circle.fill").foregroundStyle(.secondary)
                }
                Text(notice.text).font(.subheadline).lineLimit(4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassEffect(in: .rect(cornerRadius: 20))
            .padding(.horizontal)
            .contentShape(.rect)
            .onTapGesture { notices.current = nil }
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: notice.id) {
                // Cancelled when a newer notice replaces this one.
                guard (try? await Task.sleep(for: .seconds(notice.kind == .failure ? 4 : 2.5))) != nil else { return }
                notices.current = nil
            }
        }
    }
}

/// Hosts the banner, and the alerts of failed playback, in a window of its
/// own above sheets and full-screen players, which cover anything drawn in
/// the main window: UIKit refuses an alert from a view something is already
/// presented over, and the refused one blocks every later sheet there.
/// Touches outside the banner and alerts fall through to the app.
final class NoticeWindow: UIWindow {
    private static var shared: NoticeWindow?

    static func install(_ notices: Notices, player: PlaybackController, video: VideoController) {
        guard shared == nil else { return }
        let window = NoticeWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
        window.windowLevel = .alert
        let host = UIHostingController(rootView: NoticeHost(notices: notices, player: player, video: video))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        shared = window
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === rootViewController?.view ? nil : view
    }
}

private struct NoticeHost: View {
    let notices: Notices
    let player: PlaybackController
    let video: VideoController
    @AppStorage(Appearance.preferenceKey) private var appearance = Appearance.system

    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                NoticeBanner(notices: notices).animation(.snappy, value: notices.current)
            }
            .alert(
                "无法播放视频",
                isPresented: Binding(get: { video.errorMessage != nil }, set: { if !$0 { video.errorMessage = nil } })
            ) {
                if video.offersTranscode {
                    Button("播放转码版") { video.setTranscode(true) }
                    Button("取消", role: .cancel) {}
                }
            } message: {
                Text(video.offersTranscode ? "\(video.errorMessage ?? "")\n可以改播 115 的转码版，画质和音质会低一些。" : video.errorMessage ?? "")
            }
            .alert(
                "无法播放",
                isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })
            ) {} message: {
                Text(player.errorMessage ?? "")
            }
            .preferredColorScheme(appearance.colorScheme)
    }
}
