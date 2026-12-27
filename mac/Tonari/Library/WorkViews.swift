import AppKit
import SwiftUI
import TonariCore

/// Works in the chosen layout, kept up to date with the library.
struct WorkList<Empty: View>: View {
    /// Changes along with what `fetch` asks for.
    let key: String
    var collectionId: String?
    let fetch: @Sendable (Database) throws -> [Work]
    @ViewBuilder let empty: () -> Empty

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var works: [Work] = []
    @State private var trackCounts: [String: Int] = [:]
    @State private var loaded = false

    var body: some View {
        ScrollView {
            if model.viewMode == .list {
                LazyVStack(spacing: 0) {
                    ForEach(Array(works.enumerated()), id: \.element.id) { index, work in
                        WorkRow(work: work, trackCount: trackCount(work), striped: index.isMultiple(of: 2), collectionId: collectionId)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 18, alignment: .top)], spacing: 22) {
                    ForEach(works) { WorkTile(work: $0, trackCount: trackCount($0), collectionId: collectionId) }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if loaded && works.isEmpty { empty() }
        }
        .navigationSubtitle(works.isEmpty ? "" : "\(works.count) 部作品")
        .task(id: key) {
            await database.observe({ [fetch] db in (try fetch(db), try WorkQueries.trackCounts(db)) }) {
                works = $0.0
                trackCounts = $0.1
                loaded = true
            }
        }
    }

    private func trackCount(_ work: Work) -> Int { trackCounts[work.productId] ?? 0 }
}

struct ViewModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("视图", selection: Binding(get: { model.viewMode == .list ? .list : .grid }, set: { model.viewMode = $0 })) {
            ForEach([AppModel.ViewMode.grid, .list], id: \.self) { Label($0.label, systemImage: $0.systemImage) }
        }
        .pickerStyle(.segmented)
    }
}

/// A cover over the title and cast. Clicking opens the work; the button that
/// shows up under the pointer plays it.
struct WorkTile: View {
    let work: Work
    let trackCount: Int
    var collectionId: String?

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @State private var hovering = false

    var body: some View {
        Button { model.push(.work(work.productId)) } label: {
            VStack(alignment: .leading, spacing: 1) {
                LocalImage(path: work.mainImageLocalPath, seed: work.productId)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(alignment: .bottomTrailing) {
                        if work.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.45), in: .capsule)
                                .padding(7)
                        }
                    }
                    .padding(.bottom, 7)
                Text(work.displayTitle).fontWeight(.medium)
                Text(work.castLine ?? " ").foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if hovering && trackCount > 0 {
                Color.clear
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) { playButton.padding(8) }
            }
        }
        .onHover { hovering = $0 }
        .workContextMenu(work, trackCount: trackCount, collectionId: collectionId)
    }

    private var playButton: some View {
        Button { player.playWork(work.productId, database: database) } label: {
            Image(systemName: "play.fill")
                .foregroundStyle(Color.sealInk)
                .frame(width: 32, height: 32)
                .background(.seal, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放")
    }
}

private struct WorkRow: View {
    let work: Work
    let trackCount: Int
    let striped: Bool
    let collectionId: String?

    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.push(.work(work.productId)) } label: {
            HStack(spacing: 12) {
                LocalImage(path: work.mainImageLocalPath, seed: work.productId)
                    .frame(width: 56, height: 42)
                    .clipShape(.rect(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(work.displayTitle).fontWeight(.medium)
                    Text(work.creditLine()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if work.isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.secondary) }
                if let date = work.releaseDate {
                    Text(Formatting.date(date)).foregroundStyle(.secondary).monospacedDigit()
                }
                Text("\(trackCount) 首").foregroundStyle(.secondary).monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(striped ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .workContextMenu(work, trackCount: trackCount, collectionId: collectionId)
    }
}

extension View {
    /// The right-click menu shared by every place a work is listed. In a
    /// group it takes the work out of that group rather than the library.
    func workContextMenu(_ work: Work, trackCount: Int, collectionId: String? = nil) -> some View {
        modifier(WorkContextMenu(work: work, trackCount: trackCount, collectionId: collectionId))
    }
}

private struct WorkContextMenu: ViewModifier {
    let work: Work
    let trackCount: Int
    let collectionId: String?

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database

    func body(content: Content) -> some View {
        content.contextMenu {
            if trackCount > 0 {
                Button("播放", systemImage: "play") { player.playWork(work.productId, database: database) }
            }
            Button(work.isFavorite ? "取消收藏" : "添加收藏", systemImage: work.isFavorite ? "heart.slash" : "heart") {
                try! database.setFavorite(work.productId, !work.isFavorite)
            }
            Button("加入分组…", systemImage: "folder.badge.plus") { model.collectionPicker = .work(work) }
            Divider()
            Button("重新扫描", systemImage: "arrow.clockwise") { model.rescanWork(work, database: database) }
                .disabled(model.tasks.isBusy)
            RevealWorkButton(work: work)
            Divider()
            if let collectionId {
                Button("移出分组", systemImage: "folder.badge.minus") {
                    try! database.setMembership(work: work.productId, collection: collectionId, member: false)
                }
            } else {
                Button("移除作品…", systemImage: "trash", role: .destructive) { model.removingWork = work }
            }
        }
    }
}

/// Shows a work's folder in Finder; one on a cloud source has none.
struct RevealWorkButton: View {
    let work: Work

    @Environment(\.appDatabase) private var database

    var body: some View {
        let source = try! database.reader.read { db in
            try work.importedFolderId.flatMap { try ImportedFolder.fetchOne(db, key: $0) }
        }
        if source?.isRemote != true {
            Button("在访达中显示", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: work.localFolderPath)])
            }
        }
    }
}
