import Foundation

extension URL {
    /// Holds the database, images and offline copies. A Mac app outside the
    /// sandbox shares Documents and Caches with every other app, so there it
    /// keeps to folders of its own.
    public static var appData: URL {
        #if os(macOS)
        applicationSupportDirectory.appending(path: "Tonari")
        #else
        documentsDirectory
        #endif
    }

    public static var appCaches: URL {
        #if os(macOS)
        cachesDirectory.appending(path: "Tonari")
        #else
        cachesDirectory
        #endif
    }

    /// Emptied from the storage page, so on a Mac, where every app shares the
    /// temporary folder, it's one of our own.
    public static var appTemporary: URL {
        #if os(macOS)
        temporaryDirectory.appending(path: "Tonari")
        #else
        temporaryDirectory
        #endif
    }
}
