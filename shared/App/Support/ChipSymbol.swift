import TonariCore

extension WorkChip.Kind {
    var systemImage: String {
        switch self {
        case .voiceActor: "person.fill"
        case .circle: "building.2.fill"
        case .genre: "number"
        case .series: "books.vertical.fill"
        case .scenarioWriter: "pencil"
        case .illustrator: "paintbrush.fill"
        case .musician: "music.note"
        }
    }
}
