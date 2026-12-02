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

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.browsePath) {
            List {
                Section("位置") {
                    Button { model.openP115() } label: {
                        FileRow(
                            icon: "icloud.fill", tint: .blue, title: P115Client.sourceName,
                            detail: accountDetail(p115, at: p115Location, signIn: "点击扫码登录")
                        ) {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .logoutActions(.p115, when: p115 == .loggedIn) { loggingOut = $0 }
                    Button { model.openGDrive() } label: {
                        FileRow(
                            icon: "cloud.fill", tint: .green, title: GDriveClient.sourceName,
                            detail: accountDetail(gdrive, at: gdriveLocation, signIn: "点击登录")
                        ) {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .logoutActions(.gdrive, when: gdrive == .loggedIn) { loggingOut = $0 }
                    Button { model.openBaidu() } label: {
                        FileRow(
                            icon: "externaldrive.fill.badge.icloud", tint: .indigo, title: BaiduClient.sourceName,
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
                    Button { pickingFolder = true } label: {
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
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                Task { await model.importLocalFolder(url, database: database, enrichment: enrichment) }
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
    @State private var state = RemoteLoginState.loggedOut
    @State private var loggingOut: RemoteAccount?

    var body: some View {
        List {
            Section {
                LabeledContent("状态", value: state.label)
                if case .unreadable(let error) = state {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                if state == .loggedIn {
                    Button("退出 115 登录", role: .destructive) { loggingOut = .p115 }
                } else {
                    NavigationLink("登录 115", value: Route.p115Login)
                }
            }
        }
        .navigationTitle(P115Client.sourceName)
        .navigationBarTitleDisplayMode(.inline)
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
