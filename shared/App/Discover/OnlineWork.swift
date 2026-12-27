import Foundation
import Observation
import TonariCore

/// A DLsite work outside the library, as its page reads it. A work opened
/// before shows from disk; after a day its sales, rating and price are
/// fetched again (the rest hardly changes), and refreshing fetches
/// everything.
@Observable
final class OnlineWork {
    let productId: String
    let samples = SamplePlayer()
    private(set) var work: Work?
    private(set) var error: String?

    private static let statsStaleAfter: TimeInterval = 24 * 3600

    init(productId: String) {
        self.productId = productId
    }

    func load(with service: MetadataEnrichment) async {
        error = nil
        guard let cached = OnlineWorkCache.work(productId) else { return await reload(fresh: false, with: service) }
        if work == nil { work = cached.work }
        if let sample = OnlineWorkCache.sample(productId) {
            samples.load(sample)
        } else {
            await loadSample()
        }
        guard Date.now.timeIntervalSince(cached.savedAt) > Self.statsStaleAfter else { return }
        do {
            let fresh = try await service.refreshStats(of: cached.work)
            work = fresh
            OnlineWorkCache.save(fresh)
        } catch {
            DiagnosticLog.shared.write("discover", "stats_failed", ["productId": productId, "error": "\(error)"])
        }
    }

    /// The whole work and its preview, fetched side by side so the preview
    /// doesn't pop in after everything else. `fresh` skips the server's cache.
    func reload(fresh skipCache: Bool, with service: MetadataEnrichment) async {
        async let sample: Void = loadSample()
        do {
            let fresh = try await service.preview(productId, fresh: skipCache)
            work = fresh
            OnlineWorkCache.save(fresh)
        } catch {
            DiagnosticLog.shared.write("discover", "work_failed", ["productId": productId, "error": "\(error)"])
            if work == nil { self.error = error.localizedDescription }
        }
        await sample
    }

    /// "None" is kept too, so a work without a preview isn't asked again.
    private func loadSample() async {
        do {
            let sample = try await TonariServer.configured().dlsiteSample(productId)
            samples.load(sample)
            OnlineWorkCache.save(sample, for: productId)
        } catch {
            DiagnosticLog.shared.write("discover", "sample_failed", ["productId": productId, "error": "\(error)"])
        }
    }

    /// Tags, series and creators lead to DLsite's lists. A tag DLsite gave
    /// no id for can't be searched there, so it opens the library's instead.
    func route(_ chip: WorkChip) -> Route {
        switch chip.kind {
        case .genre:
            work!.genresJson.first { $0.name == chip.value }?.id.map { .catalog(.genre(id: $0, name: chip.value)) } ?? .chip(chip)
        case .series:
            work!.seriesId.map { .catalog(.series(id: $0, name: chip.value)) } ?? .chip(chip)
        case .circle:
            .catalog(.circle(chip.value))
        case .voiceActor:
            .voiceActor(chip.value)
        case .scenarioWriter, .illustrator, .musician:
            .catalog(.creator(chip.value))
        }
    }
}
