import SwiftUI
import TonariCore

/// The LLM services translation can use; the starred one is what a work
/// page's 翻译为中文 calls.
struct TranslationSettings: View {
    private struct EditorTarget: Identifiable {
        let provider: LlmProvider?
        var id: String { provider?.id ?? "" }
    }

    @Environment(\.appDatabase) private var database
    @State private var providers: [LlmProvider] = []
    @State private var editing: EditorTarget?
    @State private var deleting: LlmProvider?

    var body: some View {
        Form {
            Section {
                ForEach(providers) { provider in
                    LabeledContent {
                        Button("编辑…") { editing = EditorTarget(provider: provider) }
                        Button("删除…") { deleting = provider }
                    } label: {
                        HStack(spacing: 10) {
                            Button(provider.isDefault ? "默认服务" : "设为默认", systemImage: provider.isDefault ? "star.fill" : "star") {
                                try! database.setDefaultProvider(provider.id)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(provider.isDefault ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
                            .help(provider.isDefault ? "默认服务" : "设为默认")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.name)
                                Text(verbatim: "\(provider.model) · \(provider.baseUrl)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
                Button("添加服务…") { editing = EditorTarget(provider: nil) }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { LlmProviderSheet(provider: $0.provider) }
        .alert(
            "删除「\(deleting?.name ?? "")」？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { provider in
            Button("删除", role: .destructive) { try! database.deleteProvider(provider.id) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已有的译文不受影响。")
        }
        .task {
            await database.observe(LlmProviders.all) { providers = $0 }
        }
    }
}

/// Adds a service (templates fill the address and model) or edits one; an
/// empty key field keeps the stored key.
private struct LlmProviderSheet: View {
    let provider: LlmProvider?

    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var baseUrl: String
    @State private var model: String
    @State private var systemPrompt: String
    @State private var apiKey = ""
    @State private var testing = false
    @State private var testResult: Result<Void, any Error>?

    init(provider: LlmProvider?) {
        self.provider = provider
        _name = State(initialValue: provider?.name ?? "")
        _baseUrl = State(initialValue: provider?.baseUrl ?? "")
        _model = State(initialValue: provider?.model ?? "")
        _systemPrompt = State(initialValue: provider?.systemPrompt ?? "")
    }

    private var isValid: Bool {
        [name, baseUrl, model].allSatisfy { !$0.trimmed.isEmpty } && (provider != nil || !apiKey.trimmed.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(provider == nil ? "添加翻译服务" : "编辑翻译服务").font(.headline).padding(.top, 18)
            Form {
                if provider == nil {
                    LabeledContent("快速模板") {
                        ForEach(LlmProviders.templates, id: \.self) { template in
                            Button(template.name) {
                                if name.isEmpty { name = template.name }
                                baseUrl = template.baseUrl
                                model = template.model
                            }
                        }
                    }
                }
                Section {
                    TextField("名称", text: $name, prompt: Text("例如 DeepSeek 主力"))
                    TextField("Base URL", text: $baseUrl, prompt: Text(verbatim: "https://api.example.com/v1"))
                    TextField("Model", text: $model, prompt: Text(verbatim: "deepseek-chat"))
                    SecureField("API Key", text: $apiKey, prompt: Text(provider == nil ? "必填" : "留空保留原 Key"))
                }
                Section("附加提示词（可选）") {
                    TextField("附加提示词", text: $systemPrompt, prompt: Text("追加在内置提示词之后，如术语表、风格偏好"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(3...8)
                }
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("测试连接") { Task { await test() } }
                    .disabled(testing || baseUrl.trimmed.isEmpty || model.trimmed.isEmpty)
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
                Button(provider == nil ? "添加" : "保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 480)
        .onChange(of: [baseUrl, model, apiKey]) { testResult = nil }
    }

    /// Tries the typed key, else the stored one.
    private func test() async {
        testing = true
        testResult = nil
        let key = apiKey.trimmed.isEmpty ? provider.flatMap { try! LlmProviders.apiKey($0.id) } ?? "" : apiKey.trimmed
        let service = TranslationService(.init(baseUrl: baseUrl.trimmed, model: model.trimmed, apiKey: key, systemPrompt: nil))
        do {
            try await service.testConnection()
            testResult = .success(())
        } catch {
            testResult = .failure(error)
        }
        testing = false
    }

    private func save() {
        let prompt = systemPrompt.trimmed.isEmpty ? nil : systemPrompt.trimmed
        if let provider {
            try! database.updateProvider(
                provider.id, name: name.trimmed, baseUrl: baseUrl.trimmed, model: model.trimmed,
                systemPrompt: prompt, apiKey: apiKey.trimmed.isEmpty ? nil : apiKey.trimmed
            )
        } else {
            try! database.addProvider(name: name.trimmed, baseUrl: baseUrl.trimmed, model: model.trimmed, systemPrompt: prompt, apiKey: apiKey.trimmed)
        }
        dismiss()
    }
}
