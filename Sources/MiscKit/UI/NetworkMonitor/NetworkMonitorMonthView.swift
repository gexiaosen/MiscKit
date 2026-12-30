import MiscKitCore
import SwiftUI

// MARK: - 模型

private struct NetworkMonitorMonthResult: Sendable {
    let daily: [TrafficBytes]
    let total: TrafficBytes
    let previousTotal: TrafficBytes
    let rows: [TrafficAppTotal]
}

@MainActor
@Observable
final class NetworkMonitorMonthModel {
    private(set) var anchor: Date = NetworkMonitorMonthModel.monthStart(Date())
    private(set) var dayCount: Int = 30
    private(set) var daily: [TrafficBytes] = []
    private(set) var total = TrafficBytes()
    private(set) var previousTotal = TrafficBytes()
    private(set) var topApps: [TrafficAppTotal] = []
    private(set) var loaded = false

    static func monthStart(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    var title: String {
        NetworkMonitorText.monthTitle(anchor)
    }

    /// 每日柱图的悬浮标题，和 `daily` 同源同序。
    var dayTitles: [String] {
        let calendar = Calendar.current
        return daily.indices.compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: anchor).map { NetworkMonitorText.dayTitle($0) }
        }
    }

    var canGoNext: Bool {
        anchor < Self.monthStart(Date())
    }

    /// 当前月按已过天数算日均，过去月份按整月天数算。
    var elapsedDays: Int {
        let calendar = Calendar.current
        if calendar.isDate(anchor, equalTo: Date(), toGranularity: .month) {
            return max(1, calendar.component(.day, from: Date()))
        }
        return max(1, dayCount)
    }

    var dailyAverage: Double {
        Double(total.total) / Double(elapsedDays)
    }

    var changeText: String? {
        guard previousTotal.total > 0 else { return nil }
        let delta = (Double(total.total) - Double(previousTotal.total)) / Double(previousTotal.total)
        let text = TrafficFormat.percent(delta)
        return delta > 0 ? "+\(text)" : text
    }

    func start() {
        guard !loaded else { return }
        reload()
    }

    func goPrevious() {
        guard let date = Calendar.current.date(byAdding: .month, value: -1, to: anchor) else { return }
        anchor = date
        reload()
    }

    func goNext() {
        guard canGoNext,
              let date = Calendar.current.date(byAdding: .month, value: 1, to: anchor) else { return }
        anchor = date
        reload()
    }

    func reload() {
        let calendar = Calendar.current
        let start = anchor
        guard let range = calendar.range(of: .day, in: .month, for: start),
              let previousStart = calendar.date(byAdding: .month, value: -1, to: start) else { return }
        dayCount = range.count
        let days = (0..<range.count).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map { TrafficDay.key($0) }
        }
        let from = days.first ?? TrafficDay.key(start)
        let to = days.last ?? from
        let prevDays = (0..<range.count).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: previousStart).map { TrafficDay.key($0) }
        }
        let prevFrom = prevDays.first ?? TrafficDay.key(previousStart)
        let prevTo = prevDays.last ?? prevFrom
        guard let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            daily = []
            total = TrafficBytes()
            previousTotal = TrafficBytes()
            topApps = []
            loaded = true
            return
        }
        runtime.query { db in
            let map = db.dayTotals(from: from, to: to)
            let values = days.map { map[$0] ?? TrafficBytes() }
            var total = TrafficBytes()
            for value in values { total += value }
            let prevMap = db.dayTotals(from: prevFrom, to: prevTo)
            var prevTotal = TrafficBytes()
            for value in prevMap.values { prevTotal += value }
            let rows = db.ranking(from: from, to: to)
            return NetworkMonitorMonthResult(daily: values, total: total, previousTotal: prevTotal, rows: rows)
        } completion: { [weak self] result in
            guard let self, self.anchor == start else { return }
            self.daily = result.daily
            self.total = result.total
            self.previousTotal = result.previousTotal
            self.topApps = result.rows
            self.loaded = true
        }
    }
}

// MARK: - 月报页

struct NetworkMonitorMonthView: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var model = NetworkMonitorMonthModel()

    var body: some View {
        let _ = appLanguage
        VStack(spacing: Layout.Spacing.s) {
            navBar
            if !model.loaded {
                Spacer(minLength: 0)
            } else if model.total.total == 0 {
                emptyCard
            } else {
                statsRow
                HStack(alignment: .top, spacing: Layout.Spacing.s) {
                    chartCard
                    topAppsCard
                        .frame(width: 258)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .onAppear { model.start() }
    }

    private var navBar: some View {
        HStack(spacing: Layout.Spacing.s) {
            Text(model.title)
                .font(Type.row.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            Spacer(minLength: 0)
            PanelTextButton(title: L10n.NetworkMonitor.Month.previousMonth) {
                model.goPrevious()
            }
            PanelTextButton(title: L10n.NetworkMonitor.Month.nextMonth, enabled: model.canGoNext) {
                model.goNext()
            }
        }
        .frame(height: 26)
    }

    private var statsRow: some View {
        HStack(spacing: Layout.Spacing.s) {
            NetworkMonitorStatTile(title: L10n.NetworkMonitor.Month.total,
                                   value: TrafficFormat.bytes(Double(model.total.total)))
            NetworkMonitorStatTile(title: L10n.NetworkMonitor.Month.dailyAverage,
                                   value: TrafficFormat.bytes(model.dailyAverage))
            NetworkMonitorStatTile(title: L10n.NetworkMonitor.Month.change,
                                   value: model.changeText ?? "—",
                                   color: changeColor)
        }
    }

    private var changeColor: Color {
        guard model.previousTotal.total > 0 else { return Theme.rowText }
        return model.total.total > model.previousTotal.total ? Theme.warningText : Theme.rowText
    }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(Type.panel)
                .foregroundStyle(Theme.secondaryText)
            Text(L10n.NetworkMonitor.Month.empty)
                .font(Type.body.weight(.medium))
                .foregroundStyle(Theme.rowText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .networkMonitorSurface()
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.NetworkMonitor.Month.perDay)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            NetworkMonitorBars(values: model.daily, spacing: 3, cornerRadius: 1.5, titles: model.dayTitles)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Text("1")
                Spacer()
                Text("\(model.dayCount / 2)")
                Spacer()
                Text("\(model.dayCount)")
            }
            .font(Type.micro)
            .foregroundStyle(Theme.textBody)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .networkMonitorSurface()
    }

    private var topAppsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.NetworkMonitor.Month.topApps)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.topApps.enumerated()), id: \.element.id) { index, row in
                        HStack(spacing: 6) {
                            Text("\(index + 1)")
                                .font(Type.micro)
                                .monospacedDigit()
                                .foregroundStyle(Theme.textBody)
                                .frame(width: 14, alignment: .trailing)
                            NetworkMonitorAppIcon(identity: row.identity, size: 16)
                            Text(row.identity.displayName)
                                .font(Type.label)
                                .foregroundStyle(Theme.rowText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(TrafficFormat.bytes(Double(row.bytes.total)))
                                .font(Type.label)
                                .monospacedDigit()
                                .foregroundStyle(Theme.rowText)
                                .lineLimit(1)
                        }
                        .frame(height: 24)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .networkMonitorSurface()
    }
}