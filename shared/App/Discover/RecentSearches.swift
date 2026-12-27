import Foundation
import Observation
import TonariCore

/// Searches picked on this device, newest first. Kept in user defaults, not
/// the database, so backups leave them out.
@Observable
final class RecentSearches {
    enum Item: Codable, Hashable, Identifiable {
        case query(String)
        case work(productId: String, title: String, cover: String?)
        case chip(WorkChip)

        var id: String {
            switch self {
            case .query(let text): "query:\(text)"
            case .work(let productId, _, _): "work:\(productId)"
            case .chip(let chip): "chip:\(chip.kind.rawValue):\(chip.value)"
            }
        }
    }

    private static let key = "search.recent"
    private static let limit = 20

    private(set) var items: [Item]

    init() {
        items = UserDefaults.standard.string(forKey: Self.key).map { try! JSONDecoder().decode([Item].self, from: Data($0.utf8)) } ?? []
    }

    func record(_ item: Item) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        items = Array(items.prefix(Self.limit))
        save()
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() {
        // A JSON string rather than data, so backups (string / number / list prefs only) carry it.
        UserDefaults.standard.set(String(decoding: try! JSONEncoder().encode(items), as: UTF8.self), forKey: Self.key)
    }
}
