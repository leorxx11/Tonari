import AVFoundation
import TonariCore
import UIKit

/// Passes the audio session's and the app's own events on to the players.
enum SystemEvents {
    static func connect(audio: PlaybackController, video: VideoController) {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard let interruption = AudioInterruption(note) else { return }
            MainActor.assumeIsolated {
                audio.interrupted(interruption)
                video.interrupted(interruption)
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                audio.routeChanged()
                DiagnosticLog.shared.write("player", "route_change", ["reason": reason, "output": audio.route.name ?? "iPhone"])
            }
        }
        video.isInBackground = { UIApplication.shared.applicationState == .background }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { video.enteredBackground() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { video.willEnterForeground() }
        }
    }
}

private extension AudioInterruption {
    nonisolated init?(_ note: Notification) {
        switch (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) {
        case .began:
            self = .began
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            self = .ended(shouldResume: options.contains(.shouldResume))
        default:
            return nil
        }
    }
}
