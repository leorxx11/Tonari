import AppKit
import SwiftUI
import TonariCore

/// Recording a diagnostic log and saving it, and the crash reports the
/// system handed over.
struct DiagnosticSections: View {
    @Environment(AppModel.self) private var model
    private let log = DiagnosticLog.shared
    @State private var active = false
    @State private var session = ""
    @State private var content = ""
    @State private var reports: [CrashReports.Report] = []

    var body: some View {
        Section("诊断日志") {
            LabeledContent {
                if active {
                    Button("停止采集") { update(log.stopSession) }
                } else {
                    if !session.isEmpty { Button("继续采集") { update(log.resumeSession) } }
                    Button("开始新会话") { update(log.startSession) }
                }
            } label: {
                Text(active ? "正在采集" : "未采集")
                if !session.isEmpty { Text(verbatim: session) }
            }
            if !content.isEmpty {
                LabeledContent("日志 \(Formatting.bytes(content.utf8.count))") {
                    Button("清空") { update(log.clear) }
                    Button("导出…", action: export)
                }
            }
        }
        .onAppear(perform: refresh)
        if !reports.isEmpty {
            Section("崩溃报告") {
                ForEach(reports) { report in
                    LabeledContent {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([report.url]) }
                        Button("删除") {
                            try! CrashReports.shared.delete(report)
                            refresh()
                        }
                    } label: {
                        Text(report.kind == .crash ? "崩溃" : "卡住")
                        Text(report.receivedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
        }
    }

    private func update(_ change: () -> Void) {
        change()
        refresh()
    }

    private func refresh() {
        active = log.enabled
        session = log.session
        content = log.read()
        reports = try! CrashReports.shared.all()
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tonari-\(session).txt"
        guard panel.runModal() == .OK else { return }
        do {
            try log.read().write(to: panel.url!, atomically: true, encoding: .utf8)
        } catch {
            model.notices.show(error.localizedDescription, .failure)
        }
    }
}
