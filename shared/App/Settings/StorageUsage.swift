import Foundation
import Observation
import TonariCore

/// Caches Tonari can fetch or make again, cleared from the storage page.
enum StorageArea: CaseIterable, Identifiable {
    case descriptionImages, online, p115Files, temporary

    var id: Self { self }

    var title: String {
        switch self {
        case .p115Files: "115 文件预览"
        case .descriptionImages: "DLsite 简介图片"
        case .online: "在线缓存"
        case .temporary: "临时文件"
        }
    }

    var detail: String {
        switch self {
        case .p115Files: "资源页打开过的图片、文本和字幕"
        case .descriptionImages: "清理后可在作品页一键下载回来"
        case .online: "发现页列表和图片、看过的在线作品和试听"
        case .temporary: "导出诊断日志、备份时生成"
        }
    }

    nonisolated var files: [URL] {
        let manager = FileManager.default
        switch self {
        case .p115Files:
            return [PreviewFile.p115Cache].filter { manager.fileExists(atPath: $0.path) }
        case .descriptionImages:
            return StorageUsage.workImages().filter { $0.lastPathComponent.hasPrefix("desc") }
        case .online:
            return [OnlineWorkCache.directory, DiscoverStore.file, FanzaDiscoverStore.file].filter { manager.fileExists(atPath: $0.path) }
        case .temporary:
            return (try? manager.contentsOfDirectory(at: URL.appTemporary, includingPropertiesForKeys: nil)) ?? []
        }
    }
}

/// Shown for its size alone: covers and sample images, which the library and
/// detail pages have nothing to fall back on without, and imported videos.
enum KeptStorage: CaseIterable, Identifiable {
    case dlsiteImages, fanzaImages, videos

    var id: Self { self }

    var title: String {
        switch self {
        case .dlsiteImages: "DLsite 图片"
        case .fanzaImages: "FANZA 图片"
        case .videos: "导入的视频"
        }
    }

    nonisolated var files: [URL] {
        switch self {
        case .dlsiteImages: StorageUsage.workImages(.dlsite).filter { !$0.lastPathComponent.hasPrefix("desc") }
        case .fanzaImages: StorageUsage.workImages(.fanza)
        case .videos: [URL.appData.appending(path: "videos")]
        }
    }
}

/// What Tonari keeps on disk, measured part by part.
@Observable
final class StorageUsage {
    private(set) var areas: [StorageArea: Int] = [:]
    private(set) var kept: [KeptStorage: Int] = [:]
    private(set) var offline: Int?

    /// Nil until everything it adds up has been measured.
    var clearable: Int? {
        areas.count == StorageArea.allCases.count ? areas.values.reduce(0, +) : nil
    }

    var total: Int? {
        guard let clearable, let offline, kept.count == KeptStorage.allCases.count else { return nil }
        return clearable + offline + kept.values.reduce(0, +)
    }

    func measure() async {
        offline = await Self.size(of: [OfflineFiles.shared.root])
        for area in StorageArea.allCases {
            areas[area] = await Self.size(of: area.files) + (area == .online ? URLCache.shared.currentDiskUsage : 0)
        }
        for part in KeptStorage.allCases {
            kept[part] = await Self.size(of: part.files)
        }
    }

    func clear(_ cleared: [StorageArea]) async {
        for area in cleared {
            await Self.remove(area.files)
            if area == .online {
                URLCache.shared.removeAllCachedResponses()
                RemoteImages.memory.removeAllObjects()
            }
            DiagnosticLog.shared.write("storage", "cleared", ["area": area.title, "bytes": areas[area] ?? 0])
        }
        await measure()
    }

    /// The image files of `catalog`'s works (nil: both).
    fileprivate nonisolated static func workImages(_ catalog: Catalog? = nil) -> [URL] {
        let manager = FileManager.default
        let images = URL.appData.appending(path: "images")
        let works = (try? manager.contentsOfDirectory(at: images, includingPropertiesForKeys: nil)) ?? []
        return works.filter { catalog == nil || Catalog.of($0.lastPathComponent) == catalog }
            .flatMap { (try? manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
    }

    @concurrent
    private static func size(of urls: @autoclosure @Sendable () -> [URL]) async -> Int {
        let manager = FileManager.default
        return urls().reduce(0) { total, url in
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return total }
            guard isDirectory.boolValue else { return total + fileSize(url) }
            let contents = manager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
            return total + contents.reduce(0) { $0 + fileSize($1) }
        }
    }

    private nonisolated static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    @concurrent
    private static func remove(_ urls: [URL]) async {
        for url in urls {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                DiagnosticLog.shared.write("storage", "remove_failed", ["file": url.lastPathComponent, "error": "\(error)"])
            }
        }
    }
}
