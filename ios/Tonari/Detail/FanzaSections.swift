import SwiftUI
import TonariCore

/// FANZA's 商品情報 table, row for row, labels in Chinese; a missing value
/// reads `----` as on FANZA. Genres, series and maker open the library's
/// works sharing them; each of the cast opens her page.
struct FanzaInfoTable: View {
    let work: Work

    @Environment(AppModel.self) private var model

    var body: some View {
        let detail = work.fanzaDetail
        VStack(alignment: .leading, spacing: 10) {
            Text("作品信息").font(.title3.bold())
            VStack(spacing: 0) {
                row("类型", chips: work.genreNames.map { WorkChip(.genre, $0) }, extra: detail?.relatedTags.map(Self.tagLabel) ?? [])
                actressRow(detail?.actresses ?? [])
                row("系列", chips: [work.seriesName].compactMap(\.self).map { WorkChip(.series, $0) })
                row("片商", chips: [work.circleName].compactMap(\.self).map { WorkChip(.circle, $0) })
                row("厂牌", detail?.label?.name)
                row("导演", detail.flatMap { $0.directors.isEmpty ? nil : $0.directors.map(\.name).joined(separator: "、") })
                row("配信开始", detail.map { Formatting.slashDate($0.deliveryStartAt, in: Fanza.timeZone) })
                row("发售日", work.releaseDate.map { Formatting.slashDate($0) })
                row("时长", detail.flatMap { $0.durationSeconds > 0 ? "\($0.durationSeconds / 60) 分钟" : nil })
                row("内容类型", detail.map { $0.contentType.uppercased() })
                row("FANZA 编号", work.fanzaContentId)
                row("品番", detail?.number)
            }
            .overlay(alignment: .top) { Divider() }
        }
    }

    /// A related tag is a pair FANZA suggests searching together.
    private static func tagLabel(_ group: [FanzaNamed]) -> String {
        "#" + group.map(\.name).joined(separator: " ")
    }

    private func row(_ label: String, _ value: String?) -> some View {
        cell(label) {
            Text(value ?? "----")
                .foregroundStyle(value == nil ? .secondary : .primary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private func row(_ label: String, chips: [WorkChip], extra: [String] = []) -> some View {
        cell(label) {
            if chips.isEmpty && extra.isEmpty {
                Text("----").foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(chips, id: \.self) { chip in
                        Button(chip.value) { model.push(.chip(chip)) }
                            .buttonStyle(FanzaChipStyle())
                    }
                    ForEach(extra, id: \.self) { tag in
                        Text(tag).modifier(FanzaChipLook()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func actressRow(_ actresses: [FanzaActress]) -> some View {
        cell("出演") {
            if actresses.isEmpty {
                Text("----").foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(actresses) { actress in
                        Button(actress.name) { model.push(.fanzaActress(actress)) }
                            .buttonStyle(FanzaChipStyle())
                    }
                }
            }
        }
    }

    private func cell(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 9)
                .frame(width: 92, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(Color(.secondarySystemBackground))
            value()
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct FanzaChipLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color(.tertiarySystemFill), in: .capsule)
    }
}

private struct FanzaChipStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .modifier(FanzaChipLook())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// Each actress with her photo, loaded online, and reading: a row for one,
/// a strip of faces from two up. Tapping one opens her page.
struct FanzaCastSection: View {
    let work: Work

    @Environment(AppModel.self) private var model

    var body: some View {
        if let actresses = work.fanzaDetail?.actresses, !actresses.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("出演").font(.title3.bold())
                    Text("\(actresses.count) 位").font(.subheadline).foregroundStyle(.secondary)
                }
                if actresses.count == 1 {
                    row(actresses[0])
                } else {
                    strip(actresses)
                }
            }
        }
    }

    /// One actress keeps a row: a lone face in a strip looks emptier.
    private func row(_ actress: FanzaActress) -> some View {
        Button { open(actress) } label: {
            HStack(spacing: 12) {
                FanzaAvatar(actress: actress, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(actress.name)
                    if !actress.ruby.isEmpty {
                        Text(actress.ruby).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Faces in a row that scrolls, however many there are; it runs to the
    /// screen's edges past the section's margins.
    private func strip(_ actresses: [FanzaActress]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(actresses) { actress in
                    Button { open(actress) } label: {
                        VStack(spacing: 4) {
                            FanzaAvatar(actress: actress, size: 76)
                            Text(actress.name).font(.footnote).lineLimit(1)
                            if !actress.ruby.isEmpty {
                                Text(actress.ruby).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(width: 76)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .padding(.horizontal, -16)
    }

    private func open(_ actress: FanzaActress) {
        model.push(.fanzaActress(actress))
    }
}

/// An actress's face on FANZA, the first character of her name without one.
struct FanzaAvatar: View {
    let actress: FanzaActress
    let size: CGFloat

    var body: some View {
        let initial = Circle().fill(Color(.tertiarySystemFill))
            .overlay { Text(String(actress.name.prefix(1))).font(.system(size: size * 0.35)).foregroundStyle(.secondary) }
        Group {
            if let url = URL(string: actress.imageUrl) {
                RemoteImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initial }
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

/// The stored average and spread, then the first reviews of the chosen
/// order, read live from the server.
struct FanzaReviewSummary: View {
    let work: Work
    let cid: String

    @Environment(AppModel.self) private var model
    @State private var sort = FanzaReviewSort.helpful
    @State private var page: FanzaReviewPage?
    @State private var error: String?

    private static let shown = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("用户评价").font(.title3.bold())
            if let rating = work.rating, let detail = work.fanzaDetail {
                FanzaScore(rating: rating, distribution: detail.ratingDistribution)
            }
            Picker("排序", selection: $sort) {
                ForEach(FanzaReviewSort.allCases, id: \.self) { Text($0.label) }
            }
            .pickerStyle(.segmented)
            if let page {
                if page.reviews.isEmpty {
                    Text("还没有评价").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(page.reviews.prefix(Self.shown)) { review in
                    FanzaReviewRow(review: review)
                    Divider()
                }
                if page.reviews.count > Self.shown || page.hasMore {
                    Button { model.push(.fanzaReviews(productId: work.productId, cid: cid)) } label: {
                        HStack {
                            Text(work.reviewCount.map { "全部 \(Formatting.count($0)) 条评价" } ?? "全部评价")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
            } else if let error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: sort) { await load() }
    }

    private func load() async {
        page = nil
        error = nil
        do {
            page = try await TonariServer.configured().reviews(cid, sort: sort, page: 1)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The big average with its stars, and a bar per star count.
private struct FanzaScore: View {
    let rating: Double
    /// One-star count first.
    let distribution: [Int]

    var body: some View {
        let total = distribution.reduce(0, +)
        HStack(spacing: 20) {
            VStack(spacing: 2) {
                Text(rating.formatted(.number.precision(.fractionLength(2))))
                    .font(.system(size: 40, weight: .bold))
                    .monospacedDigit()
                RatingStars(rating: rating, size: 13)
                Text("\(Formatting.count(total)) 人评分").font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 4) {
                ForEach((1...5).reversed(), id: \.self) { star in
                    HStack(spacing: 6) {
                        Text("\(star)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        GeometryReader { proxy in
                            Capsule().fill(Color(.tertiarySystemFill))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(.orange)
                                        .frame(width: total == 0 ? 0 : proxy.size.width * Double(distribution[star - 1]) / Double(total))
                                }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
    }
}

struct FanzaReviewRow: View {
    let review: FanzaReview

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                RatingStars(rating: Double(review.rating))
                Spacer()
                Text(Formatting.slashDate(review.publishedAt, in: Fanza.timeZone)).font(.caption).foregroundStyle(.secondary)
            }
            if !review.title.isEmpty {
                Text(review.title).font(.subheadline.weight(.semibold))
            }
            Text(review.nickname + (review.purchased ? " · 已购买" : "")).font(.caption).foregroundStyle(.secondary)
            if !review.comment.isEmpty {
                Text(review.comment)
                    .font(.subheadline)
                    .lineLimit(expanded ? nil : 4)
                    .onTapGesture { withAnimation { expanded.toggle() } }
            }
            if review.helpfulCount > 0 {
                Text("\(Formatting.count(review.helpfulCount)) 人觉得有帮助").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Every review of a FANZA work, ten a page, loading on as the list ends.
struct FanzaReviewsView: View {
    let productId: String
    let cid: String

    @State private var sort = FanzaReviewSort.helpful
    @State private var reviews: [FanzaReview] = []
    @State private var pages = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Picker("排序", selection: $sort) {
                    ForEach(FanzaReviewSort.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                ForEach(reviews) { FanzaReviewRow(review: $0) }
                if hasMore {
                    HStack {
                        Spacer()
                        if let error {
                            Button("加载失败，点此重试") { Task { await loadMore() } }
                                .help(error)
                        } else {
                            ProgressView()
                        }
                        Spacer()
                    }
                    .onAppear { Task { await loadMore() } }
                }
            }
        }
        .navigationTitle("用户评价")
        .navigationSubtitle(productId)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: sort) {
            reviews = []
            pages = 0
            hasMore = true
            await loadMore()
        }
    }

    /// Pages are offsets, so a review posted while scrolling can turn up
    /// twice; it is kept once.
    private func loadMore() async {
        guard !loading, hasMore else { return }
        loading = true
        error = nil
        do {
            let page = try await TonariServer.configured().reviews(cid, sort: sort, page: pages + 1)
            let known = Set(reviews.map(\.id))
            reviews += page.reviews.filter { !known.contains($0.id) }
            pages += 1
            hasMore = page.hasMore
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// Everything FANZA's search finds for this 番号, those whose 品番 it is
/// first, for picking another than the one matched; the pick is fetched
/// afresh and kept for later refreshes.
struct FanzaRematchSheet: View {
    let productId: String
    let current: String?

    @Environment(AppModel.self) private var model
    @Environment(EnrichmentQueue.self) private var enrichment
    @Environment(\.dismiss) private var dismiss
    @State private var match: FanzaMatch?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let match {
                    Section(match.candidates.isEmpty ? "FANZA 上没有 \(productId) 的数字版" : "品番相符") {
                        ForEach(match.candidates, content: button)
                    }
                    if !match.others.isEmpty {
                        Section("其他搜索结果") {
                            ForEach(match.others, content: button)
                        }
                    }
                }
            }
            .overlay {
                if match == nil {
                    if let error {
                        ContentUnavailableView("获取候选失败", systemImage: "exclamationmark.triangle", description: Text(error))
                    } else {
                        ProgressView()
                    }
                }
            }
            .navigationTitle("重新匹配")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
            .task {
                do {
                    match = try await enrichment.service.fanzaMatch(productId)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func button(_ candidate: FanzaCandidate) -> some View {
        Button { pick(candidate) } label: { row(candidate) }
            .buttonStyle(.plain)
    }

    /// A 品番 other than the 番号 itself, such as START-023-V, leads the detail.
    private func row(_ candidate: FanzaCandidate) -> some View {
        let cast = candidate.actresses.isEmpty ? nil
            : candidate.actresses[0] + (candidate.actresses.count > 1 ? " 等" : "")
        let number = FanzaNumber.isExact(candidate.number, of: productId) ? nil : candidate.number
        let detail = [number, candidate.cid, Formatting.slashDate(candidate.deliveryStartAt, in: Fanza.timeZone), cast]
            .compactMap(\.self).joined(separator: " · ")
        return HStack(spacing: 12) {
            RemoteImage(url: URL(string: candidate.coverUrl)!) { $0.resizable().scaledToFill() } placeholder: {
                Color(.secondarySystemBackground)
            }
            .frame(width: 48, height: 68)
            .clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title).font(.subheadline).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if candidate.cid == current {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
            }
        }
        .contentShape(.rect)
    }

    private func pick(_ candidate: FanzaCandidate) {
        dismiss()
        guard candidate.cid != current else { return }
        let tasks = model.tasks
        let service = enrichment.service
        Task {
            await tasks.run("重新匹配", detail: productId) {
                try await service.rematch(productId, to: candidate.cid) { completed, total, label in
                    Task { @MainActor in tasks.report("\(label)（\(completed)/\(total)）") }
                }
                return "已换成 \(candidate.cid)"
            }
        }
    }
}

/// 独占, 配信前 / 新作 and VR, outlined in seal red over the title.
struct FanzaBadges: View {
    let detail: FanzaDetail?

    var body: some View {
        let badges = Self.badges(detail)
        if !badges.isEmpty {
            HStack(spacing: 6) {
                ForEach(badges, id: \.self) { badge in
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.seal)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.seal, lineWidth: 1))
                }
            }
        }
    }

    private static func badges(_ detail: FanzaDetail?) -> [String] {
        guard let detail else { return [] }
        var badges: [String] = []
        if detail.exclusive { badges.append("独占") }
        switch detail.releaseStatus {
        case "preOrder": badges.append("配信前")
        case "new": badges.append("新作")
        default: break
        }
        if detail.contentType == "vr" { badges.append("VR") }
        return badges
    }
}

/// Rating, favorites and the best rank within the top 100, on one line.
struct FanzaMetaRow: View {
    let work: Work

    var body: some View {
        HStack(spacing: 6) {
            if let rating = work.rating {
                RatingStars(rating: rating, size: 12)
                Text(rating.formatted(.number.precision(.fractionLength(2))) + "（\(Formatting.count(work.ratingCount!))）")
            } else if work.scrapedAt != nil {
                Text("暂无评分").foregroundStyle(.secondary)
            }
            if let wishlist = work.wishlistCount {
                Text("·").foregroundStyle(.secondary)
                Label(Formatting.count(wishlist), systemImage: "heart")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.secondary)
            }
            if let rank = bestRank {
                Text("·").foregroundStyle(.secondary)
                Label(rank, systemImage: "crown").foregroundStyle(Color.seal)
            }
        }
        .font(.subheadline)
        .lineLimit(1)
    }

    private var bestRank: String? {
        [("周榜", work.rankWeek), ("月榜", work.rankMonth)]
            .compactMap { label, rank in rank.flatMap { $0 <= 100 ? (label, $0) : nil } }
            .min { $0.1 < $1.1 }
            .map { "\($0.0) \($0.1) 位" }
    }
}

/// FANZA's preview movie: a fresh signed link each time, checked before the
/// player opens since its CDN serves only Japanese IPs.
enum FanzaPreview {
    static func play(_ cid: String, model: AppModel, nowPlaying: NowPlaying) async {
        do {
            let url = try await TonariServer.configured().sampleURL(cid)
            try await Fanza.checkSample(url)
            SamplePlayer.present(url, yielding: nowPlaying)
        } catch {
            model.notices.show(error.localizedDescription, .failure)
        }
    }
}
