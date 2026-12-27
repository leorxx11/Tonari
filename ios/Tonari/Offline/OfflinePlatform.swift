import UIKit

extension OfflineDownloads.Platform {
    static var phone: Self {
        let isActive = { UIApplication.shared.applicationState == .active }
        return Self(windowCount: 15, isFullSpeed: isActive, isInFront: isActive)
    }
}
