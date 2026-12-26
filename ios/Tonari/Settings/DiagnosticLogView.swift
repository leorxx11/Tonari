import SwiftUI
import TonariCore

struct DiagnosticLogView: View {
    @Environment(\.scenePhase) private var scenePhase
    private let log = DiagnosticLog.shared
    @State private var active = false
    @State private var session = ""
    @State private var exportURL: URL?
    @State private var size = 0
    @State private var reports: [CrashReports.Report] = []

    var body: some View {
        List {
            if !reports.isEmpty {
                Section("崩溃报告") {
                    ForEach(reports) { report in
                        ShareLink(item: report.url) {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(report.kind == .crash ? "崩溃" : "卡住")
                                    Text(report.receivedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: report.kind == .crash ? "exclamationmark.octagon" : "hourglass")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { try! CrashReports.shared.delete(reports[index]) }
                        reports = try! CrashReports.shared.all()
                    }
                }
            }

            Section {
                if active {
                    row("停止采集", "stop.circle", subtitle: "会话 \(session)") {
                        log.stopSession()
                        refresh()
                    }
                } else {
                    if !session.isEmpty {
                        row("继续采集", "play.circle", subtitle: "沿用会话 \(session)，不清空日志") {
                            log.resumeSession()
                            refresh()
                        }
                    }
                    row("开始新会话", "arrow.counterclockwise", subtitle: "清空旧日志并开始新的诊断会话") {
                        log.startSession()
                        refresh()
                    }
                }
            }

            Section {
                if let exportURL {
                    ShareLink(item: exportURL, subject: Text("诊断日志")) {
                        LabeledContent {
                            Text(Formatting.bytes(size))
                        } label: {
                            Label("导出 txt", systemImage: "square.and.arrow.up")
                        }
                    }
                } else {
                    Label("导出 txt", systemImage: "square.and.arrow.up").foregroundStyle(.secondary)
                }
                row("清空", "trash") {
                    log.clear()
                    refresh()
                }
                .disabled(exportURL == nil)
            }
        }
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) {
            if scenePhase == .active { refresh() }
        }
    }

    private func row(_ title: String, _ icon: String, subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                VStack(alignment: .leading) {
                    Text(title)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: icon)
            }
        }
    }

    private func refresh() {
        active = log.enabled
        session = log.session
        exportURL = try? log.exportTxt()
        size = (try? exportURL?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        reports = try! CrashReports.shared.all()
    }
}
