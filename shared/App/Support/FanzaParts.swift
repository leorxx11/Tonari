import SwiftUI
import TonariCore

/// 独占, 配信前 / 新作 and VR, outlined in seal red over the title.
struct FanzaBadges: View {
    let detail: FanzaDetail?

    var body: some View {
        let badges = Self.badges(detail)
        if !badges.isEmpty {
            HStack(spacing: 6) {
                ForEach(badges, id: \.self) { badge in
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.seal)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.seal, lineWidth: 1))
                }
            }
        }
    }

    private static func badges(_ detail: FanzaDetail?) -> [String] {
        guard let detail else { return [] }
        var badges: [String] = []
        if detail.exclusive { badges.append("独占") }
        switch detail.releaseStatus {
        case "preOrder": badges.append("配信前")
        case "new": badges.append("新作")
        default: break
        }
        if detail.contentType == "vr" { badges.append("VR") }
        return badges
    }
}

/// FANZA's pictures come in many shapes (jackets from 4:3 to 16:10, the odd
/// upright one; samples at 3:2, 16:9 or upright), so the gallery frame takes
/// the jacket's and every picture fills it; the full-screen gallery shows
/// them whole.
enum FanzaGallery {
    static func frameRatio(_ jacket: CGSize?) -> CGFloat {
        guard let jacket else { return 3 / 2 }
        return min(max(jacket.width / jacket.height, 4 / 3), 16 / 9)
    }
}
