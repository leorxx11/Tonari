import TonariCore

/// What can be put in a group.
enum CollectionMember: Identifiable {
    case work(Work)
    case video(VideoItem)

    var id: String {
        switch self {
        case .work(let work): "work:\(work.productId)"
        case .video(let video): "video:\(video.id)"
        }
    }
}
