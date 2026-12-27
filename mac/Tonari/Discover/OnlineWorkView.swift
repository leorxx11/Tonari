import SwiftUI
import TonariCore

/// A DLsite work read live, laid out like the library's page with the chobit
/// preview where the tracks would be; nothing enters the library.
struct OnlineWorkView: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(PlaybackController.self) private var player
    @Environment(VideoController.self) private var video
    @Environment(NowPlaying.self) private var nowPlaying
    @State private var online: OnlineWork
    @State private var coverIndex: Int? = 0
    @State private var isWide = true
    @State private var titleHidden = false

    private var productId: String { online.productId }
    private var samples: SamplePlayer { online.samples }

    init(productId: String) {
        _online = State(initialValue: OnlineWork(productId: productId))
    }

    var body: some View {
        ScrollView {
            if let work = online.work {
                VStack(alignment: .leading, spacing: 0) {
                    OwnedBanner(productId: productId)
                    header(work)
                    if !isWide { FactLine(facts: WorkFact.dlsite(work)) }
                    WorkTags(work: work)
                    if !samples.tracks.isEmpty || !samples.videos.isEmpty { sampleSection.padding(.top, 20) }
                    if let html = work.descriptionHtml { OnlineDescription(html: html) }
                    WorkCredits(work: work)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .environment(\.chipRoute, online.route)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if online.work == nil {
                if let error = online.error {
                    LoadFailed(error: error) { await online.load(with: enrichment.service) }
                } else {
                    ProgressView()
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 720 } action: { isWide = $0 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { titleHidden = $1 }
        .navigationTitle(titleHidden ? online.work?.title ?? productId : productId)
        .toolbar {
            ToolbarItem { RefreshButton { await online.reload(fresh: true, with: enrichment.service) } }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("复制编号", systemImage: "doc.on.doc") { model.copyNumber(productId) }
            }
        }
        .task { await online.load(with: enrichment.service) }
        .onDisappear { samples.stop() }
        // The preview and the app's players never sound together: starting
        // the preview pauses them, and either of them starting ends it.
        .onChange(of: player.isPlaying) { _, playing in if playing { samples.stop() } }
        .onChange(of: video.isPlaying) { _, playing in if playing { samples.stop() } }
    }

    private func header(_ work: Work) -> some View {
        let images = ([work.mainImageUrl].compactMap(\.self) + work.sampleImageUrls).compactMap(URL.init(string:))
        return WorkHeader(facts: WorkFact.dlsite(work), isWide: isWide, minHeight: isWide ? 177 : 142) {
            CoverPager(images: images.map(GalleryImage.remote), seed: productId, index: $coverIndex) { index in
                RemoteImage(url: images[index]) { $0.resizable().scaledToFit() } placeholder: { ProgressView().controlSize(.small) }
            }
            .frame(width: isWide ? 236 : 190)
        } info: {
            WorkTitle(work: work, isWide: isWide)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                WantedButton(work: work, kind: .solid)
                SiteLink(site: .dlsite, url: DLsite.workURL(productId))
            }
        }
    }

    // MARK: - Preview

    /// chobit's videos as posters, then its tracks.
    private var sampleSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            let counts = [
                samples.videos.isEmpty ? nil : "\(samples.videos.count) 个视频",
                samples.tracks.isEmpty ? nil : "\(samples.tracks.count) 首",
            ]
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("试听").font(.title3.bold())
                Text(counts.compactMap(\.self).joined(separator: " · ")).foregroundStyle(.secondary)
            }
            .padding(.bottom, 6)
            if !samples.videos.isEmpty {
                FlowLayout(spacing: 16, lineSpacing: 14) {
                    ForEach(samples.videos) { sampleVideo($0) }
                }
                .padding(.vertical, 6)
            }
            ForEach(samples.tracks.indices, id: \.self) { index in
                SampleRow(number: index + 1, track: samples.tracks[index], samples: samples) {
                    samples.toggle(index, yielding: nowPlaying)
                }
            }
        }
    }

    private func sampleVideo(_ preview: ChobitSample.Video) -> some View {
        Button {
            samples.stop()
            window.playPreview(preview.url, yielding: nowPlaying)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.imageBackground
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let poster = preview.poster {
                            RemoteImage(url: poster) { $0.resizable().scaledToFill() } placeholder: { EmptyView() }
                        }
                    }
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular, in: .circle)
                    }
                    .clipShape(.rect(cornerRadius: 8))
                Text(preview.title).lineLimit(1)
            }
            .frame(width: 256)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放试听视频 \(preview.title)")
    }
}

/// Like a track in the library: double-clicking plays it, and so does the
/// button its number turns into under the pointer.
private struct SampleRow: View {
    let number: Int
    let track: ChobitSample.Track
    let samples: SamplePlayer
    let toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        let isCurrent = samples.current == number - 1
        HStack(spacing: 12) {
            Group {
                if hovering {
                    Button(action: toggle) {
                        Image(systemName: isCurrent && samples.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 24, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                } else if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color.seal)
                        .symbolEffect(.variableColor.iterative, isActive: samples.isPlaying)
                } else {
                    Text("\(number)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .frame(width: 24)
            Text(track.title).fontWeight(isCurrent ? .semibold : .regular).lineLimit(1)
            Spacer(minLength: 0)
            if isCurrent { ProgressView(value: samples.progress).tint(Color.seal).frame(width: 90) }
            Text(track.playtime)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(number.isMultiple(of: 2) ? AnyShapeStyle(.clear) : AnyShapeStyle(.quinary), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onTapGesture(count: 2, perform: toggle)
        .onHover { hovering = $0 }
        .contextMenu { Button("播放", systemImage: "play", action: toggle) }
    }
}

/// Atop a work read live that the library has too.
struct OwnedBanner: View {
    let productId: String

    @Environment(AppModel.self) private var model
    @Environment(\.siteMarks) private var marks

    var body: some View {
        if marks.owned.contains(productId) {
            Button { model.push(.work(productId)) } label: {
                HStack {
                    Label("已在资料库", systemImage: "checkmark.circle.fill")
                    Spacer()
                    Text("打开").fontWeight(.semibold)
                }
                .foregroundStyle(.green)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(.green.opacity(0.12), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 16)
        }
    }
}

/// Puts a work read live on the 心愿单 or takes it off.
struct WantedButton: View {
    let work: Work
    var kind = PillButtonStyle.Kind.plain

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @Environment(\.siteMarks) private var marks

    var body: some View {
        let wanted = marks.wanted.contains(work.productId)
        Button(wanted ? "已在心愿单" : "加入心愿单", systemImage: wanted ? "bookmark.fill" : "bookmark") {
            model.setWanted(!wanted, WantedWork(
                productId: work.productId, title: work.title, circle: work.circleName, coverUrl: work.mainImageUrl!, addedAt: .now
            ), database: database)
        }
        .buttonStyle(PillButtonStyle(kind: kind))
    }
}

struct SiteLink: View {
    let site: Catalog
    let url: URL

    var body: some View {
        Link(destination: url) { Label(site.label, systemImage: "safari") }
            .buttonStyle(PillButtonStyle())
            .help("在 \(site.label) 中打开")
    }
}

/// A description with its pictures in place, loaded over the network.
struct OnlineDescription: View {
    let html: String

    @Environment(MainWindow.self) private var window
    @State private var items: [WorkDescription.Item] = []

    var body: some View {
        let images = WorkDescription.imageURLs(items).compactMap(URL.init(string:))
        VStack(alignment: .leading, spacing: 12) {
            if !items.isEmpty {
                Text("简介").font(.title3.bold())
                // Lazy, so a long description lays out only as it scrolls in.
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        switch item {
                        case .text(let blocks):
                            DescriptionText(blocks: blocks)
                        case .image(let url):
                            if let url = URL(string: url) { picture(url, among: images) }
                        }
                    }
                }
            }
        }
        .padding(.top, items.isEmpty ? 0 : 26)
        .task(id: html) {
            do {
                items = try WorkDescription.parse(html)
            } catch {
                DiagnosticLog.shared.write("discover", "description_parse_failed", ["error": "\(error)"])
                items = []
            }
        }
    }

    private func picture(_ url: URL, among images: [URL]) -> some View {
        RemoteImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
            Color.imageBackground.aspectRatio(16 / 10, contentMode: .fit)
        }
        .clipShape(.rect(cornerRadius: 6))
        .frame(maxWidth: 440)
        .onTapGesture {
            window.gallery = GallerySelection(images: images.map(GalleryImage.remote), index: images.firstIndex(of: url)!)
        }
    }
}
