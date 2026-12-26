import SwiftUI
import TonariCore

enum SidebarItem: Hashable {
    case home
    case discover(Catalog)
    case works(Catalog)
    case videos, favorites, downloads
    case categories(Catalog)
    case history, stats
    case collection(String)
    case p115, baidu
    case webdav(String)

    var title: String {
        switch self {
        case .home: "首页"
        case .discover(let catalog), .works(let catalog): catalog.label
        case .videos: "视频"
        case .favorites: "收藏"
        case .downloads: "已下载"
        case .categories(.dlsite): "声优"
        case .categories(.fanza): "女优"
        case .history: "播放历史"
        case .stats: "播放统计"
        case .collection: "分组"
        case .webdav: "WebDAV"
        case .p115: P115Client.sourceName
        case .baidu: BaiduClient.sourceName
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .discover(.dlsite), .works(.dlsite): "headphones"
        case .discover(.fanza), .works(.fanza): "film.stack"
        case .videos: "film"
        case .favorites: "heart"
        case .downloads: "arrow.down.circle"
        case .categories(.dlsite): "music.mic"
        case .categories(.fanza): "person.crop.circle"
        case .history: "clock.arrow.circlepath"
        case .stats: "chart.bar.xaxis"
        case .collection: "square.stack"
        case .p115, .baidu: "cloud"
        case .webdav: "server.rack"
        }
    }
}

struct Sidebar: View {
    @Binding var selection: SidebarItem?

    @Environment(\.appDatabase) private var database
    @State private var collections: [LibraryCollection] = []
    @State private var servers: [WebdavServer] = []
    @AppStorage(CollectionSort.preferenceKey) private var sort = CollectionSort.createdAt

    var body: some View {
        List(selection: $selection) {
            row(.home)
            Section("发现") {
                row(.discover(.dlsite))
                row(.discover(.fanza))
            }
            Section("资料库") {
                row(.works(.dlsite))
                row(.works(.fanza))
                row(.videos)
                row(.favorites)
                row(.downloads)
                row(.categories(.dlsite))
                row(.categories(.fanza))
                row(.history)
                row(.stats)
            }
            if !collections.isEmpty {
                Section("分组") {
                    ForEach(collections) { row(.collection($0.id), title: $0.name) }
                }
            }
            Section("网盘") {
                row(.p115)
                row(.baidu)
                ForEach(servers) { row(.webdav($0.id), title: $0.name) }
            }
        }
        .task(id: sort) {
            await database.observe(CollectionQueries.summaries) { collections = sort.sorted($0).map(\.collection) }
        }
        .task { await database.observe(WebdavServers.all) { servers = $0 } }
    }

    private func row(_ item: SidebarItem, title: String? = nil) -> some View {
        Label(title ?? item.title, systemImage: item.systemImage).listItemTint(.monochrome).tag(item)
    }
}
