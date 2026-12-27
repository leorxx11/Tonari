import SwiftUI
import TonariCore

/// A voice actor: their works in the library, then on DLsite, newest first.
struct VoiceActorView: View {
    let name: String

    @AppStorage(DiscoverStore.floorKey) private var floor = DLsiteFloor.maniax

    var body: some View {
        PersonPage(name: name, list: .dlsite(.creator(name), floor)) { EmptyView() }
    }
}

/// An actress: her works in the library, then on FANZA, newest first.
struct FanzaActressView: View {
    let actress: FanzaActress

    var body: some View {
        PersonPage(name: actress.name, list: .fanza(.actress(id: actress.id))) {
            HStack(spacing: 18) {
                FanzaAvatar(name: actress.name, imageUrl: actress.imageUrl, size: 84)
                VStack(alignment: .leading, spacing: 3) {
                    Text(actress.name).font(.title2.bold())
                    Text(actress.ruby).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
            }
            .padding(.horizontal, 24)
        }
    }
}

private struct PersonPage<Header: View>: View {
    let name: String
    let list: SiteList
    @ViewBuilder let header: () -> Header

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var works: [Work] = []
    @State private var media = LibraryMedia()

    var body: some View {
        let shape = list.site.coverShape
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header()
                if !works.isEmpty {
                    Shelf(title: "资料库 · \(works.count) 部") { model.push(.chip(WorkChip(.voiceActor, name))) } tiles: {
                        ForEach(works) { work in
                            WorkTile(work: work, media: media[work], shape: shape).frame(width: shape == .poster ? 122 : 160)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(list.site.heading(total: model.state(of: list).total)).font(.title3.bold())
                    SiteGrid(list: list)
                }
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(name)
        .toolbar { RefreshButton { await model.refresh([list]) } }
        .task {
            let fetch = PersonWorks.fetch(name, list.site, sort: WorkSortField.fallback)
            await database.observe({ db in (try fetch(db).works, try LibraryMedia.fetch(db)) }) {
                works = $0.0
                media = $0.1
            }
        }
    }
}
