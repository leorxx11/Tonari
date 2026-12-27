import Charts
import SwiftUI
import TonariCore

/// Playing time from the logs the players write every few seconds, one
/// catalog at a time.
struct ListenStatsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDatabase) private var database
    @State private var catalog = Catalog.dlsite
    @State private var stats: ListenStats?
    @State private var selectedDay: Date?
    @State private var isWide = true

    var body: some View {
        ScrollView {
            if let stats, !stats.isEmpty {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 14) {
                        total("累计", stats.totalMs)
                        total("本周", stats.weekMs)
                        total("本月", stats.monthMs)
                    }
                    daily(stats)
                    let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
                    layout {
                        ranking("作品", stats.topWorks.map { .init(id: $0.item.productId, title: $0.item.displayTitle, ms: $0.ms, work: $0.item) }) {
                            model.push(.work($0))
                        }
                        ranking(WorkChip.Kind.voiceActor.label(catalog), stats.topVoiceActors.map { .init(id: $0.item, title: $0.item, ms: $0.ms) }) {
                            model.push(database.route(to: $0, in: LibraryStats.Category(.voiceActor, catalog)))
                        }
                        ranking(WorkChip.Kind.circle.label(catalog), stats.topCircles.map { .init(id: $0.item, title: $0.item, ms: $0.ms) }) {
                            model.push(.chip(WorkChip(.circle, $0)))
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 760 } action: { isWide = $0 }
        .overlay {
            if let stats, stats.isEmpty { ContentUnavailableView("还没有播放记录", systemImage: "chart.bar") }
        }
        .navigationTitle("播放统计")
        .toolbar {
            Picker("类型", selection: $catalog) {
                ForEach(Catalog.allCases, id: \.self) { Text($0.label) }
            }
            .pickerStyle(.segmented)
        }
        .task(id: catalog) {
            await database.observe({ [catalog] db in try ListenStats.fetch(catalog, db) }) { stats = $0 }
        }
    }

    private func total(_ label: String, _ ms: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(Formatting.listening(ms: ms)).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quinary, in: .rect(cornerRadius: 12))
    }

    private func daily(_ stats: ListenStats) -> some View {
        let selected = selectedDay.flatMap { day in stats.daily.first { Calendar.current.isDate($0.date, inSameDayAs: day) } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近 \(ListenStats.dailyWindow) 天").font(.title3.bold())
                Spacer()
                if let selected {
                    Text("\(selected.date.formatted(.dateTime.month().day())) · \(Formatting.listening(ms: selected.ms))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Chart(stats.daily) { day in
                BarMark(x: .value("日期", day.date, unit: .day), y: .value("分钟", Double(day.ms) / 60_000))
                    .foregroundStyle(Color.seal.opacity(selected == nil || selected?.date == day.date ? 1 : 0.4))
                    .cornerRadius(2)
            }
            .chartXSelection(value: $selectedDay)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(Int(value.as(Double.self)!)) 分") }
                }
            }
            .frame(height: 180)
        }
    }

    private struct Ranked: Identifiable {
        let id: String
        let title: String
        let ms: Int
        var work: Work?
    }

    private func ranking(_ title: String, _ rows: [Ranked], open: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.bold()).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button { open(row.id) } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 16)
                        if let work = row.work {
                            WorkArtwork(work: work).frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 4))
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(row.title)
                                Spacer(minLength: 8)
                                Text(Formatting.listening(ms: row.ms)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .layoutPriority(1)
                            }
                            .lineLimit(1)
                            ProgressView(value: Double(row.ms), total: Double(rows[0].ms)).tint(.secondary).controlSize(.small)
                        }
                    }
                    .frame(height: 46)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
