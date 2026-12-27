import AppKit
import SwiftUI
import TonariCore

/// One folder of a work's files; folders open as pages of their own, so back
/// steps up a level. `highlight` is a track to select on arriving.
struct WorkFilesView: View {
    let productId: String
    let path: [String]
    let highlight: String?

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @State private var tree: [WorkTreeNode] = []
    @State private var source: ImportedFolder?
    @State private var matched: [String: MatchedSubtitle] = [:]
    @State private var loaded = false
    @State private var selection: String?
    @State private var subtitlePreview: SubtitlePreviewSource?
    @State private var textPreview: PreviewFile?
    @State private var documentPreview: PreviewFile?

    var body: some View {
        let subtitled = Set(matched.values.map(\.trackId))
        ScrollViewReader { proxy in
            List(level, selection: $selection) { node in
                row(node, subtitled: subtitled)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let node = node(ids) { menu(node, subtitled: subtitled) }
            } primaryAction: { ids in
                if let node = node(ids) { open(node) }
            }
            .task(id: loaded) {
                guard loaded, let highlight else { return }
                selection = "track:\(highlight)"
                proxy.scrollTo("track:\(highlight)", anchor: .center)
            }
        }
        .navigationTitle(path.last ?? "全部文件")
        .navigationSubtitle(productId)
        .toolbar {
            if let first = tracks.first {
                Button("播放本文件夹", systemImage: "play.fill") { play(first) }
            }
        }
        .sheet(item: $subtitlePreview) { SubtitlePreviewSheet(source: $0) }
        .sheet(item: $textPreview) { TextPreviewSheet(file: $0) }
        .documentPreview($documentPreview)
        .task {
            await database.observe({ [productId] db in
                let work = try WorkQueries.work(productId).fetchOne(db)
                return (
                    WorkTree.build(tracks: try WorkQueries.tracks(of: productId).fetchAll(db), files: try WorkQueries.files(of: productId).fetchAll(db)),
                    try work?.importedFolderId.flatMap { try ImportedFolder.fetchOne(db, key: $0) },
                    try WorkQueries.matchedSubtitles(of: productId, db)
                )
            }) {
                tree = $0.0
                source = $0.1
                matched = $0.2
                loaded = true
            }
        }
    }

    private var level: [WorkTreeNode] { loaded ? WorkTree.level(tree, at: path) : [] }

    private var tracks: [Track] {
        level.compactMap { if case .track(let track) = $0 { track } else { nil } }
    }

    private func node(_ ids: Set<String>) -> WorkTreeNode? {
        level.first { ids.contains($0.id) }
    }

    @ViewBuilder private func row(_ node: WorkTreeNode, subtitled: Set<String>) -> some View {
        switch node {
        case .folder(let name, _):
            FileRow(symbol: fileIcon("folder").0, title: name, detail: fileSummary(node.kindCounts))
        case .track(let track):
            let playing = player.currentTrack?.id == track.id
            FileRow(
                symbol: playing ? "waveform" : fileIcon("audio").0, title: track.titleZh ?? track.title,
                detail: [
                    subtitled.contains(track.id) ? "有字幕" : nil,
                    track.durationMs > 0 ? Formatting.trackTime(ms: track.durationMs) : nil,
                    Formatting.bytes(track.fileSizeBytes),
                ].compactMap(\.self).joined(separator: " · "),
                highlighted: playing
            )
        case .file(let file):
            let playing = video.video.map { $0.id == PlayableVideo(file: file, source: source)?.id } ?? false
            FileRow(
                symbol: playing ? "play.rectangle.fill" : fileIcon(file.fileKind).0, title: file.fileName,
                detail: matched[file.filePath].map { "\($0.lineCount) 句" } ?? Formatting.bytes(file.fileSizeBytes),
                highlighted: playing
            )
        }
    }

    @ViewBuilder private func menu(_ node: WorkTreeNode, subtitled: Set<String>) -> some View {
        switch node {
        case .folder:
            Button("打开", systemImage: "folder") { open(node) }
        case .track(let track):
            Button("播放", systemImage: "play") { play(track) }
            if subtitled.contains(track.id) {
                Button("预览字幕", systemImage: "quote.bubble") { subtitlePreview = .track(track) }
            }
            reveal(track.filePath)
        case .file(let file):
            if file.fileKind == "video" {
                Button("播放", systemImage: "play") { open(node) }
            }
            if ["subtitle", "image", "text", "document"].contains(file.fileKind) {
                Button("打开", systemImage: "eye") { open(node) }
            }
            reveal(file.filePath)
        }
    }

    @ViewBuilder private func reveal(_ path: String) -> some View {
        if source?.isRemote != true {
            Button("在访达中显示", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
            }
        }
    }

    private func open(_ node: WorkTreeNode) {
        switch node {
        case .folder(let name, _): model.push(.files(productId, folder: path + [name]))
        case .track(let track): play(track)
        case .file(let file): open(file)
        }
    }

    private func open(_ file: WorkFile) {
        switch file.fileKind {
        case "subtitle":
            // A matched subtitle belongs to a track, wherever it sits in the work.
            subtitlePreview = matched[file.filePath].map { match in
                .track(WorkTree.playbackOrder(tree).first { $0.id == match.trackId }!)
            } ?? .file(.work(file, source: source))
        case "image":
            let images = level.compactMap { node -> WorkFile? in
                if case .file(let file) = node, file.fileKind == "image" { file } else { nil }
            }
            window.gallery = GallerySelection(
                images: images.map { .file(.work($0, source: source)) }, index: images.firstIndex(of: file)!
            )
        case "text": textPreview = .work(file, source: source)
        case "document": documentPreview = .work(file, source: source)
        case "video": model.playVideo(PlayableVideo(file: file, source: source)!, with: video)
        default: break
        }
    }

    /// Plays this folder from `track` and makes it the detail page's folder.
    private func play(_ track: Track) {
        let queue = try! PlaybackStore(database: database).queue(for: productId, folder: path)
        player.play(queue, at: queue.tracks.firstIndex { $0.id == track.id }!)
        TrackFolderMemory.remember(path, for: productId)
    }
}

private struct FileRow: View {
    let symbol: String
    let title: String
    let detail: String
    var highlighted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(highlighted ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
                .frame(width: 20)
            Text(title).lineLimit(1)
            Spacer(minLength: 12)
            Text(detail).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
        .frame(height: 28)
    }
}
