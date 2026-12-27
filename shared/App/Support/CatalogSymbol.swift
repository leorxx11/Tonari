import TonariCore

extension Catalog {
    /// The library row's symbol.
    var systemImage: String {
        switch self {
        case .dlsite: "headphones"
        case .fanza: "film.stack"
        }
    }
}
