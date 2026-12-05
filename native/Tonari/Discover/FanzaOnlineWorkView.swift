import SwiftUI
import TonariCore

/// A FANZA work as a list or 心愿单 names it: by FANZA's own id, or by
/// 番号, which picks the latest delivered of the works carrying it.
enum FanzaWorkRef: Hashable {
    case cid(String)
    case number(String)
}

/// A FANZA work read live through the server, laid out like the library's
/// FANZA page without the local videos; nothing enters the library and
/// images load over the network.
struct FanzaOnlineWorkView: View {
    let ref: FanzaWorkRef

    @Environment(AppModel.self) private var model
    @Environment(NowPlaying.self) private var nowPlaying
    @Environment(\.appDatabase) private var database
    @State private var work: Work?
    @State private var error: String?
    @State private var owned = false
    @State private var wanted = false
    @State private var loadingSample = false
    @State private var jacketSize: CGSize?
    @Namespace private var galleryZoom

    var body: some View {
        let work = work ?? model.fanzaDiscover.works[ref]
        Group {
            if let work {
                page(work)
            } else if let error {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(work?.productId ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let work {
                Menu("更多", systemImage: "ellipsis") {
                    Button("复制番号", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = work.productId
                        model.notices.show("已复制 \(work.productId)")
                    }
                    Link(destination: Fanza.workURL(work.fanzaContentId!)) {
                        Label("在 FANZA 中打开", systemImage: "safari")
                    }
                }
            }
        }
        .task {
            if model.fanzaDiscover.works[ref] == nil { await load() }
        }
        .task(id: work?.productId) {
            guard let productId = work?.productId else { return }
            await database.observe({ db in
                (
                    try Work.filter(key: productId).filter(Column("is_removed") == false).fetchCount(db) > 0,
                    try WantedWorks.contains(productId, db)
                )
            }) {
                owned = $0.0
                wanted = $0.1
            }
        }
    }

    private func load() async {
        error = nil
        do {
            let server = try TonariServer.configured()
            let cid: String
            switch ref {
            case .cid(let id):
                cid = id
            case .number(let number):
                guard let first = try await server.match(number).candidates.first else {
                    throw Fanza.Failure("FANZA 上没有 \(number) 的数字版")
                }
                cid = first.cid
            }
            let fetched = Work.fanzaOnline(try await server.work(cid))
            model.fanzaDiscover.remember(fetched, for: ref)
            work = fetched
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func page(_ work: Work) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    if owned {
                        Button { model.push(.work(work.productId)) } label: {
                            HStack {
                                Label("已在资料库", systemImage: "checkmark.circle.fill")
                                Spacer()
                                Text("打开").fontWeight(.semibold)
                            }
                            .font(.subheadline)
                            .foregroundStyle(.green)
                            .padding(12)
                            .background(.green.opacity(0.12), in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    gallery(work)
                    VStack(alignment: .leading, spacing: 8) {
                        FanzaBadges(detail: work.fanzaDetail)
                        Text(work.title)
                            .font(.title3.bold())
                            .textSelection(.enabled)
                    }
                    FanzaMetaRow(work: work)
                    actions(work)
                }
                .padding(.horizontal, 16)
                Group {
                    FanzaCastSection(work: work)
                    FanzaInfoTable(work: work)
                    WorkDescriptionSection(work: work, showsOriginal: true, galleryZoom: galleryZoom) { _ in }
                    FanzaReviewSummary(work: work, cid: work.fanzaContentId!)
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 8)
        }
        .refreshable { await load() }
    }

    /// The whole jacket, then the sample images, filling a frame of the
    /// jacket's shape as on the library page.
    private func gallery(_ work: Work) -> some View {
        let urls = work.sampleImageUrls.compactMap(URL.init(string:))
        return TabView {
            ForEach(urls, id: \.self) { url in
                RemoteImage(url: url) { image in
                    Color.clear.overlay { image.resizable().scaledToFill() }.clipped()
                } placeholder: {
                    ProgressView()
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))
        .aspectRatio(FanzaGallery.frameRatio(jacketSize), contentMode: .fit)
        .task(id: urls.first) {
            guard let jacket = urls.first else { return }
            jacketSize = await RemoteImages.image(jacket)?.size
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(.rect(cornerRadius: 10))
    }

    /// 心愿单 · the preview · FANZA, where the library page has its videos.
    /// A work with no 番号 never matches a library folder, so it can't wait
    /// for one.
    private func actions(_ work: Work) -> some View {
        let wantable = FanzaNumber.extract(work.productId) == work.productId
        let hasPreview = work.fanzaDetail?.hasSampleMovie == true
        return HStack(spacing: 14) {
            circleButton(wanted ? "移出心愿单" : "加入心愿单", systemImage: wanted ? "heart.fill" : "heart", tint: wanted ? .pink : .primary) {
                if wanted {
                    try! database.removeWanted(work.productId)
                    model.notices.show("已移出心愿单")
                } else {
                    try! database.addWanted(WantedWork(
                        productId: work.productId, title: work.title, circle: work.circleName, coverUrl: work.mainImageUrl!, addedAt: .now
                    ))
                    model.notices.show("已加入心愿单")
                }
            }
            .disabled(!wantable)
            Button {
                loadingSample = true
                Task {
                    await FanzaPreview.play(work.fanzaContentId!, model: model, nowPlaying: nowPlaying)
                    loadingSample = false
                }
            } label: {
                // The label keeps its width while the spinner stands in.
                Label(hasPreview ? "预览" : "没有预览", systemImage: "film")
                    .opacity(loadingSample ? 0 : 1)
                    .overlay { if loadingSample { ProgressView().tint(Color(.systemBackground)) } }
                    .font(.headline)
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.primary.opacity(hasPreview ? 1 : 0.3), in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(!hasPreview || loadingSample)
            Link(destination: Fanza.workURL(work.fanzaContentId!)) {
                Image(systemName: "safari")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 50, height: 50)
                    .background(Color(.secondarySystemFill), in: .circle)
            }
            .accessibilityLabel("在 FANZA 中打开")
        }
    }

    private func circleButton(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 50, height: 50)
                .background(Color(.secondarySystemFill), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// An actress: her works in the library, then on FANZA, best selling first.
struct FanzaActressView: View {
    let actress: FanzaActress

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var libraryCount = 0

    var body: some View {
        let total = model.fanzaDiscover.list(.actress(id: actress.id)).total
        FanzaListContent(list: .actress(id: actress.id)) {
            Section {
                VStack(spacing: 6) {
                    avatar
                    Text(actress.name).font(.title2.bold())
                    if !actress.ruby.isEmpty {
                        Text(actress.ruby).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                if libraryCount > 0 {
                    NavigationLink(value: Route.chip(WorkChip(.voiceActor, actress.name))) {
                        Label("资料库里 \(libraryCount) 部", systemImage: "books.vertical")
                    }
                }
            }
            Section {
                Text(total.map { "FANZA 上的作品 · \(Formatting.count($0)) 部" } ?? "FANZA 上的作品")
                    .font(.title3.bold())
                    .listRowSeparator(.hidden)
            }
        }
        .navigationTitle(actress.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await database.observe({ [name = actress.name] db in
                try Work.filter(Column("is_removed") == false).filter(catalog: .fanza).fetchAll(db).count { $0.voiceActors.contains(name) }
            }) { libraryCount = $0 }
        }
    }

    private var avatar: some View {
        let initial = Circle().fill(Color(.tertiarySystemFill))
            .overlay { Text(String(actress.name.prefix(1))).font(.largeTitle).foregroundStyle(.secondary) }
        return Group {
            if let url = URL(string: actress.imageUrl) {
                RemoteImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initial }
            } else {
                initial
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(.circle)
    }
}
