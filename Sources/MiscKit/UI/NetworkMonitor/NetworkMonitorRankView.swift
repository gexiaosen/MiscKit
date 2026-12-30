import MiscKitCore
import SwiftUI

// MARK: - 模型

struct NetworkMonitorProcessRow: Identifiable, Sendable {
    let name: String
    let bytes: TrafficBytes
    var id: String { name }
}

private struct NetworkMonitorDetailResult: Sendable {
    let hourly: [TrafficBytes]
    let dailyDays: [String]
    let daily: [TrafficBytes]
    let processes: [NetworkMonitorProcessRow]
}

@MainActor
@Observable
final class NetworkMonitorRankModel {
    var period: NetworkMonitorPeriod = .today {
        didSet {
            guard oldValue != period else { return }
            refresh()
        }
    }
    var selectedDate = Date()

    private(set) var rows: [TrafficAppTotal] = []
    private(set) var selectedKey: String?
    private(set) var from = ""
    private(set) var to = ""
    private(set) var hourly: [TrafficBytes] = []
    private(set) var dailyDays: [String] = []
    private(set) var daily: [TrafficBytes] = []
    private(set) var processes: [NetworkMonitorProcessRow] = []
    private(set) var loaded = false

    /// 详情查询的请求号与目标：点选 App、切区间时只认最后一次返回，旧结果不许覆盖列表头下的新 App。
    private var detailGeneration = 0
    private var detailKey: String?
    private var detailPeriod: NetworkMonitorPeriod?
    private var detailFrom = ""
    private var detailTo = ""

    var selectedRow: TrafficAppTotal? {
        guard let selectedKey else { return nil }
        return rows.first { $0.identity.key == selectedKey }
    }

    var total: TrafficBytes {
        NetworkMonitorText.sum(rows)
    }

    func start() {
        guard !loaded else { return }
        refresh()
    }

    func pick(_ date: Date) {
        selectedDate = date
        let key = TrafficDay.key(date)
        if period != .day(key) {
            period = .day(key)
        }
    }

    func choose(_ preset: NetworkMonitorPeriod) {
        switch preset {
        case .yesterday:
            selectedDate = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        default:
            selectedDate = Date()
        }
        if period != preset {
            period = preset
        }
    }

    func select(_ key: String) {
        guard selectedKey != key else { return }
        selectedKey = key
        loadDetail()
    }

    func refresh() {
        let period = self.period
        guard let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            rows = []
            selectedKey = nil
            from = ""
            to = ""
            clearDetail()
            detailKey = nil
            detailPeriod = nil
            loaded = true
            return
        }
        runtime.rank(period: period) { [weak self] snapshot in
            guard let self else { return }
            self.rows = snapshot.rows
            self.from = snapshot.from
            self.to = snapshot.to
            self.loaded = true
            let keys = Set(snapshot.rows.map(\.identity.key))
            if let key = self.selectedKey, keys.contains(key) {
                self.loadDetail()
            } else {
                self.selectedKey = snapshot.rows.first?.identity.key
                if self.selectedKey == nil {
                    self.detailGeneration += 1
                    self.detailKey = nil
                    self.detailPeriod = nil
                    self.clearDetail()
                } else {
                    self.loadDetail()
                }
            }
        }
    }

    private func clearDetail() {
        hourly = []
        dailyDays = []
        daily = []
        processes = []
    }

    private func loadDetail() {
        detailGeneration += 1
        let generation = detailGeneration
        guard let row = selectedRow, let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            clearDetail()
            return
        }
        let key = row.identity.key
        let from = self.from
        let to = self.to
        let period = self.period
        let singleDay = period.isSingleDay
        // 换了 App 或区间先把旧图清掉，别出现「新标题配旧图」。
        if detailKey != key || detailPeriod != period || detailFrom != from || detailTo != to {
            clearDetail()
            detailKey = key
            detailPeriod = period
            detailFrom = from
            detailTo = to
        }
        runtime.query { db in
            let isBucket = key == TrafficAppIdentity.otherKey || key == TrafficAppIdentity.unrecordedKey
            guard !isBucket else {
                return NetworkMonitorDetailResult(hourly: [], dailyDays: [], daily: [],
                                                  processes: [])
            }
            if singleDay {
                let hourly = db.hourly(app: key, day: from)
                let proc = db.processes(app: key, from: from, to: to)
                return NetworkMonitorDetailResult(
                    hourly: hourly, dailyDays: [], daily: [],
                    processes: proc.map { NetworkMonitorProcessRow(name: $0.name, bytes: $0.bytes) })
            }
            var keys: [String] = []
            if let start = TrafficDay.date(from) {
                var cursor = start
                let calendar = Calendar.current
                while keys.count < 60 {
                    let key = TrafficDay.key(cursor)
                    keys.append(key)
                    if key >= to { break }
                    guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                    cursor = next
                }
            }
            let map = db.appDays(app: key, from: from, to: to)
            let daily = keys.map { map[$0] ?? TrafficBytes() }
            let proc = db.processes(app: key, from: from, to: to)
            return NetworkMonitorDetailResult(
                hourly: [], dailyDays: keys, daily: daily,
                processes: proc.map { NetworkMonitorProcessRow(name: $0.name, bytes: $0.bytes) })
        } completion: { [weak self] result in
            guard let self, self.detailGeneration == generation else { return }
            self.hourly = result.hourly
            self.dailyDays = result.dailyDays
            self.daily = result.daily
            self.processes = result.processes
        }
    }
}

extension NetworkMonitorRuntime {
    var takeIfRunning: NetworkMonitorRuntime? {
        isRunning ? self : nil
    }
}

// MARK: - 排行页

struct NetworkMonitorRankView: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var model = NetworkMonitorRankModel()
    @State private var runtime = NetworkMonitorRuntime.shared
    @State private var lastTodayTotal: TrafficBytes?

    var body: some View {
        let _ = appLanguage
        VStack(spacing: Layout.Spacing.s) {
            periodBar
            HStack(spacing: Layout.Spacing.s) {
                NetworkMonitorStatTile(title: L10n.NetworkMonitor.Rank.total,
                                       value: TrafficFormat.bytes(Double(model.total.total)))
                NetworkMonitorStatTile(title: L10n.NetworkMonitor.Rank.download,
                                       value: TrafficFormat.bytes(Double(model.total.rx)),
                                       color: Theme.trafficDownload)
                NetworkMonitorStatTile(title: L10n.NetworkMonitor.Rank.upload,
                                       value: TrafficFormat.bytes(Double(model.total.tx)),
                                       color: Theme.trafficUpload)
            }
            if !model.loaded {
                Spacer(minLength: 0)
            } else if model.rows.isEmpty {
                emptyCard
            } else {
                split
            }
        }
        .onAppear {
            model.start()
            lastTodayTotal = runtime.liveModel.latest.todayTotal
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                // 面板收起后视图仍挂在启动器里；不自动刷新，省掉无意义的列表重画。
                guard NetworkMonitorRuntime.shared.workspaceVisible else { continue }
                guard model.period == .today, runtime.isRunning else { continue }
                let latest = runtime.liveModel.latest.todayTotal
                if latest != lastTodayTotal {
                    lastTodayTotal = latest
                    model.refresh()
                }
            }
        }
    }

    // MARK: 时间范围

    private var periodBar: some View {
        HStack(spacing: Layout.Spacing.s) {
            HStack(spacing: 2) {
                ForEach(NetworkMonitorPeriod.presets, id: \.self) { preset in
                    ChipSegment(title: preset.title, isOn: model.period == preset) {
                        model.choose(preset)
                    }
                }
            }
            Spacer(minLength: 0)
            NetworkMonitorDatePicker(date: model.selectedDate, isOn: isCustomDay) { date in
                model.pick(date)
            }
        }
        .frame(height: 24)
    }

    private var isCustomDay: Bool {
        if case .day = model.period { return true }
        return false
    }

    // MARK: 内容

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.bar.xaxis")
                .font(Type.panel)
                .foregroundStyle(Theme.secondaryText)
            Text(L10n.NetworkMonitor.Rank.empty)
                .font(Type.body.weight(.medium))
                .foregroundStyle(Theme.rowText)
            Text(L10n.NetworkMonitor.Rank.emptyHint)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .multilineTextAlignment(.center)
        }
        .padding(Layout.Spacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .networkMonitorSurface()
    }

    private var split: some View {
        HStack(alignment: .top, spacing: Layout.Spacing.s) {
            listCard
            detailCard
                .frame(width: 222)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.NetworkMonitor.Rank.appList)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { row in
                        rankRow(row)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .networkMonitorSurface()
    }

    private func rankRow(_ row: TrafficAppTotal) -> some View {
        let selected = model.selectedKey == row.identity.key
        let grand = model.total.total
        let share = grand > 0 ? Double(row.bytes.total) / Double(grand) : 0
        return Button {
            model.select(row.identity.key)
        } label: {
            HStack(spacing: 6) {
                NetworkMonitorAppIcon(identity: row.identity, size: 16)
                Text(row.identity.displayName)
                    .font(Type.label.weight(selected ? .semibold : .regular))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(TrafficFormat.bytes(Double(row.bytes.total)))
                    .font(Type.label)
                    .monospacedDigit()
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Text(TrafficFormat.percent(share))
                    .font(Type.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textBody)
                    .frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .background(selected ? Theme.multiSelectionFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let row = model.selectedRow {
                detailHeader(row)
                if row.identity.key == TrafficAppIdentity.otherKey {
                    detailHint(L10n.NetworkMonitor.Rank.otherDetail)
                } else if row.identity.key == TrafficAppIdentity.unrecordedKey {
                    detailHint(L10n.NetworkMonitor.Rank.unrecordedDetail)
                } else {
                    if model.period.isSingleDay, model.hourly.contains(where: { $0.total > 0 }) {
                        chartSection(title: L10n.NetworkMonitor.Rank.hourly, values: model.hourly)
                    } else if !model.period.isSingleDay, model.daily.contains(where: { $0.total > 0 }) {
                        chartSection(title: L10n.NetworkMonitor.Month.perDay, values: model.daily)
                    }
                    processSection
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .networkMonitorSurface()
    }

    private func detailHeader(_ row: TrafficAppTotal) -> some View {
        HStack(spacing: 6) {
            NetworkMonitorAppIcon(identity: row.identity, size: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.identity.displayName)
                    .font(Type.body.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Text(L10n.NetworkMonitor.Curve.selectedDetail(
                    down: TrafficFormat.bytes(Double(row.bytes.rx)),
                    up: TrafficFormat.bytes(Double(row.bytes.tx))))
                    .font(Type.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
        }
    }

    private func detailHint(_ text: String) -> some View {
        Text(text)
            .font(Type.label)
            .foregroundStyle(Theme.textBody)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func chartSection(title: String, values: [TrafficBytes]) -> some View {
        let titles: [String] = model.period.isSingleDay
            ? (0..<values.count).map { NetworkMonitorText.hourRange($0) }
            : model.dailyDays.map { NetworkMonitorText.dayTitle(key: $0) }
        return VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            NetworkMonitorBars(values: values, spacing: 2, cornerRadius: 1.5, titles: titles)
                .frame(height: 52)
            if model.period.isSingleDay {
                HStack {
                    Text("0")
                    Spacer()
                    Text("6")
                    Spacer()
                    Text("12")
                    Spacer()
                    Text("18")
                    Spacer()
                    Text("24")
                }
                .font(Type.micro)
                .foregroundStyle(Theme.textBody)
            } else if let first = model.dailyDays.first, let last = model.dailyDays.last {
                HStack {
                    Text(String(first.suffix(5)))
                    Spacer()
                    Text(String(last.suffix(5)))
                }
                .font(Type.micro)
                .foregroundStyle(Theme.textBody)
            }
        }
    }

    private var processSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(L10n.NetworkMonitor.Rank.processes)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                Spacer(minLength: 0)
                if !model.processes.isEmpty {
                    Text(L10n.NetworkMonitor.Rank.processesCount(model.processes.count))
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
            }
            if model.processes.isEmpty {
                Text(L10n.NetworkMonitor.Rank.noProcesses)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.processes) { proc in
                            HStack(spacing: 4) {
                                Text(proc.name)
                                    .font(Type.meta)
                                    .foregroundStyle(Theme.rowText)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(TrafficFormat.bytes(Double(proc.bytes.total)))
                                    .font(Type.meta)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textBody)
                            }
                            .frame(height: 18)
                        }
                    }
                }
            }
        }
    }
}