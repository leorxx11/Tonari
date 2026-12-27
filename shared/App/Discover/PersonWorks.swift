import TonariCore

/// Someone's works in the library, in the order the wall behind the shelf
/// shows them.
nonisolated struct PersonWorks: Sendable {
    var works: [Work] = []
    var remoteIds: Set<String> = []

    static func fetch(_ name: String, _ catalog: Catalog, sort: WorkSort) -> @Sendable (Database) throws -> PersonWorks {
        { db in
            PersonWorks(
                works: try WorkQueries.library(sort: sort, source: .all, catalog: catalog).fetchAll(db).filter { $0.voiceActors.contains(name) },
                remoteIds: try WorkQueries.remoteFolderIds(db)
            )
        }
    }
}

extension AppDatabase {
    /// Where a name from the library's stats leads: people to their own
    /// page, the rest to the library's works.
    func route(to name: String, in category: LibraryStats.Category) -> Route {
        switch category {
        case .voiceActors: .voiceActor(name)
        case .actresses: .fanzaActress(try! reader.read { try WorkQueries.actress(named: name, $0) }!)
        case .circles, .makers, .genres: .chip(WorkChip(category.kind, name))
        }
    }
}
