import TonariCore

/// Product ids in the library, to mark what's already owned.
enum LibraryIds {
    nonisolated static func fetch(_ db: Database) throws -> Set<String> {
        try Set(String.fetchAll(db, sql: "SELECT product_id FROM works WHERE is_removed = 0"))
    }
}

extension CatalogItem {
    /// Circle · voice actors, whichever the list gave.
    var creditLine: String {
        ([circle].compactMap(\.self) + voiceActors.prefix(2)).joined(separator: " · ")
    }
}

extension FanzaList {
    var title: String {
        switch self {
        case .ranking: "排行榜"
        case .newReleases: "新作"
        case .sale: "特价中"
        case .search(let word, _): word
        case .actress: "女优作品"
        }
    }

    var isRanking: Bool {
        if case .ranking = self { true } else { false }
    }
}

extension FanzaListItem {
    func isOwned(in library: Set<String>) -> Bool {
        number.map(library.contains) ?? false
    }

    /// The library's page for a work it holds, else FANZA's, read live.
    func route(in library: Set<String>) -> Route {
        isOwned(in: library) ? .work(number!) : .fanzaOnlineWork(.cid(cid))
    }

    /// 番号 · VR · the first two actresses.
    var creditLine: String {
        ([number, contentType == "vr" ? "VR" : nil].compactMap(\.self) + actresses.prefix(2)).joined(separator: " · ")
    }
}

extension Catalog {
    /// Heads the works a site has, with how many once known.
    func heading(total: Int?) -> String {
        total.map { "\(label) · \(Formatting.count($0)) 部" } ?? label
    }
}
