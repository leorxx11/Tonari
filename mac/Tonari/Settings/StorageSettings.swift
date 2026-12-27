import SwiftUI
import TonariCore

/// What Tonari keeps on disk: caches it can fetch again, each with its
/// button, then what is only shown.
struct StorageSettings: View {
    @Environment(MainWindow.self) private var window
    @Environment(AppModel.self) private var model
    @Environment(OfflineDownloads.self) private var offline
    @Environment(\.openWindow) private var openWindow
    @State private var usage = StorageUsage()
    @State private var confirmingAll = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Tonari 占用", value: size(usage.total))
            }
            Section("缓存") {
                ForEach(StorageArea.allCases) { area in
                    LabeledContent {
                        Text(size(usage.areas[area])).monospacedDigit()
                        Button("清理") { Task { await usage.clear([area]) } }.disabled((usage.areas[area] ?? 0) == 0)
                    } label: {
                        Text(area.title).help(area.detail)
                    }
                }
                HStack {
                    Spacer()
                    Button("清理全部缓存…") { confirmingAll = true }.disabled((usage.clearable ?? 0) == 0)
                }
            }
            Section("内容") {
                LabeledContent("已下载的作品") {
                    Text(size(usage.offline)).monospacedDigit()
                    Button("查看") {
                        window.open(.downloads, in: model)
                        openWindow(id: "main")
                    }
                }
                ForEach(KeptStorage.allCases) { kept in
                    LabeledContent(kept.title, value: size(usage.kept[kept]))
                }
            }
        }
        .formStyle(.grouped)
        .task(id: offline.entries.map(\.status.downloaded)) { await usage.measure() }
        .alert("清理全部缓存？", isPresented: $confirmingAll) {
            Button("清理 \(size(usage.clearable))", role: .destructive) {
                Task { await usage.clear(StorageArea.allCases) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已下载的作品、封面、样图、导入的视频和资料库数据不受影响。")
        }
    }

    private func size(_ bytes: Int?) -> String {
        bytes.map(Formatting.bytes) ?? "计算中…"
    }
}
