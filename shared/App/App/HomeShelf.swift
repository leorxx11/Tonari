import TonariCore

nonisolated enum HomeShelf: Hashable, Sendable {
    /// Played before, not for a month; longest ago first.
    case forgotten
    /// Never played since import; longest in the library first.
    case unplayed

    var title: String {
        switch self {
        case .forgotten: "好久没播放"
        case .unplayed: "还没播放过"
        }
    }

    func works(limit: Int? = nil, _ db: Database) throws -> [Work] {
        switch self {
        case .forgotten: try HomeQueries.forgotten(limit: limit, db)
        case .unplayed: try HomeQueries.unplayed(limit: limit, db)
        }
    }
}
