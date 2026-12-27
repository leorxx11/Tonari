import SwiftUI
import TonariCore

/// A cover loaded over the network, not kept in the library.
struct SiteCover: View {
    let url: URL
    let shape: CoverShape
    var cornerRadius: CGFloat = 8

    var body: some View {
        Color.imageBackground
            .aspectRatio(shape.aspectRatio, contentMode: .fit)
            .overlay {
                RemoteImage(url: url) { $0.resizable().scaledToFill() } placeholder: { EmptyView() }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
    }
}

/// On a cover, for a work the library already has.
struct OwnedBadge: View {
    var body: some View {
        Label("已有", systemImage: "checkmark")
            .font(.subheadline.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 5))
            .padding(7)
    }
}

/// A work in a site's list: one the library has opens there, any other is
/// read live.
struct SiteTile: View {
    let work: SiteWork

    @Environment(AppModel.self) private var model
    @Environment(\.siteMarks) private var marks

    var body: some View {
        let owned = marks.owns(work)
        Button { model.push(owned ? .work(work.productId!) : work.page) } label: {
            VStack(alignment: .leading, spacing: 1) {
                SiteCover(url: work.cover, shape: work.shape)
                    .overlay(alignment: .topLeading) { if owned { OwnedBadge() } }
                    .overlay(alignment: .bottomLeading) {
                        if let rank = work.rank {
                            Text("\(rank)")
                                .font(.system(size: 40, weight: .heavy))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.5), radius: 5, y: 1)
                                .padding(.leading, 9)
                        }
                    }
                    .padding(.bottom, 7)
                Text(work.title).fontWeight(.medium)
                Text(work.credit.isEmpty ? " " : work.credit).foregroundStyle(.secondary)
                PriceLine(price: work.price)
            }
            .lineLimit(1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(work.title)
        .modifier(SiteWorkMenu(work: work))
    }
}

/// Place, small cover, title, credits and both prices, for the ranking on
/// the discover page.
struct SiteRankRow: View {
    let work: SiteWork

    @Environment(AppModel.self) private var model
    @Environment(\.siteMarks) private var marks

    static let height: CGFloat = 76

    var body: some View {
        let owned = marks.owns(work)
        Button { model.push(owned ? .work(work.productId!) : work.page) } label: {
            HStack(spacing: 12) {
                RankNumber(rank: work.rank!)
                SiteCover(url: work.cover, shape: work.shape, cornerRadius: 6).frame(width: Self.coverWidth(work.site))
                VStack(alignment: .leading, spacing: 2) {
                    Text(work.title).fontWeight(.medium)
                    Text(work.credit).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        PriceLine(price: work.price, showsRegular: true)
                        if owned { Label("已有", systemImage: "checkmark").font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(work.title)
        .modifier(SiteWorkMenu(work: work))
    }

    static func coverWidth(_ site: Catalog) -> CGFloat { site == .fanza ? 46 : 84 }
}

struct RankNumber: View {
    let rank: Int

    var body: some View {
        Text("\(rank)")
            .font(.title3.bold().monospacedDigit())
            .foregroundStyle(rank <= 3 ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.secondary))
            .frame(width: 24)
    }
}

/// The price, and when discounted the rate; a blank line without one, to
/// keep tiles even.
private struct PriceLine: View {
    let price: SiteWork.Price?
    /// Off in tiles, too narrow for both prices.
    var showsRegular = false

    var body: some View {
        HStack(spacing: 5) {
            if let price {
                Text("\(Formatting.count(price.current)) 円").fontWeight(.semibold).foregroundStyle(Color.seal)
                if showsRegular, let regular = price.regular {
                    Text("\(Formatting.count(regular)) 円").strikethrough().foregroundStyle(.secondary)
                }
                if let discount = price.discount {
                    Text("\(discount)%OFF")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .background(.red, in: .rect(cornerRadius: 3))
                }
            } else {
                Text(" ")
            }
        }
    }
}

private struct SiteWorkMenu: ViewModifier {
    let work: SiteWork

    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @Environment(\.siteMarks) private var marks

    func body(content: Content) -> some View {
        content.contextMenu {
            if let productId = work.productId {
                let wanted = marks.wants(work)
                Button(wanted ? "移出心愿单" : "加入心愿单", systemImage: wanted ? "bookmark.slash" : "bookmark") {
                    model.setWanted(!wanted, WantedWork(
                        productId: productId, title: work.title, circle: work.circle, coverUrl: work.cover.absoluteString, addedAt: .now
                    ), database: database)
                }
                Button("复制编号", systemImage: "doc.on.doc") { model.copyNumber(productId) }
            }
            Link(destination: work.link) { Label("在 \(work.site.label) 中打开", systemImage: "safari") }
        }
    }
}

/// Where a tile goes while its list loads, the same size, so nothing moves
/// when the works arrive.
private struct SiteTilePlaceholder: View {
    let shape: CoverShape

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.imageBackground)
                .aspectRatio(shape.aspectRatio, contentMode: .fit)
                .padding(.bottom, 7)
            Group {
                Text("作品标题作品")
                Text("社团 · 声优")
                Text("0,000 円")
            }
            .lineLimit(1)
            .redacted(reason: .placeholder)
        }
    }
}

/// The start of a site's list in a row, blank tiles while it loads.
struct SiteShelf: View {
    let title: String
    let list: SiteList
    let open: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.state(of: list)
        let shape = list.site.coverShape
        Shelf(title: title, open: open) {
            Group {
                if state.works.isEmpty {
                    ForEach(0..<8, id: \.self) { _ in SiteTilePlaceholder(shape: shape) }
                } else {
                    ForEach(state.works) { SiteTile(work: $0) }
                }
            }
            .frame(width: shape == .poster ? 122 : 160)
        }
        .overlay { if state.failed { SiteRetryButton(list: list) } }
    }
}

/// Over the blanks of a list that failed to load.
struct SiteRetryButton: View {
    let list: SiteList

    @Environment(AppModel.self) private var model

    var body: some View {
        Button("加载失败，点此重试", systemImage: "arrow.clockwise") { Task { await model.refresh([list]) } }
            .help(model.state(of: list).error ?? "")
    }
}

/// A site's list as a wall of covers, loading on as its end scrolls in. It
/// sits in the page's own scroll view, under whatever heads it.
struct SiteGrid: View {
    let list: SiteList

    @Environment(AppModel.self) private var model
    /// Saved only along with a token, so it alone tells the server is set.
    @AppStorage(TonariServer.urlKey) private var serverAddress = ""

    private struct Load: Equatable {
        let list: SiteList
        let server: String
    }

    var body: some View {
        let state = model.state(of: list)
        let shape = list.site.coverShape
        VStack(spacing: 20) {
            if serverAddress.isEmpty {
                ServerPrompt(site: list.site)
            } else if state.failed {
                LoadFailed(error: state.error!) { await model.refresh([list]) }
            } else if state.foundNothing {
                ContentUnavailableView("没有作品", systemImage: "tray")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: shape == .poster ? 122 : 160), spacing: 18, alignment: .top)], spacing: 22) {
                    if state.waiting {
                        ForEach(0..<15, id: \.self) { _ in SiteTilePlaceholder(shape: shape) }
                    } else {
                        ForEach(state.works) { work in
                            SiteTile(work: work).onAppear {
                                if work.id == state.works.last!.id { Task { await model.loadMore(list) } }
                            }
                        }
                    }
                }
                if state.loading && !state.waiting { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: Load(list: list, server: serverAddress)) {
            guard !serverAddress.isEmpty else { return }
            await model.load([list])
        }
    }
}

/// Fetches a list again, where the phone pulls down.
struct RefreshButton: View {
    let action: () async -> Void

    @AppStorage(TonariServer.urlKey) private var serverAddress = ""

    var body: some View {
        Button("刷新", systemImage: "arrow.clockwise") { Task { await action() } }
            .keyboardShortcut("r")
            .disabled(serverAddress.isEmpty)
    }
}

struct LoadFailed: View {
    let error: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("加载失败", systemImage: "wifi.exclamationmark")
        } description: {
            Text(error)
        } actions: {
            Button("重试") { Task { await retry() } }
        }
    }
}

/// Stands in for a site's works until a server is set.
struct ServerPrompt: View {
    let site: Catalog

    @Environment(MainWindow.self) private var window
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ContentUnavailableView {
            Label("先设置服务器", systemImage: "server.rack")
        } description: {
            Text("\(site.label) 上的作品经 Tonari 服务器读取")
        } actions: {
            Button("设置服务器…") {
                window.settingsTab = .server
                openSettings()
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
    }
}
