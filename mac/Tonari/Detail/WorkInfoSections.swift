import SwiftUI
import TonariCore

extension EnvironmentValues {
    /// Where a tag, series or creator leads: the library's works, or the
    /// site's on a page read live.
    @Entry var chipRoute: (WorkChip) -> Route = { .chip($0) }
}

/// Cover, title and numbers side by side, heading a work's page.
struct WorkHeader<Cover: View, Info: View>: View {
    let facts: [WorkFact]
    let isWide: Bool
    var minHeight: CGFloat?
    @ViewBuilder let cover: () -> Cover
    @ViewBuilder let info: () -> Info

    var body: some View {
        HStack(alignment: .top, spacing: isWide ? 22 : 18) {
            cover()
            VStack(alignment: .leading, spacing: 0, content: info)
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            if isWide, !facts.isEmpty {
                Divider()
                FactColumn(facts: facts)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 14)
    }
}

/// Title, voice actors, then circle, date and languages.
struct WorkTitle: View {
    let work: Work
    let isWide: Bool
    var showsOriginal = false

    @Environment(AppModel.self) private var model
    @Environment(\.chipRoute) private var chipRoute

    var body: some View {
        Text(showsOriginal ? work.title : work.displayTitle)
            .font(.system(size: isWide ? 18 : 16, weight: .bold))
            .lineLimit(3)
            .textSelection(.enabled)
            .help(work.title)
        if !work.voiceActors.isEmpty {
            FlowLayout(spacing: 0, lineSpacing: 2) {
                ForEach(Array(work.voiceActors.enumerated()), id: \.offset) { index, name in
                    Button((index > 0 ? "、" : "") + name) { model.push(.voiceActor(name)) }
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(Color.seal)
            .padding(.top, 6)
        }
        credits.padding(.top, 4)
    }

    private var credits: some View {
        let circle = work.circleName.flatMap { $0.isEmpty ? nil : $0 }
        let rest = [work.releaseDate.map(Formatting.date), work.supportedLanguages.isEmpty ? nil : work.supportedLanguages.joined(separator: "、")]
            .compactMap(\.self).joined(separator: " · ")
        return HStack(spacing: 0) {
            if let circle {
                Button(circle) { model.push(chipRoute(WorkChip(.circle, circle))) }
                if !rest.isEmpty { Text(" · ") }
            }
            Text(rest)
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Tags and series as capsules that open the works sharing them.
struct WorkTags: View {
    let work: Work

    @Environment(AppModel.self) private var model
    @Environment(\.chipRoute) private var chipRoute

    var body: some View {
        let chips = work.genreNames.map { WorkChip(.genre, $0) }
            + [work.seriesName].compactMap(\.self).filter { !$0.isEmpty }.map { WorkChip(.series, $0) }
        if !chips.isEmpty {
            FlowLayout(spacing: 7, lineSpacing: 7) {
                ForEach(chips, id: \.self) { chip in
                    Button(chip.kind == .series ? chip.label : chip.value) { model.push(chipRoute(chip)) }
                        .buttonStyle(ChipButtonStyle())
                }
            }
        }
    }
}

/// Scenario, illustration and music; voice actors sit under the title.
struct WorkCredits: View {
    let work: Work

    @Environment(AppModel.self) private var model
    @Environment(\.chipRoute) private var chipRoute

    var body: some View {
        let columns: [(WorkChip.Kind, [String])] = [
            (.scenarioWriter, work.scenarioWriters), (.illustrator, work.illustrators), (.musician, work.musicians),
        ].filter { !$0.1.isEmpty }
        if !columns.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("制作").font(.title3.bold())
                HStack(alignment: .top, spacing: 44) {
                    ForEach(columns, id: \.0) { kind, names in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.label).foregroundStyle(.secondary)
                            ForEach(names, id: \.self) { name in
                                Button(name) { model.push(chipRoute(WorkChip(kind, name))) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.top, 26)
        }
    }
}

/// The DLsite description with its pictures in place; one that isn't on disk
/// offers to download.
struct WorkDescriptionSection: View {
    let work: Work
    let showsOriginal: Bool

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @State private var items: [WorkDescription.Item] = []
    /// Bumped after a download so the files on disk are looked at again.
    @State private var downloads = 0

    var body: some View {
        let translated = work.descriptionHtmlZh.flatMap { $0.isEmpty ? nil : $0 }
        let html = showsOriginal ? work.descriptionHtml : translated ?? work.descriptionHtml
        VStack(alignment: .leading, spacing: 12) {
            if !items.isEmpty {
                Text("简介").font(.title3.bold())
                content.id(downloads)
            }
        }
        .padding(.top, items.isEmpty ? 0 : 26)
        .task(id: html) {
            guard let html else { return items = [] }
            do {
                items = try WorkDescription.parse(html)
            } catch {
                DiagnosticLog.shared.write("detail", "description_parse_failed", ["productId": work.productId, "error": "\(error)"])
                items = []
            }
        }
    }

    /// Lazy, so a long description lays out only as it scrolls in.
    private var content: some View {
        let urls = WorkDescription.imageURLs(items)
        let local = localImages(count: urls.count)
        let shown = local.compactMap(\.self)
        return LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .text(let blocks):
                    DescriptionText(blocks: blocks)
                case .image(let url):
                    if let path = local[urls.firstIndex(of: url)!] {
                        FittedLocalImage(path: path)
                            .clipShape(.rect(cornerRadius: 6))
                            .frame(maxWidth: 440)
                            .onTapGesture {
                                window.gallery = GallerySelection(images: shown.map(GalleryImage.local), index: shown.firstIndex(of: path)!)
                            }
                    } else {
                        HStack(spacing: 12) {
                            Label("简介图片未下载", systemImage: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                            Button("下载", action: downloadImages).disabled(model.tasks.isBusy)
                        }
                    }
                }
            }
        }
    }

    /// Each description image's downloaded copy, nil where there is none.
    private func localImages(count: Int) -> [String?] {
        let paths = work.descriptionImageLocalPaths
        return (0..<count).map { index in
            guard index < paths.count, !paths[index].isEmpty else { return nil }
            return FileManager.default.fileExists(atPath: URL.appData.appending(path: paths[index]).path) ? paths[index] : nil
        }
    }

    /// Fetches whatever images the work is missing; ones on disk are kept.
    private func downloadImages() {
        let tasks = model.tasks
        let productId = work.productId
        Task {
            await tasks.run("下载简介图片", detail: productId) {
                try await enrichment.service.downloadMissingImages(productId) { completed, total, label in
                    Task { @MainActor in tasks.report("\(label)（\(completed)/\(total)）") }
                }
                return "简介图片已下载"
            }
            downloads += 1
        }
    }
}

/// Translating a work, and switching its page between the two.
struct TranslationMenuItems: View {
    let work: Work
    var tracks: [Track] = []
    @Binding var showsOriginal: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database

    var body: some View {
        let isTranslated = work.isTranslated(tracks: tracks)
        Button(isTranslated ? "重新翻译" : "翻译为中文", systemImage: "character.bubble") {
            model.translate(work.productId, force: isTranslated, database: database) { showsOriginal = false }
        }
        .disabled(model.tasks.isBusy)
        Button(showsOriginal ? "显示译文" : "显示原文", systemImage: "character.book.closed") { showsOriginal.toggle() }
    }
}

/// One of a work's numbers.
struct WorkFact: Identifiable {
    let label: String
    let value: String

    var id: String { label }

    /// Only what the site gave us.
    static func list(_ values: [(String, String?)]) -> [WorkFact] {
        values.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : WorkFact(label: label, value: $0) } }
    }

    static func dlsite(_ work: Work) -> [WorkFact] {
        let ranks = [("24 小时", work.rankDay), ("7 日", work.rankWeek), ("30 日", work.rankMonth)]
        let rating = work.rating.flatMap { rating in
            rating > 0 ? rating.formatted(.number.precision(.fractionLength(2))) + (work.ratingCount.map { " (\(Formatting.count($0)))" } ?? "") : nil
        }
        let file = [work.fileSize, work.fileFormats.isEmpty ? nil : work.fileFormats.joined(separator: "、")]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        return list([
            ("评分", rating),
            ("销量", work.dlCount.map(Formatting.count)),
            ("排名", ranks.compactMap { label, rank in rank.map { "\(label)第 \($0) 名" } }.first),
            ("价格", (work.currentPrice ?? work.officialPrice).map { "\(Formatting.count($0)) JPY" }),
            ("文件", file),
            ("年龄", work.ageRating),
        ])
    }

    static func fanza(_ work: Work) -> [WorkFact] {
        let rank = [("周榜", work.rankWeek), ("月榜", work.rankMonth)]
            .compactMap { label, rank in rank.map { (label, $0) } }.min { $0.1 < $1.1 }
        let detail = work.fanzaDetail
        return list([
            ("评分", work.rating.map { $0.formatted(.number.precision(.fractionLength(2))) + (work.ratingCount.map { " (\(Formatting.count($0)))" } ?? "") }),
            ("收藏", work.wishlistCount.map(Formatting.count)),
            ("排名", rank.map { "\($0.0)第 \($0.1) 名" }),
            ("配信", detail.map { Formatting.slashDate($0.deliveryStartAt, in: Fanza.timeZone) }),
            ("时长", detail.flatMap { $0.durationSeconds > 0 ? "\($0.durationSeconds / 60) 分钟" : nil }),
            ("片商", work.circleName),
        ])
    }
}

/// The numbers beside the title in a wide window.
struct FactColumn: View {
    let facts: [WorkFact]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(facts) { fact in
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

/// The first of them on a line, in a narrow one.
struct FactLine: View {
    let facts: [WorkFact]

    var body: some View {
        if !facts.isEmpty {
            FlowLayout(spacing: 16, lineSpacing: 4) {
                ForEach(facts.prefix(4)) { fact in
                    HStack(spacing: 4) {
                        Text(fact.label).foregroundStyle(.secondary)
                        Text(fact.value).fontWeight(.medium)
                    }
                }
            }
            .padding(.bottom, 12)
        }
    }
}

extension AppModel {
    /// Runs a metadata refresh as a task, its images counted as they arrive.
    func refresh(
        _ productId: String, _ title: String, done: String, with enrichment: EnrichmentQueue,
        _ operation: @escaping (MetadataEnrichment, @escaping MetadataEnrichment.ImageProgress) async throws -> Void
    ) {
        let tasks = tasks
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
