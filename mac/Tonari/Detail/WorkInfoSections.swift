import SwiftUI
import TonariCore

/// Tags and series as capsules that open the works sharing them.
struct WorkTags: View {
    let work: Work

    @Environment(AppModel.self) private var model

    var body: some View {
        let chips = work.genreNames.map { WorkChip(.genre, $0) }
            + [work.seriesName].compactMap(\.self).filter { !$0.isEmpty }.map { WorkChip(.series, $0) }
        if !chips.isEmpty {
            FlowLayout(spacing: 7, lineSpacing: 7) {
                ForEach(chips, id: \.self) { chip in
                    Button(chip.kind == .series ? chip.label : chip.value) { model.push(.chip(chip)) }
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
                                Button(name) { model.push(.chip(WorkChip(kind, name))) }.buttonStyle(.plain)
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

    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @State private var items: [WorkDescription.Item] = []
    /// Bumped after a download so the files on disk are looked at again.
    @State private var downloads = 0

    var body: some View {
        let html = work.descriptionHtmlZh.flatMap { $0.isEmpty ? nil : $0 } ?? work.descriptionHtml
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

/// One of a work's numbers.
struct WorkFact: Identifiable {
    let label: String
    let value: String

    var id: String { label }

    /// Only what the site gave us.
    static func list(_ values: [(String, String?)]) -> [WorkFact] {
        values.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : WorkFact(label: label, value: $0) } }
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
