import SwiftUI
import TonariCore

/// Places to browse, after the Files app's locations: 115, Google Drive,
/// Baidu and each WebDAV server, where each was left, and a local folder
/// picked through Files to import. Swiping left on a signed-in account, or
/// long-pressing it, signs out.
struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.appDatabase) private var database
    @State private var p115 = RemoteLoginState.loggedOut
    @State private var p115Location: [RemoteEntry] = []
    @State private var gdrive = RemoteLoginState.loggedOut
    @State private var gdriveLocation: [RemoteEntry] = []
    @State private var baidu = RemoteLoginState.loggedOut
    @State private var baiduLocation: [RemoteEntry] = []
    @State private var loggingOut: RemoteAccount?
    @State private var servers: [WebdavServer] = []
    @State private var serverStacks: [String: [RemoteEntry]] = [:]
    @State private var pickingFolder = false
    /// One importer serves both kinds: SwiftUI honors only one per view.
    @State private var importingVideos = false
    @State private var importCatalog = Catalog.dlsite

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.browsePath) {
            List {
                Section("位置") {
                    Button { model.openP115() } label: {
                        FileRow(
                            logo: RemoteAccount.p115.logo, title: P115Client.sourceName,
                            detail: accountDetail(p115, at: p115Location, signIn: "点击扫码登录")
                        ) {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .logoutActions(.p115, when: p115 == .loggedIn) { loggingOut = $0 }
                    Button { model.openGDrive() } label: {
                        FileRow(
                            logo: RemoteAccount.gdrive.logo, title: GDriveClient.sourceName,
                            detail: accountDetail(gdrive, at: gdriveLocation, signIn: "点击登录")
                        ) {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .logoutActions(.gdrive, when: gdrive == .loggedIn) { loggingOut = $0 }
                    Button { model.openBaidu() } label: {
                        FileRow(
                            logo: RemoteAccount.baidu.logo, title: BaiduClient.sourceName,
                            detail: accountDetail(baidu, at: baiduLocation, signIn: "点击登录")
                        ) {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .logoutActions(.baidu, when: baidu == .loggedIn) { loggingOut = $0 }
                    ForEach(servers) { server in
                        Button { model.openWebdav(server) } label: {
                            FileRow(icon: "externaldrive.connected.to.line.below.fill", tint: .gray, title: server.name, detail: detail(server)) {
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                        .contextMenu {
                            Button("编辑服务器", systemImage: "pencil") { model.browsePath.append(Route.webdavServer(server.id)) }
                        }
                    }
                    LocalImportMenu { catalog in
                        importCatalog = catalog
                        importingVideos = false
                        pickingFolder = true
                    } pickVideos: {
                        importingVideos = true
                        pickingFolder = true
                    } label: {
                        FileRow(icon: "iphone", tint: .gray, title: "本机文件夹", detail: "从「文件」App 选取并导入")
                    }
                    .tint(.primary)
                    .disabled(model.tasks.isBusy)
                }
            }
            .navigationTitle("浏览")
            .toolbar {
                NavigationLink(value: Route.webdavServer(nil)) { Label("添加 WebDAV 服务器", systemImage: "plus") }
            }
            .logoutConfirmation($loggingOut) { loadAccounts() }
            .appDestinations()
            .safeAreaInset(edge: .bottom) { TaskBanner() }
            .fileImporter(
                isPresented: $pickingFolder,
                allowedContentTypes: importingVideos ? LocalVideoImport.contentTypes : [.folder],
                allowsMultipleSelection: importingVideos
            ) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                if importingVideos {
                    Task { await model.importVideos(urls, database: database) }
                } else {
                    Task { await model.importLocalFolder(urls[0], catalog: importCatalog, database: database, enrichment: enrichment) }
                }
            }
            .onAppear {
                loadAccounts()
                loadServerLocations()
            }
            .task {
                await database.observe(WebdavServers.all) {
                    servers = $0
                    loadServerLocations()
                }
            }
        }
    }

    private func loadAccounts() {
        p115 = P115Client.shared.loginState
        p115Location = BrowseLocation.load(P115Client.sourceId) ?? []
        gdrive = GDriveClient.shared.loginState
        gdriveLocation = BrowseLocation.load(GDriveClient.sourceId) ?? []
        baidu = BaiduClient.shared.loginState
        baiduLocation = BrowseLocation.load(BaiduClient.sourceId) ?? []
    }

    private func loadServerLocations() {
        serverStacks = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, BrowseLocation.stack($0.root)) })
    }

    private func detail(_ server: WebdavServer) -> String {
        let names = serverStacks[server.id]!.dropFirst().map(\.name)
        return names.isEmpty ? server.address : "上次在 \(names.joined(separator: " / "))"
    }

    private func accountDetail(_ state: RemoteLoginState, at location: [RemoteEntry], signIn: String) -> String {
        guard state == .loggedIn else { return "\(state.label) · \(signIn)" }
        let names = location.dropFirst().map(\.name)
        return names.isEmpty ? state.label : "\(state.label) · 上次在 \(names.joined(separator: " / "))"
    }
}

/// Reached from settings, whose stack navigates by value like every other.
struct P115SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var state = RemoteLoginState.loggedOut
    @State private var loggingOut: RemoteAccount?

    var body: some View {
        AccountPage(
            title: P115Client.sourceName, logo: RemoteAccount.p115.logo, signedIn: state == .loggedIn, hasStorage: false,
            purpose: "登录后可以浏览、导入和播放 115 网盘里的作品。",
            signedOutNote: state.failure,
            profile: nil,
            logout: { loggingOut = .p115 }
        ) {
            Button("扫码登录") { model.push(.p115Login) }
        }
        .onAppear {
            state = P115Client.shared.loginState
        }
        .logoutConfirmation($loggingOut) {
            state = P115Client.shared.loginState
        }
    }
}

extension RemoteLoginState {
    var label: String {
        switch self {
        case .loggedIn: "已登录"
        case .loggedOut: "未登录"
        case .unreadable: "读取失败"
        }
    }

    /// Why the saved login couldn't be read, for the signed-out page.
    var failure: String? {
        guard case .unreadable(let error) = self else { return nil }
        return "读取本机保存的登录信息失败：\(error)"
    }
}

private extension View {
    func logoutActions(_ account: RemoteAccount, when signedIn: Bool, _ logout: @escaping (RemoteAccount) -> Void) -> some View {
        swipeActions {
            if signedIn {
                Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right") { logout(account) }
                    .tint(.red)
            }
        }
        .contextMenu {
            if signedIn {
                Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { logout(account) }
            }
        }
    }
}
