import SwiftUI
import TonariCore

/// A FANZA work after FANZA's phone page (docs/design/fanza-detail.html):
/// the jacket and sample images paged like a DLsite work's cover, badges
/// and title, rating, favorites and rank, then the local videos and the
/// preview where FANZA sells the work, the cast, its info table, the
/// description and online reviews.
struct FanzaWorkDetailView: View {
    let productId: String

    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(VideoController.self) private var video
    @Environment(NowPlaying.self) private var nowPlaying
    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var work: Work?
    @State private var videos: [WorkFile] = []
    @State private var source: ImportedFolder?
    /// Play history of the work's videos by their playable id.
    @State private var history: [String: PlayHistoryEntry] = [:]
    @State private var fileCount = 0
    @State private var loaded = false
    @State private var fetching = false
    @State private var fetchError: String?
    @State private var showsOriginal = false
    @State private var titleExpanded = false
    @State private var loadingSample = false
    @State private var rematching = false
    @State private var gallery: GallerySelection?
    @State private var coverIndex = 0
    @Namespace private var galleryZoom

    var body: some View {
        ScrollView {
            if let work {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        cover(work)
                        titleBlock(work)
                        metaRow(work)
                    }
                    .padding(.horizontal, 16)
                    if loaded {
                        playArea(work).padding(.horizontal, 16)
                    }
                    Group {
                        FanzaCastSection(work: work)
                        FanzaInfoTable(work: work)
                        WorkDescriptionSection(work: work, showsOriginal: showsOriginal, galleryZoom: galleryZoom) { gallery = $0 }
                        if let cid = work.fanzaContentId {
                            FanzaReviewSummary(work: work, cid: cid)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            if work == nil { work = try! database.reader.read { try WorkQueries.work(productId).fetchOne($0) } }
        }
        .navigationTitle(productId)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .fullScreenCover(item: $gallery) { GalleryView(selection: $0, namespace: galleryZoom) }
        .sheet(isPresented: $rematching) { FanzaRematchSheet(productId: productId, current: work?.fanzaContentId) }
        .safeAreaInset(edge: .bottom) { TaskBanner() }
        .onChange(of: work?.isRemoved) { _, removed in
            if removed == true { dismiss() }
        }
        .task(id: work?.productId) {
            // A work never filled in is fetched right away instead of
            // waiting for the background queue.
            guard let work, MetadataEnrichment.needsEnrichment(work, documents: .documentsDirectory) else { return }
            fetching = true
            do {
                try await enrichment.service.enrich(productId)
                fetchError = nil
            } catch {
                fetchError = error.localizedDescription
                DiagnosticLog.shared.write("metadata", "detail_enrich_failed", ["productId": productId, "error": "\(error)"])
            }
            fetching = false
        }
        .task {
            await database.observe(fetch, update: apply)
        }
    }

    private struct Snapshot: Sendable {
        let work: Work?
        let videos: [WorkFile]
        let source: ImportedFolder?
        let history: [String: PlayHistoryEntry]
        let fileCount: Int
    }

    private var fetch: @Sendable (Database) throws -> Snapshot {
        { [productId] db in
            let work = try WorkQueries.work(productId).fetchOne(db)
            let source = try work?.importedFolderId.flatMap { try ImportedFolder.fetchOne(db, key: $0) }
            let videos = try WorkQueries.files(of: productId).filter(Column("file_kind") == FileKind.video.rawValue).fetchAll(db)
                .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            let ids = videos.compactMap { PlayableVideo(file: $0, source: source)?.id }
            return Snapshot(
                work: work, videos: videos, source: source,
                history: Dictionary(uniqueKeysWithValues: try PlayHistoryEntry.filter(keys: ids).fetchAll(db).map { ($0.id, $0) }),
                fileCount: try WorkQueries.tracks(of: productId).fetchCount(db) + WorkQueries.files(of: productId).fetchCount(db)
            )
        }
    }

    private func apply(_ snapshot: Snapshot) {
        work = snapshot.work
        videos = snapshot.videos
        source = snapshot.source
        history = snapshot.history
        fileCount = snapshot.fileCount
        loaded = true
    }

    // MARK: - Jacket, title, rating

    /// The whole jacket, then the sample images, all at FANZA's 3:2.
    private func cover(_ work: Work) -> some View {
        let images = work.sampleImageLocalPaths
        return TabView(selection: $coverIndex) {
            ForEach(Array(images.enumerated()), id: \.offset) { index, path in
                LocalImage(path: path, contentMode: .fit)
                    .matchedTransitionSource(id: path, in: galleryZoom)
                    .onTapGesture {
                        gallery = GallerySelection(images: images.map(GalleryImage.local), index: index) { coverIndex = $0 }
                    }
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .always : .never))
        .aspectRatio(3 / 2, contentMode: .fit)
        .background {
            if images.isEmpty { CoverPlaceholder(seed: work.productId) } else { Color(.secondarySystemBackground) }
        }
        .clipShape(.rect(cornerRadius: 10))
    }

    private func titleBlock(_ work: Work) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if fetching {
                Label("正在获取 FANZA 资料…", systemImage: "arrow.down.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let fetchError {
                Label(fetchError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            let badges = badges(work)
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
            Text(showsOriginal ? work.title : work.displayTitle)
                .font(.title3.bold())
                .lineLimit(titleExpanded ? nil : 2)
                .onTapGesture { withAnimation { titleExpanded.toggle() } }
                .contextMenu {
                    Button("拷贝标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = work.title }
                }
        }
    }

    private func badges(_ work: Work) -> [String] {
        guard let detail = work.fanzaDetail else { return [] }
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

    /// Rating, the first actress and a jump to the whole cast; favorites and
    /// the best rank within the top 100.
    /// Rating, favorites and the best rank on one line.
    private func metaRow(_ work: Work) -> some View {
        HStack(spacing: 6) {
            if let rating = work.rating {
                RatingStars(rating: rating, size: 12)
                Text(rating.formatted(.number.precision(.fractionLength(2))) + "（\(Formatting.count(work.ratingCount!))）")
            } else if work.scrapedAt != nil {
                Text("暂无评分").foregroundStyle(.secondary)
            }
            if let wishlist = work.wishlistCount {
                Text("·").foregroundStyle(.secondary)
                Label(Formatting.count(wishlist), systemImage: "heart")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.secondary)
            }
            if let rank = bestRank(work) {
                Text("·").foregroundStyle(.secondary)
                Label(rank, systemImage: "crown").foregroundStyle(Color.seal)
            }
        }
        .font(.subheadline)
        .lineLimit(1)
    }

    private func bestRank(_ work: Work) -> String? {
        [("周榜", work.rankWeek), ("月榜", work.rankMonth)]
            .compactMap { label, rank in rank.flatMap { $0 <= 100 ? (label, $0) : nil } }
            .min { $0.1 < $1.1 }
            .map { "\($0.0) \($0.1) 位" }
    }

    // MARK: - Local videos

    private struct LocalVideo: Identifiable {
        let file: WorkFile
        let playable: PlayableVideo
        let entry: PlayHistoryEntry?

        var id: String { playable.id }

        /// Where playback picks up, nil from the start.
        var resumeMs: Int? {
            guard let entry, entry.positionMs > 0 else { return nil }
            if let duration = entry.durationMs, duration > 0, entry.positionMs >= duration - PlaybackStore.videoEndSlackMs { return nil }
            return entry.positionMs
        }
    }

    private var localVideos: [LocalVideo] {
        videos.compactMap { file in
            PlayableVideo(file: file, source: source).map { LocalVideo(file: file, playable: $0, entry: history[$0.id]) }
        }
    }

    /// In place of FANZA's purchase area: resume the video last watched or
    /// play the first, the preview beside it, then which file that is and
    /// the way to every file.
    private func playArea(_ work: Work) -> some View {
        let videos = localVideos
        let last = videos.filter { $0.entry != nil }.max { $0.entry!.playedAt < $1.entry!.playedAt }
        let resume = last.flatMap { $0.resumeMs == nil ? nil : $0 }
        let target = resume ?? videos.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    play(target!)
                } label: {
                    Label(resume.map { "继续播放 · \(Formatting.trackTime(ms: $0.resumeMs!))" } ?? "播放", systemImage: "play.fill")
                        .font(.headline)
                        .lineLimit(1)
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.primary.opacity(target == nil ? 0.3 : 1), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(target == nil)
                if work.fanzaDetail?.hasSampleMovie == true {
                    Button(action: playSample) {
                        // The label keeps its width while the spinner stands
                        // in, so the play button beside it doesn't jump.
                        Label("预览", systemImage: "film")
                            .opacity(loadingSample ? 0 : 1)
                            .overlay { if loadingSample { ProgressView() } }
                            .font(.headline)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 50)
                            .background(Color(.secondarySystemFill), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .disabled(loadingSample)
                }
            }
            if target != nil || fileCount > 0 {
                HStack(spacing: 12) {
                    if let target { fileLine(target) }
                    Spacer(minLength: 0)
                    if fileCount > 0 {
                        Button { model.push(.files(productId)) } label: {
                            HStack(spacing: 2) {
                                Text("\(fileCount) 个文件")
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            }
                            .font(.subheadline)
                            .foregroundStyle(.tint)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// The file the play button plays: its name, length, size and how far
    /// it got, with a thin bar once started.
    private func fileLine(_ item: LocalVideo) -> some View {
        let duration = item.entry?.durationMs.flatMap { $0 > 0 ? $0 : nil }
        let detail = [
            duration.map { Formatting.trackTime(ms: $0) },
            Formatting.bytes(item.file.fileSizeBytes),
            item.resumeMs.map { "看到 \(Formatting.trackTime(ms: $0))" },
        ].compactMap(\.self).joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            Text(item.file.fileName).font(.subheadline).lineLimit(1)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let duration, let position = item.resumeMs {
                ProgressView(value: Double(position), total: Double(duration))
                    .tint(Color.seal)
                    .padding(.top, 4)
            }
        }
    }

    private func play(_ item: LocalVideo) {
        model.playVideo(item.playable, with: video)
    }

    /// Fetches a fresh signed link each time; the CDN serves only Japanese
    /// IPs, which is checked before the player opens.
    private func playSample() {
        let cid = work!.fanzaContentId!
        loadingSample = true
        Task {
            do {
                let url = try await TonariServer.configured().sampleURL(cid)
                try await Fanza.checkSample(url)
                SamplePlayer.present(url, yielding: nowPlaying)
            } catch {
                model.notices.show(error.localizedDescription, .failure)
            }
            loadingSample = false
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let work {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(work.isFavorite ? "取消收藏" : "添加收藏", systemImage: work.isFavorite ? "heart.fill" : "heart") {
                    try! database.setFavorite(productId, !work.isFavorite)
                }
                .tint(work.isFavorite ? .pink : .primary)
                Menu("更多", systemImage: "ellipsis") {
                    Button("加入分组…", systemImage: "folder.badge.plus") { model.collectionPicker = .work(work) }
                    Button("重新匹配…", systemImage: "arrow.triangle.swap") { rematching = true }
                        .disabled(model.tasks.isBusy)
                    if let cid = work.fanzaContentId {
                        Link(destination: Fanza.workURL(cid)) {
                            Label("在 FANZA 中打开", systemImage: "safari")
                        }
                    }
                    Section("FANZA") {
                        Button("刷新元数据", systemImage: "arrow.triangle.2.circlepath") {
                            runRefresh("刷新元数据", done: "元数据已刷新") { try await $0.refreshMetadata(productId, onImage: $1) }
                        }
                        Button("只刷新图片", systemImage: "photo.on.rectangle") {
                            runRefresh("刷新图片", done: "图片已刷新") { try await $0.refreshImages(productId, onImage: $1) }
                        }
                        Button("更新统计数据", systemImage: "chart.bar") {
                            runRefresh("更新统计数据", done: "统计数据已更新") { service, _ in try await service.refreshStats(productId) }
                        }
                    }
                    .disabled(model.tasks.isBusy)
                    Section {
                        Button(isTranslated(work) ? "重新翻译" : "翻译为中文", systemImage: "character.bubble") {
                            translate(force: isTranslated(work))
                        }
                        .disabled(model.tasks.isBusy)
                        Button(showsOriginal ? "显示译文" : "显示原文", systemImage: "character.book.closed") {
                            showsOriginal.toggle()
                        }
                        Button("重新扫描此作品", systemImage: "arrow.clockwise") {
                            Task {
                                await model.tasks.run("重新扫描作品", detail: work.productId) {
                                    _ = try await model.reimport(work, database: database)
                                    return "作品已重新扫描"
                                }
                            }
                        }
                        .disabled(model.tasks.isBusy)
                        Button("从媒体库移除", systemImage: "trash", role: .destructive) { model.removingWork = work }
                    }
                }
            }
        }
    }

    private func isTranslated(_ work: Work) -> Bool {
        work.titleZh?.isEmpty == false && (work.descriptionHtml?.isEmpty != false || work.descriptionHtmlZh?.isEmpty == false)
    }

    /// Fills in what is missing, or with `force` redoes it all, then shows
    /// the translation.
    private func translate(force: Bool) {
        let tasks = model.tasks
        let translation = WorkTranslation(database: database)
        Task {
            await tasks.run("翻译", detail: productId) {
                try await translation.translate(productId, force: force) { stage in
                    let text = switch stage {
                    case .title: "翻译标题"
                    case .description(let done, let total): "翻译简介 \(done)/\(total) 段"
                    case .trackNames(let done, let total): "翻译曲目名 \(done)/\(total)"
                    }
                    Task { @MainActor in tasks.report(text) }
                }
                showsOriginal = false
                return "翻译完成"
            }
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
                ThumbnailCache.shared.evict(prefix: "images/\(productId)/")
                return done
            }
        }
    }
}
