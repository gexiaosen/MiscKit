import Charts
import MiscKitCore
import SwiftUI

// MARK: - 模型

struct NetworkMonitorCurvePoint: Identifiable, Equatable, Sendable {
    let start: Int
    let bytes: TrafficBytes
    let seconds: Int

    var id: Int { start }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(start)) }
    var rate: Double { Double(bytes.total) / Double(max(seconds, 1)) }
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
        case day

        var title: String {
            switch self {
            case .hour: return L10n.NetworkMonitor.Curve.hour
            case .day: return L10n.NetworkMonitor.Curve.day
            }
        }

        var span: TimeInterval { self == .hour ? 3600 : 86_400 }
    }

    var window: Window = .hour {
        didSet {
            guard oldValue != window else { return }
            selectedStart = nil
            didAutoSelect = false
            points = []
            chartPoints = []
            hourApps = [:]
            hourIdentities = [:]
            selectedApps = []
            loaded = false
            reload()
        }
    }

    private(set) var points: [NetworkMonitorCurvePoint] = []
    /// 画进 Chart 的降采样点：1 小时每 20 秒一个、24 小时每 5 分钟一个。
    /// 统计与选中仍按全量 `points` 算，避免 1440 点 × 2 个 Mark 把主线程拖住。
    private(set) var chartPoints: [NetworkMonitorCurvePoint] = []
    private(set) var loaded = false
    private(set) var selectedStart: Int? {
        didSet {
            guard oldValue != selectedStart else { return }
            loadSelectedApps()
        }
    }
    private(set) var selectedApps: [NetworkMonitorCurveApp] = []
    var chartSelection: Date? {
        didSet { syncSelection() }
    }

    private var didAutoSelect = false
    private var dayTick = 0
    @ObservationIgnored private var appLoadTask: Task<Void, Never>?
    /// 1 小时曲线直接用内存里 10 秒格的按 App 增量，和曲线点同源、不用查分钟表。
    @ObservationIgnored private var hourApps: [Int: [String: TrafficBytes]] = [:]
    @ObservationIgnored private var hourIdentities: [String: TrafficAppIdentity] = [:]

    var selectedPoint: NetworkMonitorCurvePoint? {
        guard let selectedStart else { return nil }
        return points.first { $0.start == selectedStart }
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
            return
        }
        if window == .hour {
            runtime.buckets { [weak self] buckets, identities in
                guard let self, self.window == .hour else { return }
                let sorted = buckets.sorted { $0.start < $1.start }
                var apps: [Int: [String: TrafficBytes]] = [:]
                for bucket in sorted where !bucket.apps.isEmpty {
                    apps[bucket.start] = bucket.apps
                }
                self.hourApps = apps
                self.hourIdentities = identities
                let pts = sorted.map { NetworkMonitorCurvePoint(start: $0.start, bytes: $0.iface, seconds: 10) }
                self.apply(pts)
                // 选中的若是还在长的最后一格，按 App 数也跟着刷新
                if self.selectedStart != nil { self.loadSelectedApps() }
            }
        } else {
            let end = (Int(Date().timeIntervalSince1970) / 60 + 1) * 60
            let start = end - 24 * 3600
            runtime.query { db in
                db.minuteSeries(from: start, to: end)
            } completion: { [weak self] map in
                guard let self, self.window == .day else { return }
                var pts: [NetworkMonitorCurvePoint] = []
                var ts = start
                while ts < end {
                    pts.append(NetworkMonitorCurvePoint(start: ts, bytes: map[ts] ?? TrafficBytes(), seconds: 60))
                    ts += 60
                }
                self.apply(pts)
                if self.selectedStart != nil { self.loadSelectedApps() }
            }
        }
    }

    /// 曲线页可见时的轻量刷新：1 小时每 5 秒补一次，24 小时约每分钟补一次。
    func tick() {
        if window == .hour {
            reload()
        } else {
            dayTick += 1
            if dayTick >= 12 {
                dayTick = 0
                reload()
            }
        }
    }

    private func apply(_ pts: [NetworkMonitorCurvePoint]) {
        points = pts
        chartPoints = Self.sample(pts, window: window)
        loaded = true
        if let selectedStart, pts.contains(where: { $0.start == selectedStart }) {
            return
        }
        if !didAutoSelect {
            didAutoSelect = true
            let pick = pts.last(where: { $0.bytes.total > 0 }) ?? pts.last
            selectedStart = pick?.start
            if selectedStart == nil { selectedApps = [] }
        } else {
            selectedStart = nil
        }
    }

    private func syncSelection() {
        guard let date = chartSelection else {
            guard didAutoSelect else { return }
            selectedStart = nil
            return
        }
        guard !points.isEmpty else { return }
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
        if selectedStart != best.start {
            selectedStart = best.start
        }
    }

    private static func sample(_ pts: [NetworkMonitorCurvePoint], window: Window) -> [NetworkMonitorCurvePoint] {
        let step = window == .hour ? 2 : 5
        guard pts.count > step else { return pts }
        var out: [NetworkMonitorCurvePoint] = []
        out.reserveCapacity(pts.count / step + 2)
        var index = 0
        while index < pts.count {
            out.append(pts[index])
            index += step
        }
        if let last = pts.last, out.last?.start != last.start {
            out.append(last)
        }
        return out
    }

    private func loadSelectedApps() {
        appLoadTask?.cancel()
        guard let selectedStart, let point = points.first(where: { $0.start == selectedStart }),
              let runtime = NetworkMonitorRuntime.shared.takeIfRunning else {
            selectedApps = []
            return
        }
        if window == .hour {
            // 曲线点是 10 秒格，按 App 明细落库是整分钟；1 小时内直接用同源的 10 秒格增量，选哪格就是哪 10 秒。
            let ids = hourIdentities
            let rows = (hourApps[selectedStart] ?? [:]).map { key, bytes in
                let identity = ids[key] ?? TrafficAppIdentity(key: key, name: key, kind: .cli, bundleID: nil, path: "")
                return NetworkMonitorCurveApp(identity: identity, bytes: bytes)
            }.sorted { $0.bytes.total > $1.bytes.total }
            if rows != selectedApps { selectedApps = rows }
            return
        }
        // 24 小时的点是整分钟格，查 minute_app 里这一分钟；分钟表 ts 是整分钟，不能拿 10 秒偏移去比。
        let from = point.start / 60 * 60
        let minuteEnd = from + 60
        let selected = selectedStart
        // 拖选时选中点会连续变；等手指停 80ms 再查库，别让一串查询排队。
        appLoadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            runtime.query { db in
                let rows = db.appsBetween(from: from, to: minuteEnd)
                guard !rows.isEmpty else { return [NetworkMonitorCurveApp]() }
                let ids = db.identities()
                return rows.map { row in
                    let key = row.key
                    let identity = ids[key] ?? TrafficAppIdentity(key: key, name: key, kind: .cli, bundleID: nil, path: "")
                    return NetworkMonitorCurveApp(identity: identity, bytes: row.bytes)
                }
            } completion: { [weak self] rows in
                guard let self, self.selectedStart == selected else { return }
                if self.selectedApps != rows { self.selectedApps = rows }
            }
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

    private var selectionBinding: Binding<Date?> {
        Binding(get: { model.chartSelection }, set: { new in
            guard model.chartSelection != new else { return }
            model.chartSelection = new
        })
    }

    private var chartCard: some View {
        Chart {
            ForEach(model.chartPoints) { point in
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
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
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
        .chartXSelection(value: selectionBinding)
        .chartXScale(domain: (model.points.first?.date ?? Date())...(model.points.last?.date ?? Date().addingTimeInterval(60)))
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
                    time: NetworkMonitorText.clock(point.date),
                    total: TrafficFormat.bytes(Double(point.bytes.total))))
                    .font(Type.label.weight(.medium))
                    .foregroundStyle(Theme.rowText)
                Spacer(minLength: 0)
                Text(L10n.NetworkMonitor.Curve.selectedDetail(
                    down: TrafficFormat.bytes(Double(point.bytes.rx)),
                    up: TrafficFormat.bytes(Double(point.bytes.tx))))
                    .font(Type.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textBody)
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
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .networkMonitorSurface()
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}