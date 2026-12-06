import Foundation

/// What the search tab shows for a query: matching works, and the people,
/// circles, makers and tags whose names match, each with its work count.
public struct LibrarySearch: Sendable, Equatable {
    public let works: [Work]
    private let names: [LibraryStats.Category: [LibraryStats.Entry]]

    public var isEmpty: Bool { works.isEmpty && names.values.allSatisfy(\.isEmpty) }

    /// `#tag` narrows both works and names to tags.
    public init(_ query: String, works: [Work], stats: LibraryStats) {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let tagOnly = trimmed.hasPrefix("#")
        let needle = tagOnly ? trimmed.dropFirst().trimmingCharacters(in: .whitespaces) : trimmed
        self.works = works.filter { $0.matches(search: trimmed) }
        names = Dictionary(uniqueKeysWithValues: (tagOnly ? [.genres] : LibraryStats.Category.allCases).map { category in
            (category, needle.isEmpty ? [] : stats[category].filter { $0.name.lowercased().contains(needle) })
        })
    }

    public subscript(category: LibraryStats.Category) -> [LibraryStats.Entry] { names[category] ?? [] }
}
