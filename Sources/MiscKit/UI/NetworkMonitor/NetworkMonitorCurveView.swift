import Charts
import MiscKitCore
import SwiftUI

// MARK: - 模型

struct NetworkMonitorCurvePoint: Identifiable, Equatable, Sendable {
    let start: Int
    let bytes: TrafficBytes
    /// 名义桶宽（60 / 120 / 600 秒），用于时间范围与 App 明细查询。
    let seconds: Int
    /// 当前未结束的桶按实际经过秒数算速率，避免速率突然变低。
    let effectiveSeconds: Int

    var id: Int { start }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(start)) }
    var rate: Double { Double(bytes.total) / Double(max(effectiveSeconds, 1)) }
}

struct NetworkMonitorCurveApp: Identifiable, Equatable, Sendable {
    let identity: TrafficAppIdentity
    let bytes: TrafficBytes

    var id: String { identity.key }
}

@MainActor
@Observable
final class NetworkMonitorCurveModel {
    enum Window: String, CaseIterable {
        case hour
        case sixHours
        case day

        var title: String {
            switch self {
            case .hour: return L10n.NetworkMonitor.Curve.hour
            case .sixHours: return L10n.NetworkMonitor.Curve.sixHours
            case .day: return L10n.NetworkMonitor.Curve.day
            }
        }

        var span: TimeInterval {
            switch self {
            case .hour: return 3600
            case .sixHours: return 6 * 3600
            case .day: return 86_400
            }
        }

        /// 每个聚合桶的秒数：1 小时 1 分钟、6 小时 2 分钟、24 小时 10 分钟。
        var bucketSeconds: Int {
            switch self {
            case .hour: return 60
            case .sixHours: return 120
            case .day: return 600
            }
        }
    }

    var window: Window = .hour {
        didSet {
            guard oldValue != window else { return }
            reset()
            reload()
        }
    }

    /// 曲线、点击选点、统计与下方 App 明细共用的聚合桶；画出来的每一格就是可点选单元。
    private(set) var points: [NetworkMonitorCurvePoint] = []
    private(set) var loaded = false
    /// 点击后固定选中的桶起点；鼠标移走不消失，滚出窗口后才回落到最新有流量的桶。
    private(set) var selectedStart: Int? {
        didSet {
            guard oldValue != selectedStart else { return }
            loadSelectedApps()
        }
    }
    private(set) var selectedApps: [NetworkMonitorCurveApp] = []
    /// 鼠标在曲线上移动时的最近桶：只画悬浮态，不改变下方选中明细，点击后才固定选中。
    private(set) var hoverStart: Int?

    private var slowTick = 0
    @ObservationIgnored private var appLoadGeneration = 0
    @ObservationIgnored private var loadedAppStart: Int?

    var selectedPoint: NetworkMonitorCurvePoint? {
        guard let selectedStart else { return nil }
        return points.first { $0.start == selectedStart }
    }

    var hoverPoint: NetworkMonitorCurvePoint? {
        guard let hoverStart else { return nil }
        return points.first { $0.start == hoverStart }
    }

    var totalBytes: TrafficBytes {
        var total = TrafficBytes()
        for point in points { total += point.bytes }
        return total
    }

    var peakRate: Double {
        points.map(\.rate).max() ?? 0
    }

    var averageRate: Double {
        Double(totalBytes.total) / window.span
    }

    func reload() {
        let window = self.window
        guard let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            points = []
            loaded = true
            selectedStart = nil
            selectedApps = []
            loadedAppStart = nil
            return
        }
        // 三档都从持久化分钟表读数：1 小时 1 分钟/格（60 点）、6 小时 2 分钟/格、24 小时 10 分钟/格。
        // runtime.query 查询前会先把未落盘的增量写进库，所以当前这一分钟也是实时的。
        let bucketSeconds = window.bucketSeconds
        let now = Int(Date().timeIntervalSince1970)
        let end = ((max(now, 1) - 1) / bucketSeconds + 1) * bucketSeconds
        let start = end - Int(window.span)
        let minutesPerBucket = max(1, bucketSeconds / 60)
        runtime.query { db in
            db.minuteSeries(from: start, to: end)
        } completion: { [weak self] map in
            guard let self, self.window == window else { return }
            var pts: [NetworkMonitorCurvePoint] = []
            pts.reserveCapacity(Int(window.span) / bucketSeconds)
            var ts = start
            while ts < end {
                var bytes = TrafficBytes()
                for offset in 0..<minutesPerBucket {
                    if let slice = map[ts + offset * 60] { bytes += slice }
                }
                let effective = max(1, min(ts + bucketSeconds, now) - ts)
                pts.append(NetworkMonitorCurvePoint(start: ts,
                                                    bytes: bytes,
                                                    seconds: bucketSeconds,
                                                    effectiveSeconds: effective))
                ts += bucketSeconds
            }
            self.apply(pts)
        }
    }

    /// 曲线页可见时的轻量刷新：1 小时每 5 秒补一次，6 小时 / 24 小时约每分钟补一次。
    func tick() {
        switch window {
        case .hour:
            reload()
        case .sixHours, .day:
            slowTick += 1
            if slowTick >= 12 {
                slowTick = 0
                reload()
            }
        }
    }

    /// 点击曲线时选中离点击时间最近的桶；选中后固定，不随鼠标移走消失。
    func selectNearest(to date: Date) {
        guard let best = nearestPoint(to: date), selectedStart != best.start else { return }
        selectedStart = best.start
    }

    /// 悬浮只更新曲线上的悬浮态；鼠标移走后清掉。
    func hover(at date: Date?) {
        guard let date, let best = nearestPoint(to: date) else {
            if hoverStart != nil { hoverStart = nil }
            return
        }
        if hoverStart != best.start { hoverStart = best.start }
    }

    private func nearestPoint(to date: Date) -> NetworkMonitorCurvePoint? {
        guard !points.isEmpty else { return nil }
        let target = date.timeIntervalSince1970
        var best = points[0]
        var bestDelta = abs(Double(best.start) - target)
        for point in points.dropFirst() {
            let delta = abs(Double(point.start) - target)
            if delta < bestDelta {
                best = point
                bestDelta = delta
            }
        }
        return best
    }

    private func reset() {
        appLoadGeneration += 1
        points = []
        slowTick = 0
        selectedStart = nil
        selectedApps = []
        loadedAppStart = nil
        hoverStart = nil
        loaded = false
    }

    private func apply(_ pts: [NetworkMonitorCurvePoint]) {
        points = pts
        loaded = true
        if let hoverStart, !pts.contains(where: { $0.start == hoverStart }) {
            self.hoverStart = nil
        }
        if let selectedStart, pts.contains(where: { $0.start == selectedStart }) {
            // 选中的桶还在窗口内：保持选中；若是正在累计的桶，明细也跟着刷新。
            loadSelectedApps()
            return
        }
        let pick = pts.last(where: { $0.bytes.total > 0 }) ?? pts.last
        if selectedStart != pick?.start {
            selectedStart = pick?.start
        } else if selectedStart == nil {
            selectedApps = []
            loadedAppStart = nil
        }
    }

    private func loadSelectedApps() {
        appLoadGeneration += 1
        let generation = appLoadGeneration
        guard let selectedStart, let point = points.first(where: { $0.start == selectedStart }),
              let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            selectedApps = []
            loadedAppStart = nil
            return
        }
        let window = self.window
        // 起止都对齐整分钟；按整个桶区间查 minute_app（1 分钟 / 2 分钟 / 10 分钟桶通用）。
        let from = point.start
        let to = point.start + point.seconds
        if loadedAppStart != selectedStart {
            selectedApps = []
            loadedAppStart = selectedStart
        }
        let selected = selectedStart
        runtime.query { db in
            let rows = db.appsBetween(from: from, to: to)
            guard !rows.isEmpty else { return [NetworkMonitorCurveApp]() }
            let ids = db.identities()
            return rows.map { row in
                let key = row.key
                let identity = ids[key] ?? TrafficAppIdentity(key: key, name: key, kind: .cli, bundleID: nil, path: "")
                return NetworkMonitorCurveApp(identity: identity, bytes: row.bytes)
            }
        } completion: { [weak self] rows in
            guard let self,
                  self.appLoadGeneration == generation,
                  self.selectedStart == selected,
                  self.window == window else { return }
            if self.selectedApps != rows { self.selectedApps = rows }
        }
    }
}

// MARK: - 曲线页

struct NetworkMonitorCurveView: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var model = NetworkMonitorCurveModel()

    var body: some View {
        let _ = appLanguage
        VStack(spacing: Layout.Spacing.s) {
            topBar
            if !model.loaded {
                Spacer(minLength: 0)
            } else if model.totalBytes.total == 0 {
                emptyCard
            } else {
                chartCard
                selectionBar
                appsSection
            }
        }
        .onAppear {
            if !model.loaded { model.reload() }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                // 面板收起后视图仍挂在启动器里；不重新查库、不重画 Chart。
                guard NetworkMonitorRuntime.shared.workspaceVisible else { continue }
                model.tick()
            }
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: Layout.Spacing.m) {
            ChipGroup(items: NetworkMonitorCurveModel.Window.allCases,
                      title: { $0.title },
                      isOn: { $0 == model.window },
                      action: { model.window = $0 })
            Spacer(minLength: 0)
            statItem(L10n.NetworkMonitor.Curve.peak, TrafficFormat.rate(model.peakRate))
            statItem(L10n.NetworkMonitor.Curve.average, TrafficFormat.rate(model.averageRate))
            statItem(L10n.NetworkMonitor.Curve.total, TrafficFormat.bytes(Double(model.totalBytes.total)))
        }
        .frame(height: 30)
    }

    private func statItem(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Type.micro)
                .foregroundStyle(Theme.textBody)
            Text(value)
                .font(Type.label.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(Type.panel)
                .foregroundStyle(Theme.secondaryText)
            Text(L10n.NetworkMonitor.Curve.empty)
                .font(Type.body.weight(.medium))
                .foregroundStyle(Theme.rowText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .networkMonitorSurface()
    }

    private var xDomain: ClosedRange<Date> {
        let first = model.points.first?.date ?? Date()
        let fallbackEnd = first.addingTimeInterval(TimeInterval(model.window.bucketSeconds))
        guard let last = model.points.last else { return first...fallbackEnd }
        let end = last.date.addingTimeInterval(TimeInterval(model.window.bucketSeconds))
        return end > first ? first...end : first...fallbackEnd
    }

    /// 动态 X 轴刻度：按当前数据跨度选步长，目标 6–8 个整点/整分刻度；数据刚开始少时自动收紧。
    private var axisTicks: [Date] {
        guard let first = model.points.first?.date, let last = model.points.last?.date else { return [] }
        let span = last.timeIntervalSince(first)
        guard span > 0 else { return [first] }
        let rawStep = span / 6
        let steps: [TimeInterval] = [60, 120, 300, 600, 900, 1200, 1800, 3600,
                                     7200, 10800, 14400, 21600, 28800, 43200]
        let step = steps.first { $0 >= rawStep } ?? 43_200
        let offset = Double(TimeZone.current.secondsFromGMT(for: first))
        var tick = ceil((first.timeIntervalSince1970 + offset) / step) * step - offset
        let limit = last.timeIntervalSince1970 + 0.5
        var ticks: [Date] = []
        while tick <= limit {
            ticks.append(Date(timeIntervalSince1970: tick))
            tick += step
        }
        if ticks.count < 2 { ticks = [first, last] }
        var seen = Set<String>()
        return ticks.filter { seen.insert(NetworkMonitorText.clock($0)).inserted }
    }

    private var chartCard: some View {
        Chart {
            ForEach(model.points) { point in
                AreaMark(
                    x: .value("Time", point.date),
                    y: .value("Rate", point.rate)
                )
                .foregroundStyle(Theme.trafficDownload.opacity(0.14))
                .interpolationMethod(.monotone)
                LineMark(
                    x: .value("Time", point.date),
                    y: .value("Rate", point.rate)
                )
                .foregroundStyle(Theme.trafficDownload)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .interpolationMethod(.monotone)
            }
            if let hover = model.hoverPoint, hover.start != model.selectedStart {
                RuleMark(x: .value("Time", hover.date))
                    .foregroundStyle(Theme.hairline.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                PointMark(
                    x: .value("Time", hover.date),
                    y: .value("Rate", hover.rate)
                )
                .symbol {
                    Circle()
                        .fill(Theme.inkInverted)
                        .frame(width: 8, height: 8)
                        .overlay {
                            Circle().strokeBorder(Theme.trafficDownload, lineWidth: 1.5)
                        }
                }
            }
            if let selected = model.selectedPoint {
                RuleMark(x: .value("Time", selected.date))
                    .foregroundStyle(Theme.hairline)
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
                PointMark(
                    x: .value("Time", selected.date),
                    y: .value("Rate", selected.rate)
                )
                .foregroundStyle(Theme.trafficDownload)
                .symbolSize(26)
            }
        }
        .chartXAxis {
            AxisMarks(values: axisTicks) { value in
                AxisGridLine()
                    .foregroundStyle(Theme.hairline.opacity(0.4))
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(NetworkMonitorText.clock(date))
                            .font(Type.micro)
                            .foregroundStyle(Theme.textBody)
                    }
                }
            }
        }
        .chartYAxis(.hidden)
        .chartXScale(domain: xDomain)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            if let date: Date = proxy.value(atX: location.x) {
                                model.hover(at: date)
                            }
                        case .ended:
                            model.hover(at: nil)
                        }
                    }
                    .gesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                guard let date: Date = proxy.value(atX: value.location.x) else { return }
                                model.selectNearest(to: date)
                            }
                    )
            }
        }
        .environment(\.locale, NetworkMonitorText.locale)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: 168)
        .networkMonitorSurface()
    }

    @ViewBuilder
    private var selectionBar: some View {
        if let point = model.selectedPoint {
            HStack(alignment: .firstTextBaseline, spacing: Layout.Spacing.s) {
                Text(L10n.NetworkMonitor.Curve.selected(
                    time: NetworkMonitorText.rangeTitle(start: point.start, seconds: point.seconds),
                    total: TrafficFormat.bytes(Double(point.bytes.total))))
                    .font(Type.label.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Text(L10n.NetworkMonitor.Curve.selectedDetail(
                    down: TrafficFormat.bytes(Double(point.bytes.rx)),
                    up: TrafficFormat.bytes(Double(point.bytes.tx))))
                    .font(Type.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(height: 20)
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.NetworkMonitor.Curve.activeApps)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            Group {
                if model.selectedApps.isEmpty {
                    Text(L10n.NetworkMonitor.Curve.noAppDetail)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(model.selectedApps) { app in
                                HStack(spacing: 6) {
                                    NetworkMonitorAppIcon(identity: app.identity, size: 15)
                                    Text(app.identity.displayName)
                                        .font(Type.label)
                                        .foregroundStyle(Theme.rowText)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(TrafficFormat.bytes(Double(app.bytes.total)))
                                        .font(Type.label)
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.textBody)
                                }
                                .frame(height: 22)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.visible)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
            .networkMonitorSurface()
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}