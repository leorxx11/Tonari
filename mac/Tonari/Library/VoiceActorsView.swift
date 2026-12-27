import SwiftUI
import TonariCore

/// Every voice actor in the library with how many works they are in.
struct VoiceActorsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var entries: [LibraryStats.Entry] = []
    @State private var loaded = false
    @State private var filter = ""

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], spacing: 4) {
                ForEach(shown, id: \.name) { entry in
                    Button { model.push(.chip(WorkChip(.voiceActor, entry.name))) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                                .background(.quaternary, in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name).fontWeight(.medium)
                                Text("\(entry.count) 部作品").foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 6)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if loaded && entries.isEmpty {
                ContentUnavailableView("还没有声优", systemImage: "music.mic", description: Text("作品补全资料后会列在这里"))
            } else if loaded && shown.isEmpty {
                ContentUnavailableView.search(text: filter)
            }
        }
        .searchable(text: $filter, prompt: "筛选声优")
        .navigationTitle("声优")
        .task {
            await database.observe({ db in
                LibraryStats(try Work.filter(Column("is_removed") == false).filter(catalog: .dlsite).fetchAll(db))[.voiceActors]
            }) {
                entries = $0
                loaded = true
            }
        }
    }

    private var shown: [LibraryStats.Entry] {
        filter.isEmpty ? entries : entries.filter { $0.name.localizedStandardContains(filter) }
    }
}

/// Every actress in the library, with her photo from FANZA.
struct ActressesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var entries: [Entry] = []
    @State private var loaded = false
    @State private var filter = ""

    nonisolated private struct Entry: Sendable {
        let name: String
        let count: Int
        let actress: FanzaActress?
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
                ForEach(shown, id: \.name) { entry in
                    Button { model.push(.chip(WorkChip(.voiceActor, entry.name))) } label: {
                        VStack(spacing: 2) {
                            FanzaAvatar(name: entry.name, imageUrl: entry.actress?.imageUrl, size: 84).padding(.bottom, 5)
                            Text(entry.name).fontWeight(.medium)
                            Text("\(entry.count) 部作品").foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if loaded && entries.isEmpty {
                ContentUnavailableView("还没有女优", systemImage: "person.crop.circle", description: Text("作品补全资料后会列在这里"))
            } else if loaded && shown.isEmpty {
                ContentUnavailableView.search(text: filter)
            }
        }
        .searchable(text: $filter, prompt: "筛选女优")
        .navigationTitle("女优")
        .task {
            await database.observe({ db in
                let works = try Work.filter(Column("is_removed") == false).filter(catalog: .fanza).fetchAll(db)
                let actresses = Dictionary(works.flatMap { $0.fanzaDetail?.actresses ?? [] }.map { ($0.name, $0) }) { first, _ in first }
                return LibraryStats(works)[.actresses].map { Entry(name: $0.name, count: $0.count, actress: actresses[$0.name]) }
            }) {
                entries = $0
                loaded = true
            }
        }
    }

    private var shown: [Entry] {
        filter.isEmpty ? entries : entries.filter {
            $0.name.localizedStandardContains(filter) || $0.actress?.ruby.localizedStandardContains(filter) == true
        }
    }
}
