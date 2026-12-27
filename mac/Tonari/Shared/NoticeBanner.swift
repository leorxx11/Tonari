import SwiftUI

struct NoticeBanner: View {
    let notices: Notices

    var body: some View {
        if let notice = notices.current {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                switch notice.kind {
                case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failure: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                case .info: Image(systemName: "info.circle.fill").foregroundStyle(.secondary)
                }
                Text(notice.text).lineLimit(4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(in: .rect(cornerRadius: 18))
            .frame(maxWidth: 460)
            .padding(.top, 8)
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
