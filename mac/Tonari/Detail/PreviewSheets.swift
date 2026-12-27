import QuickLook
import SwiftUI
import TonariCore

/// What a subtitle preview shows: a track's matched subtitle from the
/// database, or a subtitle file no track claimed, parsed when opened.
enum SubtitlePreviewSource: Identifiable {
    case track(Track)
    case file(PreviewFile)

    var id: String {
        switch self {
        case .track(let track): "track:\(track.id)"
        case .file(let file): "file:\(file.id)"
        }
    }
}

/// A subtitle's lines. While its track plays the current line stands out and
/// clicking a line jumps there.
struct SubtitlePreviewSheet: View {
    let source: SubtitlePreviewSource

    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @State private var subtitle: Subtitle?
    @State private var fileLines: [Subtitle.Line] = []
    @State private var failure: String?

    /// Start time and text per line, the offset already applied.
    private var lines: [(startMs: Int, text: String)] {
        guard let subtitle else { return fileLines.map { ($0.startMs, $0.text) } }
        return subtitle.originalLinesJson.indices.map { (subtitle.positionMs(ofLine: $0), subtitle.originalLinesJson[$0].text) }
    }

    private var isPlayingTrack: Bool {
        if case .track(let track) = source { player.currentTrack?.id == track.id } else { false }
    }

    var body: some View {
        PreviewSheet(title: title) {
            if let failure {
                ContentUnavailableView("无法打开字幕", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                lineList
            }
        } footer: {
            if let subtitle { SubtitleOffsetStepper(subtitle: subtitle) }
        }
        .task { await load() }
    }

    private var title: String {
        switch source {
        case .track(let track): track.titleZh ?? track.title
        case .file(let file): file.name
        }
    }

    private var lineList: some View {
        let current = isPlayingTrack ? subtitle?.lineIndex(at: player.positionMs) : nil
        return ScrollViewReader { proxy in
            List(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Formatting.trackTime(ms: line.startMs))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                    Text(line.text).fontWeight(index == current ? .semibold : .regular)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
                .onTapGesture {
                    if isPlayingTrack { player.seek(to: line.startMs) }
                }
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
    }

    private func load() async {
        switch source {
        case .track(let track):
            await database.observe({ db in try Subtitle.fetchOne(db, key: track.id) }) { subtitle = $0 }
        case .file(let file):
            do {
                let text = TextDecoding.decode(try await file.data(database))
                fileLines = SubtitleParser.parse(text, format: (file.name as NSString).pathExtension)
            } catch {
                DiagnosticLog.shared.write("files", "subtitle_preview_failed", ["file": file.name, "error": "\(error)"])
                failure = error.localizedDescription
            }
        }
    }
}

/// Moves a subtitle earlier or later a tenth of a second at a time.
struct SubtitleOffsetStepper: View {
    let subtitle: Subtitle

    @Environment(\.appDatabase) private var database

    var body: some View {
        let store = PlaybackStore(database: database)
        Stepper("字幕时间 \(Formatting.offset(ms: subtitle.timeOffsetMs))") {
            try! store.shiftSubtitle(of: subtitle.trackId, byMs: 100)
        } onDecrement: {
            try! store.shiftSubtitle(of: subtitle.trackId, byMs: -100)
        }
        .monospacedDigit()
        if subtitle.timeOffsetMs != 0 {
            Button("重置") { try! store.resetSubtitleOffset(of: subtitle.trackId) }
        }
    }
}

struct TextPreviewSheet: View {
    let file: PreviewFile

    @Environment(\.appDatabase) private var database
    @State private var text: String?
    @State private var failure: String?

    var body: some View {
        PreviewSheet(title: file.name) {
            if let text {
                ReadOnlyTextView(text: text)
            } else if let failure {
                ContentUnavailableView("无法打开文件", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                Color.clear
            }
        } footer: {}
        .task {
            do {
                text = TextDecoding.decode(try await file.data(database))
            } catch {
                DiagnosticLog.shared.write("files", "text_preview_failed", ["file": file.name, "error": "\(error)"])
                failure = error.localizedDescription
            }
        }
    }
}

extension View {
    /// Opens a document in Quick Look, fetching one on a cloud source first.
    func documentPreview(_ file: Binding<PreviewFile?>) -> some View {
        modifier(DocumentPreview(file: file))
    }
}

private struct DocumentPreview: ViewModifier {
    @Binding var file: PreviewFile?

    @Environment(\.appDatabase) private var database
    @State private var url: URL?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .overlay {
                if file != nil && url == nil && failure == nil {
                    ProgressView("正在打开…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .task(id: file) {
                guard let file else { return }
                if case .work(let local, let source) = file, source?.isRemote != true {
                    url = URL(filePath: local.filePath)
                    return
                }
                do {
                    url = try await file.temporaryCopy(database)
                } catch {
                    DiagnosticLog.shared.write("files", "document_preview_failed", ["file": file.name, "error": "\(error)"])
                    failure = error.localizedDescription
                }
            }
            .quickLookPreview($url)
            .onChange(of: url) { old, new in
                if old != nil && new == nil { file = nil }
            }
            .alert("无法打开文件", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil; file = nil }), presenting: failure) { _ in
            } message: { Text($0) }
    }
}

private struct PreviewSheet<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).lineLimit(1).padding(14)
            Divider()
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                footer()
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 560, height: 520)
        .onExitCommand { dismiss() }
    }
}
