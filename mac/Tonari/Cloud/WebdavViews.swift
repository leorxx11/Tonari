import SwiftUI
import TonariCore

/// What the server form edits; nil adds a new server.
struct WebdavForm: Identifiable {
    let server: WebdavServer?

    var id: String { server?.id ?? "" }
}

/// Adds a server or edits one; an empty password field keeps the stored
/// password. 测试连接 lists the base path with what is typed.
struct WebdavFormSheet: View {
    let server: WebdavServer?

    @Environment(\.appDatabase) private var database
    @Environment(MainWindow.self) private var window
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var scheme: String
    @State private var host: String
    @State private var port: String
    @State private var basePath: String
    @State private var username: String
    @State private var password = ""
    @State private var hasStoredPassword = false
    @State private var testing = false
    @State private var testResult: Result<Void, any Error>?

    init(server: WebdavServer?) {
        self.server = server
        _name = State(initialValue: server?.name ?? "")
        _scheme = State(initialValue: server?.scheme ?? "https")
        _host = State(initialValue: server?.host ?? "")
        _port = State(initialValue: server?.port.map(String.init) ?? "")
        _basePath = State(initialValue: server?.basePath ?? "")
        _username = State(initialValue: server?.username ?? "")
    }

    /// What the fields describe, or nil while they can't make an address.
    private var draft: WebdavServer? {
        let port = port.trimmed
        guard !host.trimmed.isEmpty, port.isEmpty || UInt16(port) != nil else { return nil }
        var draft = server ?? WebdavServer(name: "", scheme: "", host: "", port: nil, basePath: nil, username: nil)
        draft.name = name.trimmed
        draft.scheme = scheme
        draft.host = host.trimmed
        draft.port = Int(port)
        draft.basePath = basePath.trimmed.isEmpty ? nil : basePath.trimmed
        draft.username = username.trimmed.isEmpty ? nil : username.trimmed
        return URL(string: draft.origin + "/")?.host() == nil ? nil : draft
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(server == nil ? "添加 WebDAV 服务器" : "编辑服务器").font(.headline).padding(.top, 18)
            Form {
                Section {
                    TextField("名称", text: $name, prompt: Text("例如 家里的 NAS"))
                    Picker("协议", selection: $scheme) {
                        Text("HTTPS").tag("https")
                        Text("HTTP").tag("http")
                    }
                    TextField("主机", text: $host, prompt: Text(verbatim: "192.168.1.10 或 dav.example.com"))
                    TextField("端口", text: $port, prompt: Text(verbatim: scheme == "https" ? "443" : "80"))
                    TextField("路径", text: $basePath, prompt: Text("可选，如 /dav"))
                }
                Section {
                    TextField("用户名", text: $username, prompt: Text("可选"))
                    SecureField("密码", text: $password, prompt: Text(hasStoredPassword ? "留空保留原密码" : "可选"))
                }
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("测试连接") { Task { await test() } }.disabled(testing || draft == nil)
                if testing {
                    ProgressView().controlSize(.small)
                } else {
                    switch testResult {
                    case .success: Text("连接成功").foregroundStyle(.secondary)
                    case .failure(let error): Text(error.localizedDescription).foregroundStyle(.red).lineLimit(2)
                    case nil: EmptyView()
                    }
                }
                Spacer(minLength: 0)
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(server == nil ? "添加" : "保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == nil || name.trimmed.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 460)
        .onChange(of: [scheme, host, port, basePath, username, password]) { testResult = nil }
        .task {
            if let server { hasStoredPassword = try! WebdavServers.password(server.id) != nil }
        }
    }

    /// Tries the typed password, else the stored one.
    private func test() async {
        testing = true
        testResult = nil
        let stored = try! server.flatMap { try WebdavServers.password($0.id) }
        do {
            try await WebdavClient(server: draft!, password: password.isEmpty ? stored : password).check()
            testResult = .success(())
        } catch {
            testResult = .failure(error)
        }
        testing = false
    }

    private func save() {
        try! database.saveWebdavServer(draft!, password: password.isEmpty ? nil : password)
        // Its folders may be elsewhere now.
        window.forget(.server(draft!.id))
        dismiss()
    }
}

extension View {
    /// Confirms deleting a server, saying how many works and videos go with it.
    func confirmingDeletion(of server: Binding<WebdavServer?>, onDelete: @escaping (WebdavServer) -> Void) -> some View {
        modifier(WebdavServerDeletion(server: server, onDelete: onDelete))
    }
}

private struct WebdavServerDeletion: ViewModifier {
    @Binding var server: WebdavServer?
    /// Runs before the server goes, to leave its pages.
    let onDelete: (WebdavServer) -> Void

    @Environment(\.appDatabase) private var database

    func body(content: Content) -> some View {
        content.alert(
            "删除「\(server?.name ?? "")」？",
            isPresented: Binding(get: { server != nil }, set: { if !$0 { server = nil } }), presenting: server
        ) { server in
            Button("删除", role: .destructive) {
                onDelete(server)
                try! database.deleteWebdavServer(server.id)
                BrowseLocation.forget(server.id)
                Task { await WorkImages.prune(database) }
            }
            Button("取消", role: .cancel) {}
        } message: { server in
            let (works, videos) = try! database.reader.read { try WebdavServers.dependents(of: server.id, $0) }
            let taken = [
                works > 0 ? "从它导入的 \(works) 个作品（含播放记录、收藏）" : nil, videos > 0 ? "视频库里的 \(videos) 个视频" : nil,
            ].compactMap(\.self)
            Text(taken.isEmpty ? "服务器上的文件不受影响。" : "\(taken.joined(separator: "、"))会一起移除，不可恢复。服务器上的文件不受影响。")
        }
    }
}
