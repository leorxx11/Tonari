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
                    if !isWide { factLine(work) }
                    WorkTags(work: work)
                    trackSection(snapshot).padding(.top, 20)
                    WorkDescriptionSection(work: work)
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
        HStack(alignment: .top, spacing: isWide ? 22 : 18) {
            CoverPager(work: work, index: $coverIndex)
                .frame(width: isWide ? 236 : 190)
            VStack(alignment: .leading, spacing: 0) {
                Text(work.displayTitle)
                    .font(.system(size: isWide ? 18 : 16, weight: .bold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .help(work.title)
                if !work.voiceActors.isEmpty {
                    FlowLayout(spacing: 0, lineSpacing: 2) {
                        ForEach(Array(work.voiceActors.enumerated()), id: \.offset) { index, name in
                            Button((index > 0 ? "、" : "") + name) { model.push(.chip(WorkChip(.voiceActor, name))) }
                        }
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color.seal)
                    .padding(.top, 6)
                }
                credits(work).padding(.top, 4)
                Spacer(minLength: 12)
                playButtons(work)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: isWide ? 177 : 142, alignment: .leading)
            if isWide, !facts(work).isEmpty {
                Divider()
                VStack(spacing: 0) {
                    ForEach(facts(work), id: \.label) { fact in
                        HStack {
                            Text(fact.label).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(fact.value).lineLimit(1)
                        }
                        .frame(height: 29.5)
                    }
                }
                .frame(width: 192)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 14)
    }

    private func credits(_ work: Work) -> some View {
        let circle = work.circleName.flatMap { $0.isEmpty ? nil : $0 }
        let rest = [work.releaseDate.map(Formatting.date), work.supportedLanguages.isEmpty ? nil : work.supportedLanguages.joined(separator: "、")]
            .compactMap(\.self).joined(separator: " · ")
        return HStack(spacing: 0) {
            if let circle {
                Button(circle) { model.push(.chip(WorkChip(.circle, circle))) }
                if !rest.isEmpty { Text(" · ") }
            }
            Text(rest)
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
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
        }
    }

    private struct Fact {
        let label: String
        let value: String
    }

    /// Only what DLsite gave us.
    private func facts(_ work: Work) -> [Fact] {
        let ranks = [("24 小时", work.rankDay), ("7 日", work.rankWeek), ("30 日", work.rankMonth)]
        let rating = work.rating.flatMap { rating in
            rating > 0 ? rating.formatted(.number.precision(.fractionLength(2))) + (work.ratingCount.map { " (\(Formatting.count($0)))" } ?? "") : nil
        }
        let file = [work.fileSize, work.fileFormats.isEmpty ? nil : work.fileFormats.joined(separator: "、")]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        let values: [(String, String?)] = [
            ("评分", rating),
            ("销量", work.dlCount.map(Formatting.count)),
            ("排名", ranks.compactMap { label, rank in rank.map { "\(label)第 \($0) 名" } }.first),
            ("价格", (work.currentPrice ?? work.officialPrice).map { "\(Formatting.count($0)) JPY" }),
            ("文件", file),
            ("年龄", work.ageRating),
        ]
        return values.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : Fact(label: label, value: $0) } }
    }

    @ViewBuilder private func factLine(_ work: Work) -> some View {
        let facts = facts(work).prefix(4)
        if !facts.isEmpty {
            FlowLayout(spacing: 16, lineSpacing: 4) {
                ForEach(facts, id: \.label) { fact in
                    HStack(spacing: 4) {
                        Text(fact.label).foregroundStyle(.secondary)
                        Text(fact.value).fontWeight(.medium)
                    }
                }
            }
            .padding(.bottom, 12)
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
                    TrackRow(number: index + 1, track: track, subtitled: snapshot.subtitled.contains(track.id)) {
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
                .overlay(alignment: .top) { Divider() }
                .padding(.top, 6)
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
                    Button("在访达中显示", systemImage: "folder") { work.revealInFinder() }
                    Link(destination: DLsite.workURL(productId)) { Label("在 DLsite 中打开", systemImage: "safari") }
                    Divider()
                    Group {
                        Button("刷新资料", systemImage: "arrow.triangle.2.circlepath") {
                            runRefresh("刷新资料", done: "资料已刷新") { [productId] in try await $0.refreshMetadata(productId, fresh: true, onImage: $1) }
                        }
                        Button("重新下载图片", systemImage: "photo.on.rectangle") {
                            runRefresh("重新下载图片", done: "图片已重新下载") { [productId] in try await $0.refreshImages(productId, onImage: $1) }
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

    private func runRefresh(
        _ title: String, done: String,
        _ operation: @escaping (MetadataEnrichment, @escaping MetadataEnrichment.ImageProgress) async throws -> Void
    ) {
        let tasks = model.tasks
        Task {
            await tasks.run(title, detail: productId) {
                try await operation(enrichment.service) { completed, total, label in
                    Task { @MainActor in tasks.report("\(label)（\(completed)/\(total)）") }
                }
                return done
            }
        }
    }
}

/// The cover and samples in one frame: swipe on a trackpad, or the arrows
/// that show under the pointer. Clicking fills the window with the picture.
private struct CoverPager: View {
    let work: Work
    @Binding var index: Int?

    @Environment(MainWindow.self) private var window
    @State private var hovering = false

    var body: some View {
        let images = [work.mainImageLocalPath].compactMap(\.self) + work.sampleImageLocalPaths
        let current = index ?? 0
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { offset, path in
                    LocalImage(path: path, contentMode: .fit)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .contentShape(.rect)
                        .onTapGesture {
                            window.gallery = GallerySelection(images: images.map(GalleryImage.local), index: offset) { index = $0 }
                        }
                        .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $index)
        .scrollIndicators(.never)
        .aspectRatio(4 / 3, contentMode: .fit)
        .background {
            if images.isEmpty { CoverPlaceholder(seed: work.productId) } else { Color.imageBackground }
        }
        .overlay(alignment: .bottom) {
            if images.count > 1 {
                HStack(spacing: 5) {
                    ForEach(images.indices, id: \.self) { Circle().fill(.white.opacity($0 == current ? 1 : 0.45)).frame(width: 6, height: 6) }
                }
                .shadow(color: .black.opacity(0.4), radius: 2)
                .padding(.bottom, 8)
            }
        }
        .overlay {
            if hovering && images.count > 1 {
                HStack {
                    if current > 0 { arrow("上一张", "chevron.left", to: current - 1) }
                    Spacer()
                    if current < images.count - 1 { arrow("下一张", "chevron.right", to: current + 1) }
                }
                .padding(7)
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .onHover { hovering = $0 }
    }

    private func arrow(_ title: String, _ symbol: String, to target: Int) -> some View {
        Button { withAnimation { index = target } } label: {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(.black.opacity(0.42), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Double-clicking plays from here, and so does the button the number turns
/// into under the pointer.
private struct TrackRow: View {
    let number: Int
    let track: Track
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
            Text(track.titleZh ?? track.title)
                .fontWeight(isCurrent ? .semibold : .regular)
                .lineLimit(1)
            Spacer(minLength: 0)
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
        .background(number.isMultiple(of: 2) ? AnyShapeStyle(.clear) : AnyShapeStyle(.quinary), in: .rect(cornerRadius: 7))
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
