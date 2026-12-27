import SwiftUI
import TonariCore

/// Badges, title, cast, then maker and series.
struct FanzaTitle: View {
    let work: Work
    let isWide: Bool
    var showsOriginal = false

    @Environment(AppModel.self) private var model

    /// The rest of a long cast is in its own section.
    private static let castShown = 6

    var body: some View {
        FanzaBadges(detail: work.fanzaDetail).padding(.bottom, work.fanzaDetail == nil ? 0 : 7)
        Text(showsOriginal ? work.title : work.displayTitle)
            .font(.system(size: isWide ? 20 : 17, weight: .bold))
            .lineLimit(3)
            .textSelection(.enabled)
            .help(work.title)
        if let actresses = work.fanzaDetail?.actresses, !actresses.isEmpty {
            FlowLayout(spacing: 0, lineSpacing: 2) {
                ForEach(Array(actresses.prefix(Self.castShown).enumerated()), id: \.offset) { index, actress in
                    Button((index > 0 ? "、" : "") + actress.name) { model.push(.fanzaActress(actress)) }
                }
                if actresses.count > Self.castShown { Text(" 等 \(actresses.count) 位") }
            }
            .font(.system(size: 14))
            .foregroundStyle(Color.seal)
            .padding(.top, 6)
        }
        credits.padding(.top, 4)
    }

    private var credits: some View {
        let chips = [work.circleName.map { WorkChip(.circle, $0) }, work.seriesName.map { WorkChip(.series, $0) }]
            .compactMap(\.self).filter { !$0.value.isEmpty }
        return HStack(spacing: 0) {
            ForEach(Array(chips.enumerated()), id: \.offset) { index, chip in
                if index > 0 { Text(" · ") }
                Button(chip.value) { model.push(.chip(chip)) }
            }
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Each actress with her photo; clicking one opens her page.
struct FanzaCastSection: View {
    let work: Work

    @Environment(AppModel.self) private var model

    var body: some View {
        if let actresses = work.fanzaDetail?.actresses, !actresses.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("出演").font(.title3.bold())
                FlowLayout(spacing: 16, lineSpacing: 14) {
                    ForEach(actresses) { actress in
                        Button { model.push(.fanzaActress(actress)) } label: {
                            VStack(spacing: 5) {
                                FanzaAvatar(name: actress.name, imageUrl: actress.imageUrl, size: 64)
                                Text(actress.name).lineLimit(1)
                            }
                            .frame(width: 84)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(actress.ruby)
                    }
                }
            }
            .padding(.top, 26)
        }
    }
}

/// An actress's face on FANZA, the first character of her name without one.
struct FanzaAvatar: View {
    let name: String
    let imageUrl: String?
    let size: CGFloat

    var body: some View {
        let initial = Circle().fill(.quaternary)
            .overlay { Text(name.prefix(1)).font(.system(size: size * 0.35)).foregroundStyle(.secondary) }
        Group {
            if let url = imageUrl.flatMap(URL.init(string:)) {
                RemoteImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initial }
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

/// FANZA's 商品情報 beyond what the top of the page shows, in two columns.
struct FanzaInfoTable: View {
    let work: Work

    var body: some View {
        if let detail = work.fanzaDetail {
            let rows = WorkFact.list([
                ("配信开始", Formatting.slashDate(detail.deliveryStartAt, in: Fanza.timeZone)),
                ("片商", work.circleName),
                ("发售日", work.releaseDate.map { Formatting.slashDate($0) }),
                ("系列", work.seriesName),
                ("时长", detail.durationSeconds > 0 ? "\(detail.durationSeconds / 60) 分钟" : nil),
                ("厂牌", detail.label?.name),
                ("导演", detail.directors.map(\.name).joined(separator: "、")),
                ("品番", detail.number),
                ("内容类型", detail.contentType.uppercased()),
                ("FANZA 编号", work.fanzaContentId),
            ])
            VStack(alignment: .leading, spacing: 10) {
                Text("作品信息").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 32), GridItem(.flexible())], spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 12) {
                            Text(row.label).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text(row.value).lineLimit(1).textSelection(.enabled).help(row.value)
                        }
                        .frame(height: 32)
                        .overlay(alignment: .bottom) { Divider() }
                    }
                }
            }
            .padding(.top, 26)
        }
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
            HStack {
                Text("用户评价").font(.title3.bold())
                Spacer()
                FanzaReviewSortPicker(sort: $sort)
            }
            if let rating = work.rating, let detail = work.fanzaDetail {
                FanzaScore(rating: rating, distribution: detail.ratingDistribution)
            }
            if let page {
                if page.reviews.isEmpty {
                    Text("还没有评价").foregroundStyle(.secondary)
                }
                ForEach(page.reviews.prefix(Self.shown)) { review in
                    FanzaReviewRow(review: review)
                    Divider()
                }
                if page.reviews.count > Self.shown || page.hasMore {
                    Button(work.reviewCount.map { "全部 \(Formatting.count($0)) 条评价" } ?? "全部评价") {
                        model.push(.fanzaReviews(productId: work.productId, cid: cid))
                    }
                    .buttonStyle(PillButtonStyle())
                }
            } else if let error {
                HStack(spacing: 12) {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 26)
        .task(id: sort) { await load() }
    }

    private func load() async {
        page = nil
        error = nil
        do {
            page = try await TonariServer.configured().reviews(cid, sort: sort, page: 1)
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct FanzaReviewSortPicker: View {
    @Binding var sort: FanzaReviewSort

    var body: some View {
        Picker("排序", selection: $sort) {
            ForEach(FanzaReviewSort.allCases, id: \.self) { Text($0.label) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// The big average with its stars, and a bar per star count.
private struct FanzaScore: View {
    let rating: Double
    /// One-star count first.
    let distribution: [Int]

    var body: some View {
        let total = distribution.reduce(0, +)
        HStack(spacing: 24) {
            VStack(spacing: 3) {
                Text(rating.formatted(.number.precision(.fractionLength(2)))).font(.system(size: 34, weight: .bold)).monospacedDigit()
                RatingStars(rating: rating, size: 12)
                Text("\(Formatting.count(total)) 人评分").foregroundStyle(.secondary)
            }
            VStack(spacing: 5) {
                ForEach((1...5).reversed(), id: \.self) { star in
                    HStack(spacing: 8) {
                        Text("\(star)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(.orange)
                                    .frame(width: total == 0 ? 0 : proxy.size.width * Double(distribution[star - 1]) / Double(total))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
            .frame(maxWidth: 320)
        }
    }
}

private struct FanzaReviewRow: View {
    let review: FanzaReview

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                RatingStars(rating: Double(review.rating))
                Text(review.nickname + (review.purchased ? " · 已购买" : "")).foregroundStyle(.secondary)
                Spacer()
                Text(Formatting.slashDate(review.publishedAt, in: Fanza.timeZone)).foregroundStyle(.secondary)
            }
            if !review.title.isEmpty { Text(review.title).fontWeight(.semibold) }
            if !review.comment.isEmpty { Text(review.comment).lineSpacing(3).textSelection(.enabled) }
            if review.helpfulCount > 0 {
                Text("\(Formatting.count(review.helpfulCount)) 人觉得有帮助").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    @State private var error: String?

    private struct Next: Equatable {
        let sort: FanzaReviewSort
        let page: Int
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(reviews) { review in
                    FanzaReviewRow(review: review)
                    Divider()
                }
                if hasMore {
                    Group {
                        if let error {
                            Button("加载失败，点此重试") { Task { await loadMore() } }.help(error)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .task(id: Next(sort: sort, page: pages + 1)) { await loadMore() }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .navigationTitle("用户评价")
        .navigationSubtitle(productId)
        .toolbar { FanzaReviewSortPicker(sort: $sort) }
        .onChange(of: sort) {
            reviews = []
            pages = 0
            hasMore = true
        }
    }

    /// Pages are offsets, so a review posted while scrolling can turn up
    /// twice; it is kept once.
    private func loadMore() async {
        error = nil
        let asked = sort
        do {
            let page = try await TonariServer.configured().reviews(cid, sort: asked, page: pages + 1)
            guard asked == sort else { return }
            let known = Set(reviews.map(\.id))
            reviews += page.reviews.filter { !known.contains($0.id) }
            pages += 1
            hasMore = page.hasMore
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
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
    @State private var picked: String?

    var body: some View {
        VStack(spacing: 0) {
            Text("重新匹配 \(productId)").font(.headline).padding(.vertical, 14)
            Divider()
            List(selection: $picked) {
                if let match {
                    Section(match.candidates.isEmpty ? "FANZA 上没有 \(productId) 的数字版" : "品番相符") {
                        ForEach(match.candidates) { row($0).tag($0.cid) }
                    }
                    if !match.others.isEmpty {
                        Section("其他搜索结果") {
                            ForEach(match.others) { row($0).tag($0.cid) }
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
            Divider()
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("使用这一部") { use(picked!) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(match == nil || picked == nil || picked == current)
            }
            .padding(14)
        }
        .frame(width: 520, height: 480)
        .onAppear { picked = current }
        .task {
            do {
                match = try await enrichment.service.fanzaMatch(productId)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// A 品番 other than the 番号 itself, such as START-023-V, leads the detail.
    private func row(_ candidate: FanzaCandidate) -> some View {
        let cast = candidate.actresses.first.map { $0 + (candidate.actresses.count > 1 ? " 等" : "") }
        let number = FanzaNumber.isExact(candidate.number, of: productId) ? nil : candidate.number
        let detail = [number, candidate.cid, Formatting.slashDate(candidate.deliveryStartAt, in: Fanza.timeZone), cast]
            .compactMap(\.self).joined(separator: " · ")
        return HStack(spacing: 12) {
            RemoteImage(url: URL(string: candidate.coverUrl)!) { $0.resizable().scaledToFill() } placeholder: { Color.imageBackground }
                .frame(width: 42, height: 60)
                .clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if candidate.cid == current {
                Image(systemName: "checkmark").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func use(_ cid: String) {
        dismiss()
        model.refresh(productId, "重新匹配", done: "已换成 \(cid)", with: enrichment) { [productId] in
            try await $0.rematch(productId, to: cid, onImage: $1)
        }
    }
}
