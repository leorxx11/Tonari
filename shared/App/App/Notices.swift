import Foundation
import Observation

/// Outcomes worth a glance, not a tap: a banner slides in at the top and
/// leaves on its own. Failures of background tasks also land in the inbox.
@Observable
final class Notices {
    struct Notice: Equatable {
        enum Kind {
            case success, failure, info
        }

        let id = UUID()
        let text: String
        let kind: Kind
    }

    var current: Notice?

    func show(_ text: String, _ kind: Notice.Kind = .success) {
        current = Notice(text: text, kind: kind)
    }
}
