import SwiftUI
import TonariCore

/// A FANZA work, laid out like a DLsite one: the jacket and samples beside
/// title and numbers, then its videos where the tracks would be.
struct FanzaDetailView: View {
    let productId: String

    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(VideoController.self) private var video
    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: Snapshot?
    @State private var fetching = false
    @State private var fetchError: String?
    @State private var coverIndex: Int? = 0
    @State private var isWide = true
    @State private var titleHidden = false
    @State private var rematching = false

    private struct Snapshot: Sendable {
        let work: Work
        let videos: [WorkVideo]
        let playTarget: String?
        let fileCount: Int
    }

    var body: some View {
        ScrollView {
            if let snapshot {
                let work = snapshot.work
                VStack(alignment: .leading, spacing: 0) {
                    header(snapshot)
                    if !isWide { FactLine(facts: WorkFact.fanza(work)) }
                    WorkTags(work: work)
                    videoSection(snapshot).padding(.top, 20)
                    FanzaCastSection(work: work)
                    FanzaInfoTable(work: work)
                    WorkDescriptionSection(work: work)
                    if let cid = work.fanzaContentId {
                        FanzaReviewSummary(work: work, cid: cid).id(cid)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 760 } action: { isWide = $0 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { titleHidden = $1 }
        .navigationTitle(titleHidden ? snapshot?.work.displayTitle ?? productId : productId)
        .toolbar { toolbar }
        .sheet(isPresented: $rematching) { FanzaRematchSheet(productId: productId, current: snapshot?.work.fanzaContentId) }
        .onChange(of: snapshot?.work.isRemoved) { _, removed in
            if removed == true { dismiss() }
        }
        .task(id: snapshot?.work.productId) {
            // A work never filled in is fetched right away instead of
            // waiting for the background queue.
            guard let work = snapshot?.work, MetadataEnrichment.needsEnrichment(work, documents: .appData) else { return }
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
            await database.observe({ [productId] db in
                try WorkQueries.work(productId).fetchOne(db).map { work in
                    Snapshot(
                        work: work, videos: try WorkVideo.fetch(of: work, db),
                        playTarget: try VideoQueries.playTarget(of: productId, db)?.id,
                        fileCount: try WorkQueries.tracks(of: productId).fetchCount(db) + WorkQueries.files(of: productId).fetchCount(db)
                    )
                }
            }) { snapshot = $0 }
        }
    }

    // MARK: - Header

    private func header(_ snapshot: Snapshot) -> some View {
        let work = snapshot.work
        let images = work.sampleImageLocalPaths
        return WorkHeader(facts: WorkFact.fanza(work), isWide: isWide) {
            CoverPager(
                images: images.map(GalleryImage.local), seed: productId,
                ratio: FanzaGallery.frameRatio(images.first.flatMap(ThumbnailCache.shared.pixelSize)), index: $coverIndex
            ) {
                LocalImage(path: images[$0])
            }
            .frame(width: isWide ? 300 : 230)
        } info: {
            status(work)
            FanzaTitle(work: work, isWide: isWide)
            Spacer(minLength: 12)
            playButtons(snapshot)
        }
    }

    @ViewBuilder private func status(_ work: Work) -> some View {
        Group {
            if fetching {
                Label("正在获取 FANZA 资料…", systemImage: "arrow.down.circle")
            } else if let fetchError {
                Label(fetchError, systemImage: "exclamationmark.triangle")
            } else if let number = work.fanzaDetail?.number, !FanzaNumber.isExact(number, of: work.productId) {
                Label("没有品番完全一致的作品，匹配的是 \(number)", systemImage: "info.circle")
            }
        }
        .foregroundStyle(.secondary)
        .padding(.bottom, 7)
    }

    private func playButtons(_ snapshot: Snapshot) -> some View {
        let target = snapshot.videos.first { $0.id == snapshot.playTarget }
        let work = snapshot.work
        return HStack(spacing: 10) {
            Button(target?.resumeMs.map { "继续播放 · \(Formatting.trackTime(ms: $0))" } ?? "播放", systemImage: "play.fill") {
                model.playVideo(target!.playable, with: video)
            }
            .buttonStyle(PillButtonStyle(kind: .solid))
            .disabled(target == nil)
            if let cid = work.fanzaContentId, let detail = work.fanzaDetail {
                FanzaPreviewButton(cid: cid, hasMovie: detail.hasSampleMovie)
            }
            Button(work.isFavorite ? "取消收藏" : "添加收藏", systemImage: work.isFavorite ? "heart.fill" : "heart") {
                try! database.setFavorite(productId, !work.isFavorite)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle())
        }
    }

    // MARK: - Videos

    @ViewBuilder private func videoSection(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !snapshot.videos.isEmpty {
                Text("视频").font(.title3.bold()).padding(.bottom, 6)
                ForEach(Array(snapshot.videos.enumerated()), id: \.element.id) { index, item in
                    WorkVideoRow(item: item, striped: index.isMultiple(of: 2)) { model.playVideo(item.playable, with: video) }
                }
            }
            if snapshot.fileCount > snapshot.videos.count {
                Button { model.push(.files(productId)) } label: {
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

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Menu("更多", systemImage: "ellipsis") {
                if let work = snapshot?.work {
                    Button("加入分组…", systemImage: "folder.badge.plus") { model.collectionPicker = .work(work) }
                    RevealWorkButton(work: work)
                    if let cid = work.fanzaContentId {
                        Link(destination: Fanza.workURL(cid)) { Label("在 FANZA 中打开", systemImage: "safari") }
                    }
                    Divider()
                    Group {
                        Button("重新匹配…", systemImage: "arrow.triangle.swap") { rematching = true }
                        Button("刷新资料", systemImage: "arrow.triangle.2.circlepath") {
                            model.refresh(productId, "刷新资料", done: "资料已刷新", with: enrichment) { [productId] in
                                try await $0.refreshMetadata(productId, fresh: true, onImage: $1)
                            }
                        }
                        Button("重新下载图片", systemImage: "photo.on.rectangle") {
                            model.refresh(productId, "重新下载图片", done: "图片已重新下载", with: enrichment) { [productId] in
                                try await $0.refreshImages(productId, onImage: $1)
                            }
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

/// A video among a work's files, with how far it was watched.
nonisolated struct WorkVideo: Identifiable, Sendable {
    let file: WorkFile
    let playable: PlayableVideo
    let positionMs: Int
    let durationMs: Int?

    var id: String { playable.id }

    /// Where playback picks up, nil from the start.
    var resumeMs: Int? {
        guard positionMs > 0 else { return nil }
        if let durationMs, positionMs >= durationMs - PlaybackStore.videoEndSlackMs { return nil }
        return positionMs
    }

    static func fetch(of work: Work, _ db: Database) throws -> [WorkVideo] {
        let source = try work.importedFolderId.flatMap { try ImportedFolder.fetchOne(db, key: $0) }
        let files = try WorkQueries.files(of: work.productId).filter(Column("file_kind") == FileKind.video.rawValue).fetchAll(db)
            .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        return try files.compactMap { file in
            guard let playable = PlayableVideo(file: file, source: source) else { return nil }
            let entry = try PlayHistoryEntry.fetchOne(db, key: playable.id)
            return WorkVideo(
                file: file, playable: playable, positionMs: entry?.positionMs ?? 0,
                durationMs: entry?.durationMs.flatMap { $0 > 0 ? $0 : nil }
            )
        }
    }
}

private struct WorkVideoRow: View {
    let item: WorkVideo
    let striped: Bool
    let play: () -> Void

    @Environment(VideoController.self) private var video
    @State private var hovering = false

    var body: some View {
        let isCurrent = video.video?.id == item.id
        HStack(spacing: 12) {
            Button(action: play) {
                Image(systemName: hovering ? "play.fill" : isCurrent ? "play.rectangle.fill" : "film")
                    .foregroundStyle(isCurrent ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放")
            Text(item.file.fileName).fontWeight(isCurrent ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let duration = item.durationMs, let position = item.resumeMs {
                ProgressView(value: Double(min(position, duration)), total: Double(duration)).tint(Color.seal).frame(width: 90)
            }
            Group {
                Text(item.durationMs.map { Formatting.trackTime(ms: $0) } ?? "").frame(minWidth: 52, alignment: .trailing)
                Text(Formatting.bytes(item.file.fileSizeBytes)).frame(minWidth: 62, alignment: .trailing)
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(striped ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onTapGesture(count: 2, perform: play)
        .onHover { hovering = $0 }
        .contextMenu { Button("播放", systemImage: "play", action: play) }
    }
}
