import AppKit

extension OfflineDownloads.Platform {
    /// One track at a time: a Mac's background session ignores the limit of
    /// one connection per host and would download the whole window at once.
    static var mac: Self {
        Self(windowCount: 1, isFullSpeed: { true }, isInFront: { NSApplication.shared.isActive })
    }
}
