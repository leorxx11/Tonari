import SwiftUI
import TonariCore

/// A work's page: cover, title and numbers side by side, tags on a line of
/// their own, then its tracks, description and credits at full width.
struct WorkDetailView: View {
    let productId: String

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: Snapshot?
    @State private var chosenFolder: [String]?
    @State private var coverIndex: Int? = 0
    @State private var isWide = true
    @State private var titleHidden = false
    @State private var showsOriginal = false
    @State private var subtitlePreview: SubtitlePreviewSource?

    private struct Snapshot: Sendable {
        let work: Work
        let tracks: [Track]
        let fileCount: Int
        let subtitled: Set<String>
    }

    var body: some View {
        ScrollView {
            if let snapshot {
                let work = snapshot.work
                VStack(alignment: .leading, spacing: 0) {
                    header(work)
                    if !isWide { FactLine(facts: WorkFact.dlsite(work)) }
                    WorkTags(work: work)
                    trackSection(snapshot).padding(.top, 20)
                    WorkDescriptionSection(work: work, showsOriginal: showsOriginal)
                    WorkCredits(work: work)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 720 } action: { isWide = $0 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { titleHidden = $1 }
        .navigationTitle(titleHidden ? snapshot?.work.displayTitle ?? productId : productId)
        .toolbar { toolbar }
        .sheet(item: $subtitlePreview) { SubtitlePreviewSheet(source: $0) }
        .onChange(of: snapshot?.work.isRemoved) { _, removed in
            if removed == true { dismiss() }
        }
        .task(id: snapshot?.work.productId) {
            // Opening a work that was never enriched fetches it right away
            // instead of waiting for the background queue.
            guard let work = snapshot?.work, TonariServer.isConfigured,
                  MetadataEnrichment.needsEnrichment(work, documents: .appData) else { return }
            do {
                try await enrichment.service.enrich(productId)
            } catch {
                DiagnosticLog.shared.write("metadata", "detail_enrich_failed", ["productId": productId, "error": "\(error)"])
            }
        }
        .task {
            await database.observe({ [productId] db in
                try WorkQueries.work(productId).fetchOne(db).map { work in
                    let tracks = try WorkQueries.tracks(of: productId).fetchAll(db)
                    return Snapshot(
                        work: work, tracks: tracks,
                        fileCount: tracks.count + (try WorkQueries.files(of: productId).fetchCount(db)),
                        subtitled: try WorkQueries.subtitledTrackIds(of: productId, db)
                    )
                }
            }) { snapshot = $0 }
        }
    }

    // MARK: - Header

    private func header(_ work: Work) -> some View {
        let images = [work.mainImageLocalPath].compactMap(\.self) + work.sampleImageLocalPaths
        return WorkHeader(facts: WorkFact.dlsite(work), isWide: isWide, minHeight: isWide ? 177 : 142) {
            CoverPager(images: images.map(GalleryImage.local), seed: work.productId, index: $coverIndex) {
                LocalImage(path: images[$0], contentMode: .fit)
            }
            .frame(width: isWide ? 236 : 190)
        } info: {
            WorkTitle(work: work, isWide: isWide, showsOriginal: showsOriginal)
            Spacer(minLength: 12)
            playButtons(work)
        }
    }

    private func playButtons(_ work: Work) -> some View {
        let folder = folder
        let resumes = snapshot!.tracks.contains { $0.id == work.lastPlayedTrackId }
        return HStack(spacing: 10) {
            Button(resumes ? "继续播放" : "播放", systemImage: "play.fill") { player.playWork(productId, database: database) }
                .buttonStyle(PillButtonStyle(kind: .solid))
                .disabled(folder == nil)
            Button("随机播放", systemImage: "shuffle") { shuffle(folder!) }
                .labelStyle(.iconOnly)
                .buttonStyle(PillButtonStyle())
                .disabled(folder == nil)
            Button(work.isFavorite ? "取消收藏" : "添加收藏", systemImage: work.isFavorite ? "heart.fill" : "heart") {
                try! database.setFavorite(productId, !work.isFavorite)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle())
            DownloadButton(work: work, folder: folder)
        }
    }

    // MARK: - Tracks

    private var tree: [WorkTreeNode] { WorkTree.build(tracks: snapshot!.tracks, files: []) }

    private var folders: [AudioFolder] { WorkTree.audioFolders(tree) }

    private var folder: AudioFolder? {
        folders.first { $0.path == chosenFolder } ?? TrackFolderMemory.resolve(folders, tree: tree, productId: productId)
    }

    @ViewBuilder private func trackSection(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let folder {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("曲目").font(.title3.bold())
                    Text("\(folder.tracks.count) 首").foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    if folders.count > 1 { folderMenu(folder) }
                }
                .padding(.bottom, 6)
                ForEach(Array(folder.tracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(
                        number: index + 1, track: track, title: showsOriginal ? track.title : track.titleZh ?? track.title,
                        subtitled: snapshot.subtitled.contains(track.id)
                    ) {
                        play(folder, at: index)
                    } previewSubtitle: {
                        subtitlePreview = .track(track)
                    } reveal: {
                        openFiles(at: track.folderPath, highlight: track.id)
                    }
                }
            }
            if snapshot.fileCount > 0 {
                Button { openFiles(at: folder?.path ?? [], highlight: nil) } label: {
                    HStack(spacing: 4) {
                        Text("全部文件")
                        Spacer()
                        Text("\(snapshot.fileCount) 项").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func folderName(_ folder: AudioFolder) -> String {
        folder.path.isEmpty ? "根目录" : folder.path.joined(separator: " · ")
    }

    private func folderMenu(_ folder: AudioFolder) -> some View {
        Menu(folderName(folder)) {
            Picker("文件夹", selection: Binding(get: { folder.path }, set: { path in
                chosenFolder = path
                TrackFolderMemory.remember(path, for: productId)
            })) {
                ForEach(folders, id: \.path) { Text("\(folderName($0))（\($0.tracks.count) 首）").tag($0.path) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
    }

    private func play(_ folder: AudioFolder, at index: Int) {
        player.play(try! PlaybackStore(database: database).queue(for: productId, folder: folder.path), at: index)
    }

    /// Turns shuffle on and starts the folder at a random track.
    private func shuffle(_ folder: AudioFolder) {
        player.prefs.mode = .shuffle
        play(folder, at: folder.tracks.indices.randomElement()!)
    }

    /// Opens the files page one folder at a time down to `path`, so back
    /// steps up through each level.
    private func openFiles(at path: [String], highlight: String?) {
        for depth in 0...path.count {
            model.push(.files(productId, folder: Array(path.prefix(depth)), highlight: depth == path.count ? highlight : nil))
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Menu("更多", systemImage: "ellipsis") {
                if let work = snapshot?.work {
                    Button("加入分组…", systemImage: "folder.badge.plus") { model.collectionPicker = .work(work) }
                    DownloadMenuItems(work: work, hasTracks: !snapshot!.tracks.isEmpty)
                    RevealWorkButton(work: work)
                    Link(destination: DLsite.workURL(productId)) { Label("在 DLsite 中打开", systemImage: "safari") }
                    Divider()
                    TranslationMenuItems(work: work, tracks: snapshot!.tracks, showsOriginal: $showsOriginal)
                    Divider()
                    Group {
                        Button("刷新资料", systemImage: "arrow.triangle.2.circlepath") {
                            model.refresh(productId, "刷新资料", done: "资料已刷新", with: enrichment) { [productId] in try await $0.refreshMetadata(productId, fresh: true, onImage: $1) }
                        }
                        Button("重新下载图片", systemImage: "photo.on.rectangle") {
                            model.refresh(productId, "重新下载图片", done: "图片已重新下载", with: enrichment) { [productId] in try await $0.refreshImages(productId, onImage: $1) }
                        }
                        Button("重新扫描", systemImage: "arrow.clockwise") { model.rescanWork(work, database: database) }
                    }
                    .disabled(model.tasks.isBusy)
                    Divider()
                    Button("移除作品…", systemImage: "trash", role: .destructive) { model.removingWork = work }
                }
            }
            .menuIndicator(.hidden)
        }
    }
}

/// Double-clicking plays from here, and so does the button the number turns
/// into under the pointer.
private struct TrackRow: View {
    let number: Int
    let track: Track
    let title: String
    let subtitled: Bool
    let play: () -> Void
    let previewSubtitle: () -> Void
    let reveal: () -> Void

    @Environment(PlaybackController.self) private var player
    @State private var hovering = false

    var body: some View {
        let isCurrent = player.currentTrack?.id == track.id
        HStack(spacing: 12) {
            Group {
                if hovering {
                    Button(action: isCurrent ? player.togglePlay : play) {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 24, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                } else if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color.seal)
                        .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                } else {
                    Text("\(number)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 24)
            Text(title)
                .fontWeight(isCurrent ? .semibold : .regular)
                .lineLimit(1)
            Spacer(minLength: 0)
            TrackDownloadMark(track: track)
            if subtitled {
                Image(systemName: "quote.bubble").foregroundStyle(.secondary).help("有字幕")
            }
            if track.durationMs > 0 {
                Text(Formatting.trackTime(ms: track.durationMs))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .listRow()
        .contentShape(.rect)
        .onTapGesture(count: 2, perform: play)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("从这首播放", systemImage: "play", action: play)
            if subtitled { Button("预览字幕", systemImage: "quote.bubble", action: previewSubtitle) }
            Button("在全部文件中显示", systemImage: "folder", action: reveal)
        }
    }
}
