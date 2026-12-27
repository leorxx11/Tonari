import SwiftUI
import TonariCore

/// What Tonari keeps on disk, after the iPhone Storage page: caches it can
/// fetch again, cleared by swiping, the offline downloads, and what is only
/// shown: covers and sample images, which the library and detail pages have
/// nothing to fall back on without, and imported videos.
struct StorageView: View {
    @Environment(OfflineDownloads.self) private var offline
    @State private var usage = StorageUsage()
    @State private var confirmingAll = false

    var body: some View {
        List {
            Section { overview }
            Section {
                ForEach(StorageArea.allCases) { area in
                    HStack(spacing: 12) {
                        icon(area.systemImage, tint: area.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(area.title)
                            Text(area.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(usage.areas[area].map(Formatting.bytes) ?? "计算中…").foregroundStyle(.secondary)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if (usage.areas[area] ?? 0) > 0 {
                            Button("清理") { Task { await usage.clear([area]) } }.tint(.red)
                        }
                    }
                }
                NavigationLink(value: Route.offlineDownloads) {
                    HStack(spacing: 12) {
                        icon("arrow.down.circle", tint: .green)
                        Text("离线下载")
                        Spacer()
                        Text(usage.offline.map(Formatting.bytes) ?? "计算中…").foregroundStyle(.secondary)
                    }
                }
                ForEach(KeptStorage.allCases) { kept in
                    HStack(spacing: 12) {
                        icon(kept.systemImage, tint: kept.tint)
                        Text(kept.title)
                        Spacer()
                        Text(usage.kept[kept].map(Formatting.bytes) ?? "计算中…").foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("清理全部缓存 \(usage.clearable.map(Formatting.bytes) ?? "")", role: .destructive) { confirmingAll = true }
                    .frame(maxWidth: .infinity)
                    .disabled((usage.clearable ?? 0) == 0)
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: offline.entries.map(\.status.downloaded)) { await usage.measure() }
        .confirmationDialog("清理全部缓存？", isPresented: $confirmingAll, titleVisibility: .visible) {
            Button("清理 \(usage.clearable.map(Formatting.bytes) ?? "")", role: .destructive) {
                Task { await usage.clear(StorageArea.allCases) }
            }
        } message: {
            Text("离线下载、封面、样图、导入的视频和媒体库数据不受影响。")
        }
    }

    private func icon(_ systemImage: String, tint: Color) -> some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint, in: .rect(cornerRadius: 7))
    }

    /// What Tonari takes up, and how it splits, after iPhone Storage's bar.
    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(usage.total.map(Formatting.bytes) ?? "计算中…").font(.title2.bold())
                Text("Tonari 占用，媒体库数据不在其中").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(segments, id: \.label) { segment in
                        let share = Double(segment.bytes) / Double(max(usage.total ?? 0, 1))
                        if share > 0 {
                            segment.tint.frame(width: max(3, (proxy.size.width - 8) * share))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .background(Color(.tertiarySystemFill))
                .clipShape(.capsule)
            }
            .frame(height: 10)
            FlowLayout(spacing: 12, lineSpacing: 4) {
                ForEach(segments, id: \.label) { segment in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(segment.tint).frame(width: 8, height: 8)
                        Text(segment.label)
                    }
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var segments: [(label: String, tint: Color, bytes: Int)] {
        StorageArea.allCases.map { ($0.shortTitle, $0.tint, usage.areas[$0] ?? 0) } + [
            ("离线", .green, usage.offline ?? 0),
            ("图片", KeptStorage.dlsiteImages.tint, (usage.kept[.dlsiteImages] ?? 0) + (usage.kept[.fanzaImages] ?? 0)),
            ("视频", KeptStorage.videos.tint, usage.kept[.videos] ?? 0),
        ]
    }
}

extension StorageArea {
    var shortTitle: String {
        switch self {
        case .p115Files: "115 预览"
        case .descriptionImages: "简介图片"
        case .online: "在线"
        case .temporary: "临时文件"
        }
    }

    var systemImage: String {
        switch self {
        case .p115Files: "icloud"
        case .descriptionImages: "photo.on.rectangle"
        case .online: "safari"
        case .temporary: "clock.arrow.circlepath"
        }
    }

    var tint: Color {
        switch self {
        case .p115Files: .blue
        case .descriptionImages: .orange
        case .online: .indigo
        case .temporary: .gray
        }
    }
}

extension KeptStorage {
    var systemImage: String { self == .videos ? "film" : "photo" }
    var tint: Color { self == .videos ? .purple : .teal }
}
