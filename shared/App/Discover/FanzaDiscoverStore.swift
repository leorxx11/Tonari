import Foundation
import Observation
import TonariCore

/// FANZA lists read through the Tonari server, kept for the session. The
/// discover tab's own lists are saved too, so a cold start shows the last
/// ones at once, as `DiscoverStore` does for DLsite.
@Observable
final class FanzaDiscoverStore {
    struct List {
        var items: [FanzaListItem] = []
        var total: Int?
        var pages = 0
        var hasMore = false
        var loading = false
        var error: String?

        /// Nothing to show because the last request failed.
        var failed: Bool { items.isEmpty && !loading && error != nil }
        /// The site answered with no works.
        var foundNothing: Bool { items.isEmpty && !loading && error == nil && pages > 0 }
    }

    private(set) var lists: [FanzaList: List] = [:]
    /// FANZA works opened live this session, by how they were opened, so
    /// opening one again shows it at once; pulling down fetches it afresh.
    private(set) var works: [FanzaWorkRef: Work] = [:]
    private var saved: [String: SavedList]

    init() {
        let file = Self.file
        saved = FileManager.default.fileExists(atPath: file.path)
            ? (try? JSONDecoder().decode([String: SavedList].self, from: Data(contentsOf: file))) ?? [:]
            : [:]
        for (name, list) in Self.keptLists {
            guard let page = saved[name]?.page else { continue }
            lists[list] = List(items: page.items, total: page.total, pages: 1, hasMore: page.hasMore)
        }
    }

    func list(_ list: FanzaList) -> List {
        lists[list] ?? List()
    }

    /// Reads a work live, finding its cid first when only the 番号 is known.
    func open(_ ref: FanzaWorkRef) async throws {
        let server = try TonariServer.configured()
        let cid: String
        switch ref {
        case .cid(let id):
            cid = id
        case .number(let number):
            guard let first = try await server.match(number).candidates.first else {
                throw Fanza.Failure("FANZA 上没有 \(number) 的数字版")
            }
            cid = first.cid
        }
        works[ref] = Work.fanzaOnline(try await server.work(cid))
    }

    /// The first page, unless this list was read already.
    func load(_ list: FanzaList) async {
        guard lists[list] == nil else { return }
        await fetch(list, replacing: true)
    }

    func refresh(_ list: FanzaList) async {
        guard lists[list]?.loading != true else { return }
        await fetch(list, replacing: true)
    }

    func loadMore(_ list: FanzaList) async {
        guard let current = lists[list], current.hasMore, !current.loading else { return }
        await fetch(list, replacing: false)
    }

    /// At launch: refetches, one after another, the saved lists older than
    /// `DiscoverStore.staleAfter`.
    func refreshStale(now: Date = .now) async {
        guard TonariServer.isConfigured else { return }
        let stale = saved.filter { now.timeIntervalSince($0.value.fetchedAt) > DiscoverStore.staleAfter }
        for name in stale.keys { await refresh(Self.keptLists[name]!) }
    }

    private func fetch(_ list: FanzaList, replacing: Bool) async {
        var state = lists[list] ?? List()
        state.loading = true
        state.error = nil
        lists[list] = state
        let page = replacing ? 1 : state.pages + 1
        do {
            let result = try await TonariServer.configured().list(list, page: page)
            // A list can shift between two pages, repeating a work.
            let seen = replacing ? [] : Set(state.items.map(\.id))
            state.items = (replacing ? [] : state.items) + result.items.filter { !seen.contains($0.id) }
            state.total = result.total
            state.pages = page
            state.hasMore = result.hasMore
            if replacing { save(list, result) }
        } catch {
            state.error = error.localizedDescription
        }
        state.loading = false
        lists[list] = state
    }

    // MARK: - Saved lists

    private struct SavedList: Codable {
        let page: FanzaListPage
        let fetchedAt: Date
    }

    nonisolated static let file = URL.appCaches.appending(path: "discover_fanza.json")

    /// The discover tab's own lists, the only ones kept, by the name each is
    /// saved under.
    private static let keptLists: [String: FanzaList] = [
        "ranking.daily": .ranking(.daily), "ranking.weekly": .ranking(.weekly), "ranking.monthly": .ranking(.monthly),
        "new": .newReleases, "sale": .sale,
    ]

    private func save(_ list: FanzaList, _ page: FanzaListPage) {
        guard let name = Self.keptLists.first(where: { $0.value == list })?.key else { return }
        saved[name] = SavedList(page: page, fetchedAt: .now)
        do {
            try JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
        } catch {
            DiagnosticLog.shared.write("discover", "save_failed", ["error": "\(error)"])
        }
    }
}
