import TonariCore

nonisolated extension Work {
    /// Voice actors · circle, then any extras, skipping what's unknown.
    func creditLine(_ extras: String?...) -> String {
        ([voiceActors.isEmpty ? nil : voiceActors.joined(separator: "、"), circleName] + extras)
            .compactMap(\.self).joined(separator: " · ")
    }
}
