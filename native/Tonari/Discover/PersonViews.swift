import SwiftUI
import TonariCore

/// A voice actor: their works in the library, then on DLsite, most popular
/// first.
struct VoiceActorView: View {
    let name: String

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax
    @State private var library = PersonWorks()

    var body: some View {
        CatalogList(query: .creator(name)) {
            PersonShelf(name: name, library: library)
            SiteHeading(site: .dlsite, total: model.discover.list(.creator(name), floor: floor).total)
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.sort) {
            await database.observe(PersonWorks.fetch(name, .dlsite, sort: model.sort)) { library = $0 }
        }
    }
}

/// An actress: her works in the library, then on FANZA, most popular first.
struct FanzaActressView: View {
    let actress: FanzaActress

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var library = PersonWorks()

    var body: some View {
        FanzaListContent(list: .actress(id: actress.id)) {
            VStack(spacing: 6) {
                FanzaAvatar(actress: actress, size: 96)
                Text(actress.name).font(.title2.bold())
                if !actress.ruby.isEmpty {
                    Text(actress.ruby).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            PersonShelf(name: actress.name, library: library, shape: .poster)
            SiteHeading(site: .fanza, total: model.fanzaDiscover.list(.actress(id: actress.id)).total)
        }
        .navigationTitle(actress.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.sort) {
            await database.observe(PersonWorks.fetch(actress.name, .fanza, sort: model.sort)) { library = $0 }
        }
    }
}

/// Someone's works in the library, in the order the wall behind the shelf
/// shows them.
nonisolated struct PersonWorks: Sendable {
    var works: [Work] = []
    var remoteIds: Set<String> = []

    static func fetch(_ name: String, _ catalog: Catalog, sort: WorkSort) -> @Sendable (Database) throws -> PersonWorks {
        { db in
            PersonWorks(
                works: try WorkQueries.library(sort: sort, source: .all, catalog: catalog).fetchAll(db).filter { $0.voiceActors.contains(name) },
                remoteIds: try WorkQueries.remoteFolderIds(db)
            )
        }
    }
}

/// A list row of the library's works paging sideways, under a heading that
/// opens them all as a wall; no row without works. Tiles carry no context
/// menu: a list gives a row one, whichever tile is pressed.
private struct PersonShelf: View {
    let name: String
    let library: PersonWorks
    var shape = CoverShape.landscape

    @Environment(AppModel.self) private var model

    var body: some View {
        if !library.works.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button { model.push(.chip(WorkChip(.voiceActor, name))) } label: {
                    HStack(spacing: 4) {
                        Text("资料库 · \(library.works.count) 部").font(.title3.bold())
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(library.works) { work in
                            Button { model.push(.work(work.productId)) } label: {
                                WorkGridCell(work: work, isRemote: work.importedFolderId.map(library.remoteIds.contains) ?? false, shape: shape)
                                    .frame(width: shape == .poster ? 120 : 150)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, 16, for: .scrollContent)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowSeparator(.hidden)
        }
    }
}

/// Heads the works a site has of someone.
private struct SiteHeading: View {
    let site: Catalog
    let total: Int?

    var body: some View {
        Text(total.map { "\(site.label) · \(Formatting.count($0)) 部" } ?? site.label)
            .font(.title3.bold())
            .listRowSeparator(.hidden)
    }
}

extension AppDatabase {
    /// Where a name from the library's stats leads: people to their own
    /// page, the rest to the library's works.
    func route(to name: String, in category: LibraryStats.Category) -> Route {
        switch category {
        case .voiceActors: .voiceActor(name)
        case .actresses: .fanzaActress(try! reader.read { try WorkQueries.actress(named: name, $0) }!)
        case .circles, .makers, .genres: .chip(WorkChip(category.kind, name))
        }
    }
}
