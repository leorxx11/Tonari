import SwiftUI
import TonariCore

/// The videos the user kept, straight from the cloud or copied in.
struct VideoLibraryView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var items: [VideoItem] = []
    @State private var loaded = false

    var body: some View {
        VideoWall(items: items)
            .overlay {
                if loaded && items.isEmpty {
                    ContentUnavailableView {
                        Label("还没有视频", systemImage: "film")
                    } description: {
                        Text("把视频文件拖进来，或在网盘里右键视频加入")
                    } actions: {
                        Button("选择视频…") { window.pickFiles(for: .videos) }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .controlSize(.large)
                            .disabled(model.tasks.isBusy)
                    }
                }
            }
            .navigationTitle("视频")
            .navigationSubtitle(items.isEmpty ? "" : "\(items.count) 个视频")
            .toolbar {
                ToolbarItem { VideoViewModePicker() }
                ToolbarSpacer(.fixed)
                ToolbarItem { sortMenu }
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button("导入视频", systemImage: "plus") { window.pickFiles(for: .videos) }.disabled(model.tasks.isBusy)
                }
            }
            .task(id: model.videoSort) {
                let request = VideoQueries.library(sort: model.videoSort, source: .all)
                await database.observe({ try request.fetchAll($0) }) {
                    items = $0
                    loaded = true
                }
            }
    }

    private var sortMenu: some View {
        Menu("排序", systemImage: "arrow.up.arrow.down") {
            ForEach(VideoSortField.allCases, id: \.self) { field in
                Button {
                    model.videoSort = model.videoSort.selecting(field)
                } label: {
                    if model.videoSort.field == field {
                        Label(field.label, systemImage: model.videoSort.descending ? "arrow.down" : "arrow.up")
                    } else {
                        Text(field.label)
                    }
                }
            }
        }
        .menuIndicator(.hidden)
    }
}

struct VideoViewModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("视图", selection: Binding(get: { model.videoViewMode == .list ? .list : .grid }, set: { model.videoViewMode = $0 })) {
            ForEach([AppModel.ViewMode.grid, .list], id: \.self) { Label($0.label, systemImage: $0.systemImage) }
        }
        .pickerStyle(.segmented)
    }
}

/// Videos in the chosen layout; clicking plays. In a group the menu takes a
/// video out of that group rather than the library.
struct VideoWall: View {
    let items: [VideoItem]
    var collectionId: String?

    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @State private var renaming: VideoItem?
    @State private var newTitle = ""
    @State private var removing: VideoItem?

    var body: some View {
        ScrollView {
            if model.videoViewMode == .list {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        cell(item) { row(item, striped: index.isMultiple(of: 2)) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 18, alignment: .top)], spacing: 22) {
                    ForEach(items) { item in
                        cell(item) {
                            VideoTile(cover: item.coverPath, seed: item.id, title: item.displayTitle, detail: item.sourceName, isFavorite: item.isFavorite)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField("标题", text: $newTitle)
            Button("确定") { try! database.renameVideo(item.id, to: newTitle) }
            Button("恢复文件名") { try! database.renameVideo(item.id, to: nil) }
            Button("取消", role: .cancel) {}
        }
        .alert(
            "移出视频库？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { item in
            Button("移出", role: .destructive) { remove(item) }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text(item.sourceKind == "local" ? "会删除 App 内的这份视频副本，播放记录保留。" : "只移出视频库，网盘上的文件不受影响。")
        }
    }

    private func cell(_ item: VideoItem, @ViewBuilder label: () -> some View) -> some View {
        Button { model.playVideo(PlayableVideo(item), with: video) } label: { label().contentShape(.rect) }
            .buttonStyle(.plain)
            .contextMenu { menu(item) }
    }

    private func row(_ item: VideoItem, striped: Bool) -> some View {
        HStack(spacing: 12) {
            VideoThumbnail(coverPath: item.coverPath, seed: item.id, cornerRadius: 5).frame(width: 75, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle).fontWeight(.medium)
                Text(item.sourceName).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if item.isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.secondary) }
            Group {
                Text(item.size.map(Formatting.bytes) ?? "").frame(width: 80, alignment: .trailing)
                Text(Formatting.date(item.addedAt)).frame(width: 92, alignment: .trailing)
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(striped ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
    }

    @ViewBuilder private func menu(_ item: VideoItem) -> some View {
        Button("播放", systemImage: "play") { model.playVideo(PlayableVideo(item), with: video) }
        Button(item.isFavorite ? "取消收藏" : "添加收藏", systemImage: item.isFavorite ? "heart.slash" : "heart") {
            try! database.setVideoFavorite(item.id, !item.isFavorite)
        }
        Button("加入分组…", systemImage: "folder.badge.plus") { model.collectionPicker = .video(item) }
        Button("重命名…", systemImage: "pencil") {
            newTitle = item.displayTitle
            renaming = item
        }
        Divider()
        if let collectionId {
            Button("移出分组", systemImage: "folder.badge.minus") {
                try! database.setMembership(video: item.id, collection: collectionId, member: false)
            }
        } else {
            Button("移出视频库…", systemImage: "trash", role: .destructive) { removing = item }
        }
    }

    private func remove(_ item: VideoItem) {
        let isCopy = item.sourceKind == "local"
        if isCopy, video.video?.id == item.id { video.close() }
        try! database.removeVideo(item.id)
        if isCopy { LocalVideoImport.discard(item.path) }
    }
}

/// A 16:9 frame over the title, with how far it was watched if given.
struct VideoTile: View {
    let cover: String?
    let seed: String
    let title: String
    let detail: String
    var isFavorite = false
    var progress: Double?

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            VideoThumbnail(coverPath: cover, seed: seed)
                .overlay(alignment: .bottom) {
                    if let progress { ProgressLine(fraction: progress).frame(height: 4).padding(8) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.45), in: .capsule)
                            .padding(7)
                    }
                }
                .overlay {
                    if hovering {
                        Image(systemName: "play.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.sealInk)
                            .frame(width: 42, height: 42)
                            .background(.seal, in: .circle)
                    }
                }
                .padding(.bottom, 7)
            Text(title).fontWeight(.medium)
            Text(detail).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

private struct ProgressLine: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35))
                Capsule().fill(.white).frame(width: proxy.size.width * fraction)
            }
        }
    }
}

/// Videos half watched, for the home page.
struct ContinueWatchingRow: View {
    let watching: ContinueWatching

    @Environment(AppModel.self) private var model
    @Environment(VideoController.self) private var video

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("继续观看").font(.title3.bold()).padding(.horizontal, 24)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(watching.progress) { item in
                        let label = watching.labels[item.id]!
                        Button { model.playVideo(item.video, with: video) } label: {
                            VideoTile(
                                cover: label.cover, seed: item.id, title: label.title, detail: "剩 \(item.remainingText) · \(label.detail)",
                                progress: Double(item.positionMs) / Double(item.durationMs)
                            )
                        }
                        .buttonStyle(.plain)
                        .frame(width: 240)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 24, for: .scrollContent)
        }
    }
}
