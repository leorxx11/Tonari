import Intents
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

    /// Changes what the app may rotate to and turns to `preferred` now.
    static func allow(_ orientations: UIInterfaceOrientationMask, turningTo preferred: UIInterfaceOrientationMask) {
        self.orientations = orientations
        // The video player's onDisappear also runs while the app is torn
        // down, after its scene has gone; there's nothing left to turn then.
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: preferred))
    }
}
