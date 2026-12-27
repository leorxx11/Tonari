import AppKit
import SwiftUI
import TonariCore

/// Apple Music's download ring: progress in the seal's red on a faint track.
struct ProgressRing: View {
    let progress: Double
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.seal, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.2), value: progress)
    }
}

/// The same as a bar. The system's is an AppKit control that flickers when
/// its value changes many times a second.
private struct DownloadBar: View {
    let progress: Double

    var body: some View {
        Capsule().fill(.quaternary).frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(Color.seal).frame(width: proxy.size.width * progress)
                }
            }
    }
}

/// A track's mark in the track list: an arrow once downloaded, a ring while
/// it downloads, nothing otherwise.
struct TrackDownloadMark: View {
    let track: Track

    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        if let fraction = offline.fraction(of: track) {
            ProgressRing(progress: fraction)
        } else if offline.entry(track.workId) != nil, OfflineFiles.shared.localURL(for: track) != nil {
            Image(systemName: "arrow.down.circle").foregroundStyle(.secondary).help("已下载到本机")
        }
    }
}

/// Last of a work's buttons: keeps the folder shown on the Mac, then turns
/// into the App Store's ring, which fills up and pauses or resumes when
/// clicked, then offers to delete the download.
struct DownloadButton: View {
    let work: Work
    let folder: AudioFolder?

    @Environment(AppModel.self) private var model
    @Environment(OfflineDownloads.self) private var offline
    @State private var hovering = false

    var body: some View {
        Group {
            if let entry = offline.entry(work.productId) {
                if entry.status.isComplete { complete(entry) } else { unfinished(entry) }
            } else if offline.canKeep(work) {
                Button("下载到本机", systemImage: "arrow.down.to.line") {
                    offline.keep(work.productId, folder: folder!.path)
                    model.notices.downloadAdded(paused: offline.paused)
                }
                .labelStyle(.iconOnly)
                .help("下载到本机")
                .disabled(folder == nil)
            }
        }
        .buttonStyle(PillButtonStyle())
        .onHover { hovering = $0 }
    }

    private func unfinished(_ entry: OfflineQueries.Entry) -> some View {
        Button(action: offline.togglePaused) {
            ProgressRing(progress: offline.progress(of: entry), size: 30, lineWidth: 2.5)
                .overlay {
                    Image(systemName: offline.paused ? "arrow.down" : "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.seal)
                }
                .frame(width: 32, height: 32)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(offline.progressText(of: entry))
        .accessibilityLabel(offline.paused ? "继续下载" : "暂停下载")
    }

    private func complete(_ entry: OfflineQueries.Entry) -> some View {
        Button("删除下载", systemImage: hovering ? "trash" : "arrow.down.circle.fill") { model.droppingDownload = entry }
            .labelStyle(.iconOnly)
            .help("已下载到本机 · \(Formatting.bytes(entry.status.totalBytes))，点击删除")
    }
}

/// Starting, cancelling and deleting a download, in a work's menus.
struct DownloadMenuItems: View {
    let work: Work
    let hasTracks: Bool

    @Environment(AppModel.self) private var model
    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        if let entry = offline.entry(work.productId) {
            Button("\(entry.dropTitle)…", systemImage: "xmark.circle") { model.droppingDownload = entry }
        } else if hasTracks, offline.canKeep(work) {
            Button("下载到本机", systemImage: "arrow.down.circle") {
                offline.keep(work)
                model.notices.downloadAdded(paused: offline.paused)
            }
        }
    }
}

/// Every kept work, those still downloading first.
struct DownloadsView: View {
    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        let unfinished = offline.unfinished
        let complete = offline.entries.filter(\.status.isComplete)
        ScrollView {
            // Not lazy: a lazy stack keeps drawing a row's old content once it
            // moves from one group to the other.
            VStack(alignment: .leading, spacing: 0) {
                if !unfinished.isEmpty {
                    Text("正在下载").font(.title3.bold()).padding(.bottom, 8)
                    rows(unfinished).padding(.bottom, 24)
                }
                if !complete.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("已下载").font(.title3.bold())
                        Text("\(complete.count) 部 · \(Formatting.bytes(complete.reduce(0) { $0 + $1.status.totalBytes }))")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 8)
                    rows(complete)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if offline.entries.isEmpty {
                ContentUnavailableView("没有下载", systemImage: "arrow.down.circle", description: Text("115 作品可以在作品页下载到本机"))
            }
        }
        .navigationTitle("已下载")
        .toolbar {
            if !unfinished.isEmpty {
                Button(offline.paused ? "全部继续" : "全部暂停", action: offline.togglePaused)
            }
        }
    }

    private func rows(_ entries: [OfflineQueries.Entry]) -> some View {
        ForEach(entries) { DownloadRow(entry: $0) }
    }
}

private struct DownloadRow: View {
    let entry: OfflineQueries.Entry

    @Environment(AppModel.self) private var model
    @Environment(OfflineDownloads.self) private var offline

    var body: some View {
        let status = entry.status
        HStack(spacing: 14) {
            WorkArtwork(work: entry.work, shape: .landscape).frame(width: 64, height: 48).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.work.displayTitle).fontWeight(.medium)
                Text(status.isComplete ? "\(status.total) 首 · \(Formatting.bytes(status.totalBytes))" : offline.progressText(of: entry))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if !status.isComplete { DownloadBar(progress: offline.progress(of: entry)) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if !status.isComplete {
                Button("取消下载", systemImage: "xmark") { model.droppingDownload = entry }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("取消下载")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .listRow()
        .contentShape(.rect)
        .onTapGesture { model.push(.work(entry.id)) }
        .contextMenu {
            if status.downloaded > 0 {
                Button("在访达中显示", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([OfflineFiles.shared.root.appending(path: entry.id)])
                }
            }
            Button("\(entry.dropTitle)…", systemImage: "trash", role: .destructive) { model.droppingDownload = entry }
        }
    }
}

extension OfflineQueries.Entry {
    var dropTitle: String { status.isComplete ? "删除下载" : "取消下载" }
}
