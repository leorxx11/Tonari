/// The system taking the sound away, for a call or another app, and giving it back.
nonisolated enum AudioInterruption: Equatable {
    case began
    case ended(shouldResume: Bool)
}
