import SwiftUI
import TonariCore

/// How a card frames a work's cover: DLsite's 4:3, or upright at the
/// shape of a FANZA poster on FANZA's own wall.
enum CoverShape {
    case landscape, poster

    var aspectRatio: CGFloat {
        switch self {
        case .landscape: 4 / 3
        case .poster: 1032 / 1468
        }
    }
}

/// A work's main image filling the frame it's given. A FANZA poster in a
/// wider frame sits whole in the middle, its sides a blur of itself.
struct WorkArtwork: View {
    let work: Work
    var shape = CoverShape.landscape

    var body: some View {
        if shape == .landscape, Catalog.of(work.productId) == .fanza, let path = work.mainImageLocalPath {
            ZStack {
                LocalImage(path: path).blur(radius: 12, opaque: true)
                LocalImage(path: path, contentMode: .fit)
            }
        } else {
            LocalImage(path: work.mainImageLocalPath, seed: work.productId)
        }
    }
}

/// A work's cover in its card shape, with a small cloud for 115 works (an
/// arrow once fully downloaded) and a heart for favorites in the corner.
struct WorkCover: View {
    let work: Work
    let isRemote: Bool
    var cornerRadius: CGFloat = 8
    var shape = CoverShape.landscape

    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        WorkArtwork(work: work, shape: shape)
            .aspectRatio(shape.aspectRatio, contentMode: .fit)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay(alignment: .bottomTrailing) {
                if isRemote || work.isFavorite {
                    HStack(spacing: 4) {
                        if isRemote {
                            Image(systemName: offline.completeWorkIds.contains(work.productId) ? "arrow.down.circle.fill" : "icloud.fill")
                        }
                        if work.isFavorite { Image(systemName: "heart.fill") }
                    }
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.45), in: .capsule)
                    .padding(6)
                }
            }
    }
}

nonisolated extension Work {
    /// Up to two voice actors, the circle when none are known.
    var castLine: String? {
        guard !voiceActors.isEmpty else { return circleName }
        let names = voiceActors.prefix(2).joined(separator: "、")
        return voiceActors.count > 2 ? names + " 等" : names
    }

    /// Voice actors · circle, then any extras, skipping what's unknown.
    func creditLine(_ extras: String?...) -> String {
        ([voiceActors.isEmpty ? nil : voiceActors.joined(separator: "、"), circleName] + extras)
            .compactMap(\.self).joined(separator: " · ")
    }
}

struct RatingStars: View {
    let rating: Double
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                let value = Double(i)
                Image(systemName: rating >= value ? "star.fill" : rating >= value - 0.5 ? "star.leadinghalf.filled" : "star")
            }
        }
        .font(.system(size: size))
        .foregroundStyle(.orange)
    }
}

struct WorkGridCell: View {
    let work: Work
    let isRemote: Bool
    var shape = CoverShape.landscape

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WorkCover(work: work, isRemote: isRemote, shape: shape)
                .padding(.bottom, 4)
            Text(work.displayTitle)
                .font(.subheadline)
                .lineLimit(1)
            Text(work.castLine ?? " ")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }
}

struct WorkListRow: View {
    let work: Work
    let isRemote: Bool
    let trackCount: Int
    var shape = CoverShape.landscape

    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        HStack(spacing: 12) {
            WorkArtwork(work: work, shape: shape)
                .frame(width: shape == .poster ? 44 : 64, height: shape == .poster ? 62 : 48)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(work.displayTitle).lineLimit(1)
                Text(work.creditLine())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if work.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                if isRemote {
                    Image(systemName: offline.completeWorkIds.contains(work.productId) ? "arrow.down.circle" : "icloud")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            // FANZA works are videos, which have no tracks to count.
            if Catalog.of(work.productId) == .dlsite {
                Text("\(trackCount) 首")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One work to a row with the cover at full width; replaces the old card.
struct WorkCoverCell: View {
    let work: Work
    let isRemote: Bool
    var shape = CoverShape.landscape

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WorkCover(work: work, isRemote: isRemote, cornerRadius: 12, shape: shape)
                .padding(.bottom, 6)
            Text(work.displayTitle)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(work.creditLine(work.releaseDate.map(Formatting.date)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }
}

extension View {
    /// Long-press preview and menu shared by every place a work is listed.
    /// Play starts the audio, or the video when there are no tracks; without
    /// a track count or a video it is left out.
    func workContextMenu(_ work: Work, trackCount: Int?, hasVideo: Bool, removeFromCollection: (() -> Void)? = nil) -> some View {
        modifier(WorkContextMenu(work: work, trackCount: trackCount, hasVideo: hasVideo, removeFromCollection: removeFromCollection))
    }
}

private struct WorkContextMenu: ViewModifier {
    let work: Work
    let trackCount: Int?
    let hasVideo: Bool
    let removeFromCollection: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(OfflineDownloads.self) private var offline
    @Environment(\.appDatabase) private var database

    func body(content: Content) -> some View {
        content.contextMenu {
            if let trackCount, trackCount > 0 {
                Button("播放", systemImage: "play.fill", action: play)
            } else if hasVideo {
                Button("播放", systemImage: "play.fill", action: playVideo)
            }
            Button(work.isFavorite ? "取消收藏" : "添加收藏", systemImage: work.isFavorite ? "heart.slash" : "heart") {
                try! database.setFavorite(work.productId, !work.isFavorite)
            }
            Button("加入分组…", systemImage: "folder.badge.plus") {
                model.collectionPicker = .work(work)
            }
            if offline.entry(work.productId) != nil {
                Button("删除下载", systemImage: "xmark.circle", role: .destructive) {
                    offline.drop(work.productId)
                    model.notices.show("已删除下载")
                }
            } else if offline.canKeep(work), trackCount != 0 {
                Button("下载到本机", systemImage: "arrow.down.circle") {
                    offline.keep(work)
                    model.notices.downloadAdded(paused: offline.paused)
                }
            }
            Button("重新扫描", systemImage: "arrow.clockwise") { model.rescanWork(work, database: database) }
                .disabled(model.tasks.isBusy)
            if let removeFromCollection {
                Button("移出分组", systemImage: "folder.badge.minus", role: .destructive, action: removeFromCollection)
            } else {
                Button("移除作品", systemImage: "trash", role: .destructive) { model.removingWork = work }
            }
        } preview: {
            VStack(alignment: .leading, spacing: 4) {
                WorkCover(work: work, isRemote: false, cornerRadius: 0)
                Group {
                    Text(work.displayTitle).font(.headline).lineLimit(2)
                    Text(work.creditLine()).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 12)
            .frame(width: 320)
            // The preview is hosted apart from the view tree and inherits none of its environment.
            .environment(offline)
        }
    }

    private func play() {
        player.playWork(work.productId, database: database)
    }

    private func playVideo() {
        let target = try! database.reader.read { try VideoQueries.playTarget(of: work.productId, $0) }!
        model.playVideo(target, with: video)
    }
}
