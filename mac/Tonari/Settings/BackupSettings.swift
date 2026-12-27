import AppKit
import SwiftUI
import TonariCore

/// Restores a backup exported on the phone: copied here first, swapped in
/// when the app next opens.
struct BackupSettings: View {
    private enum Phase {
        case idle
        case staging(done: Int64, total: Int64)
        case staged
        case failed(String)
    }

    private struct Candidate {
        let url: URL
        let manifest: BackupManifest
    }

    @Environment(AppModel.self) private var model
    @State private var phase = Phase.idle
    @State private var picking = false
    @State private var confirming: Candidate?

    var body: some View {
        Form {
            Section {
                switch phase {
                case .idle:
                    pickRow
                case .staging(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1))) {
                        Text("正在复制备份")
                    } currentValueLabel: {
                        Text("\(done.formatted(.byteCount(style: .file))) / \(total.formatted(.byteCount(style: .file)))").monospacedDigit()
                    }
                case .staged:
                    LabeledContent {
                        Button("重新打开 Tonari", action: relaunch).buttonStyle(.borderedProminent)
                    } label: {
                        Label("备份已就绪", systemImage: "checkmark.circle")
                    }
                case .failed(let message):
                    pickRow
                    Text(message).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { inspect(url) }
        }
        .alert(
            "恢复这份备份？",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming
        ) { candidate in
            Button("恢复", role: .destructive) { stage(candidate.url) }
            Button("取消", role: .cancel) {}
        } message: { candidate in
            Text("备份时间：\(candidate.manifest.createdAt.prefix(16).replacingOccurrences(of: "T", with: " "))\nMac 上现有的资料库和设置会被覆盖，无法撤销。百度网盘要在这台 Mac 上重新登录。")
        }
    }

    private var pickRow: some View {
        LabeledContent("从手机备份恢复") {
            Button("选择备份文件夹…") { picking = true }.disabled(model.tasks.isBusy)
        }
    }

    private func inspect(_ url: URL) {
        do {
            confirming = Candidate(url: url, manifest: try BackupRestore.inspect(url))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func stage(_ url: URL) {
        phase = .staging(done: 0, total: 0)
        DiagnosticLog.shared.write("backup", "restore_stage_start", ["backup": url.lastPathComponent])
        Task {
            do {
                try await Self.copy(url) { done, total in phase = .staging(done: done, total: total) }
                DiagnosticLog.shared.write("backup", "restore_staged")
                phase = .staged
            } catch {
                DiagnosticLog.shared.write("backup", "restore_stage_failed", ["error": "\(error)"])
                phase = .failed(error.localizedDescription)
            }
        }
    }

    @concurrent
    private static func copy(_ url: URL, progress: @escaping @MainActor (Int64, Int64) -> Void) async throws {
        var reported = -1
        try BackupRestore.stage(url, into: .appData) { done, total in
            // Images are thousands of small files; report per percent.
            let percent = total == 0 ? 100 : Int(done * 100 / total)
            guard percent != reported else { return }
            reported = percent
            Task { @MainActor in progress(done, total) }
        }
    }

    /// The new copy must not open the library before this one has let go of it.
    private func relaunch() {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$1\"",
            "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath,
        ]
        try! process.run()
        NSApplication.shared.terminate(nil)
    }
}
