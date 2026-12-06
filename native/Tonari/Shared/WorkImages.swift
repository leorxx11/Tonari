import Foundation
import TonariCore

enum WorkImages {
    /// Drops the images of works that are gone for good: after a deletion,
    /// and at launch for what earlier ones left behind.
    @concurrent
    static func prune(_ database: AppDatabase) async {
        do {
            try database.pruneImages(in: .documentsDirectory)
        } catch {
            DiagnosticLog.shared.write("storage", "prune_failed", ["error": "\(error)"])
        }
    }
}
