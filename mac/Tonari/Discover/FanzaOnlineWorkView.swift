import SwiftUI
import TonariCore

/// A FANZA work read live, laid out like the library's page without the
/// local videos; nothing enters the library.
struct FanzaOnlineWorkView: View {
    let ref: FanzaWorkRef

    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var jacketSize: CGSize?
    @State private var coverIndex: Int? = 0
    @State private var isWide = true
    @State private var titleHidden = false

    var body: some View {
        let work = model.fanzaDiscover.works[ref]
        ScrollView {
            if let work {
                VStack(alignment: .leading, spacing: 0) {
                    OwnedBanner(productId: work.productId)
                    header(work)
                    if !isWide { FactLine(facts: WorkFact.fanza(work)) }
                    WorkTags(work: work)
                    FanzaCastSection(work: work)
                    FanzaInfoTable(work: work)
                    if let html = work.descriptionHtml { OnlineDescription(html: html) }
                    FanzaReviewSummary(work: work, cid: work.fanzaContentId!)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if work == nil {
                if let error { LoadFailed(error: error, retry: load) } else { ProgressView() }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 760 } action: { isWide = $0 }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { titleHidden = $1 }
        .navigationTitle((titleHidden ? work?.title : work?.productId) ?? "")
        .toolbar {
            ToolbarItem { RefreshButton(action: load) }
            if let work {
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button("复制编号", systemImage: "doc.on.doc") { model.copyNumber(work.productId) }
                }
            }
        }
        .task { if model.fanzaDiscover.works[ref] == nil { await load() } }
    }

    private func load() async {
        error = nil
        do {
            try await model.fanzaDiscover.open(ref)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func header(_ work: Work) -> some View {
        let images = work.sampleImageUrls.compactMap(URL.init(string:))
        return WorkHeader(facts: WorkFact.fanza(work), isWide: isWide) {
            CoverPager(
                images: images.map(GalleryImage.remote), seed: work.productId, ratio: FanzaGallery.frameRatio(jacketSize), index: $coverIndex
            ) { index in
                RemoteImage(url: images[index]) { image in
                    Color.clear.overlay { image.resizable().scaledToFill() }.clipped()
                } placeholder: {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: isWide ? 300 : 230)
            .task(id: images.first) {
                guard let jacket = images.first else { return }
                jacketSize = await RemoteImages.image(jacket)?.size
            }
        } info: {
            FanzaTitle(work: work, isWide: isWide)
            Spacer(minLength: 12)
            FlowLayout(spacing: 10, lineSpacing: 8) {
                FanzaPreviewButton(cid: work.fanzaContentId!, hasMovie: work.fanzaDetail!.hasSampleMovie, kind: .solid)
                // Without a 番号 it never matches a library folder, so it
                // can't wait for one.
                WantedButton(work: work).disabled(FanzaNumber.extract(work.productId) != work.productId)
                SiteLink(site: .fanza, url: Fanza.workURL(work.fanzaContentId!))
            }
        }
    }
}
