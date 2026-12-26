import Intents
import TonariCore
import UIKit

/// Portrait everywhere except the video player, which may turn sideways;
/// also takes the system's wake-up for finished offline downloads and
/// Siri's requests to play a suggested work.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientations = UIInterfaceOrientationMask.portrait
    static var playMedia: PlayMediaHandler!

    /// Only `INPlayMediaIntent` is listed in Info.plist's `INIntentsSupported`.
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        Self.playMedia
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        OfflineDownloads.backgroundCompletion = completionHandler
    }

    /// Active foreground window scene, preferring the foreground-active one
    /// when multiple scenes exist (e.g. AirPlay / PiP).
    static var activeWindowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    /// Changes what the app may rotate to and optionally turns to `preferred`
    /// now. Notifies every window and presented view controller in the scene
    /// (including `NoticeWindow` and full-screen covers), otherwise UIKit
    /// keeps the cached portrait mask on the topmost window and rejects rotation.
    static func allow(_ orientations: UIInterfaceOrientationMask, turningTo preferred: UIInterfaceOrientationMask? = nil) {
        self.orientations = orientations
        guard let scene = activeWindowScene else { return }
        for window in scene.windows {
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
        }
        guard let preferred else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: preferred)) { @Sendable error in
            DiagnosticLog.shared.write("video", "rotate_failed", [
                "preferred": preferred.rawValue, "allowed": orientations.rawValue, "error": "\(error)",
            ])
        }
    }
}
