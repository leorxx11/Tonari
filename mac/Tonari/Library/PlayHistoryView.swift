import SwiftUI
import TonariCore

/// Works and cloud files played, newest first.
struct PlayHistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var player
    @Environment(\.appDatabase) private var database
    @State private var items: [RecentItem] = []
    @State private var loaded = false
    @State private var confirmingClear = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button { open(item) } label: { row(item, striped: index.isMultiple(of: 2)) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("从历史中删除", systemImage: "trash") {
                                try! PlaybackStore(database: database).removeHistory(item.id)
                            }
                        }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if loaded && items.isEmpty {
                ContentUnavailableView("还没有播放记录", systemImage: "clock.arrow.circlepath")
            }
        }
        .navigationTitle("播放历史")
        .toolbar {
            Button("清空历史", systemImage: "trash") { confirmingClear = true }
                .disabled(items.isEmpty)
        }
        .alert("清空播放历史？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) { try! PlaybackStore(database: database).clearHistory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作不可撤销。")
        }
        .task {
            await database.observe({ db in
                try RecentItem.fetch(limit: PlaybackStore.maxHistoryEntries, db).filter { $0.workId != nil || $0.entry.remoteFile != nil }
            }) {
                items = $0
                loaded = true
            }
        }
    }

    private func open(_ item: RecentItem) {
        if let workId = item.workId {
            model.push(.work(workId))
        } else {
            player.play(files: [item.entry.remoteFile!], at: 0, sourceName: item.entry.sourceName!)
        }
    }

    private func row(_ item: RecentItem, striped: Bool) -> some View {
        HStack(spacing: 12) {
            LocalImage(path: item.coverPath, seed: item.workId)
                .frame(width: 56, height: 42)
                .clipShape(.rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium)
                Text(item.workId == nil ? item.entry.sourceName! : item.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(item.entry.playedAt.formatted(.relative(presentation: .named))).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(striped ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
    }
}
