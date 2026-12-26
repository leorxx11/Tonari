import Foundation

/// Circles, voice actors and tags across the visible library, each ranked by
/// how many works carry it, with FANZA's makers and actresses kept apart.
public struct LibraryStats: Sendable, Equatable {
    public struct Entry: Sendable, Hashable {
        public let name: String
        public let count: Int
    }

    public enum Category: CaseIterable, Sendable {
        case circles, voiceActors, actresses, makers
        /// Both catalogs' tags.
        case genres

        public init(_ kind: WorkChip.Kind, _ catalog: Catalog) {
            self = switch (kind, catalog) {
            case (.circle, .dlsite): .circles
            case (.circle, .fanza): .makers
            case (.voiceActor, .dlsite): .voiceActors
            case (.voiceActor, .fanza): .actresses
            default: .genres
            }
        }

        public var kind: WorkChip.Kind {
            switch self {
            case .circles, .makers: .circle
            case .voiceActors, .actresses: .voiceActor
            case .genres: .genre
            }
        }

        public var label: String {
            kind.label(self == .makers || self == .actresses ? .fanza : .dlsite)
        }
    }

    private let byCategory: [Category: [Entry]]

    public init(_ works: [Work]) {
        var counts: [Category: [String: Int]] = [:]
        func bump(_ category: Category, _ names: [String]) {
            for name in Set(names.map { $0.trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
                counts[category, default: [:]][name, default: 0] += 1
            }
        }
        for work in works {
            let catalog = Catalog.of(work.productId)
            bump(Category(.circle, catalog), [work.circleName].compactMap(\.self))
            bump(Category(.voiceActor, catalog), work.voiceActors)
            bump(.genres, work.genreNames)
        }
        byCategory = counts.mapValues(Self.ranked)
    }

    public subscript(category: Category) -> [Entry] { byCategory[category] ?? [] }

    private static func ranked(_ counts: [String: Int]) -> [Entry] {
        counts.map { Entry(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }
}
