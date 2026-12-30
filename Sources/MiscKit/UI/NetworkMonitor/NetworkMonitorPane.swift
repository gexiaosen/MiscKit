import MiscKitCore
import SwiftUI

/// 流量监控工作区：顶部实时条（上下行速率 / 60 秒曲线 / 累计切换 / 正在用网三槽位）+ 排行 / 曲线 / 月报三页。
struct NetworkMonitorPane: View {
    static let contentHeight: CGFloat = 520

    enum Page: String, CaseIterable {
        case rank
        case curve
        case month

        var title: String {
            switch self {
            case .rank: return L10n.NetworkMonitor.Page.rank
            case .curve: return L10n.NetworkMonitor.Page.curve
            case .month: return L10n.NetworkMonitor.Page.month
            }
        }
    }

    @Environment(\.appLanguage) private var appLanguage
    @State private var runtime = NetworkMonitorRuntime.shared
    @State private var page: Page = .rank

    var body: some View {
        let _ = appLanguage
        VStack(spacing: Layout.Spacing.s) {
            NetworkMonitorLiveHeader()
            HStack(spacing: Layout.Spacing.s) {
                ChipGroup(items: Page.allCases, title: { $0.title }, isOn: { $0 == page }, action: { page = $0 })
                Spacer(minLength: 0)
                if let error = runtime.startError {
                    Text(L10n.NetworkMonitor.Settings.startFailed(error))
                        .font(Type.meta)
                        .foregroundStyle(Theme.errorText)
                        .lineLimit(1)
                } else if !runtime.liveModel.available {
                    Text(L10n.NetworkMonitor.Header.unavailable)
                        .font(Type.meta)
                        .foregroundStyle(Theme.warningText)
                        .lineLimit(1)
                }
            }
            .frame(height: 26)
            Group {
                switch page {
                case .rank: NetworkMonitorRankView()
                case .curve: NetworkMonitorCurveView()
                case .month: NetworkMonitorMonthView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .onAppear { runtime.setWorkspaceVisible(true) }
        .onDisappear { runtime.setWorkspaceVisible(false) }
    }
}

// MARK: - 顶部实时条

struct NetworkMonitorLiveHeader: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var liveModel = NetworkMonitorRuntime.shared.liveModel
    @State private var totalsTab: TrafficTotalsTab = .today

    var body: some View {
        let _ = appLanguage
        let live = liveModel.live
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: Layout.Spacing.m) {
                rateBlock(title: L10n.NetworkMonitor.Header.download,
                          value: live.rx,
                          color: Theme.trafficDownload)
                rateBlock(title: L10n.NetworkMonitor.Header.upload,
                          value: live.tx,
                          color: Theme.trafficUpload)
                sparkline(live.history)
                    .frame(maxWidth: .infinity)
                totalsBlock(live)
                    .frame(width: 168, alignment: .trailing)
            }
            activeRow(liveModel.slots.slots)
                .frame(height: 38)
        }
    }

    private func rateBlock(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            Text(TrafficFormat.rate(value))
                .font(Type.display.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(width: 136, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sparkline(_ history: [TrafficBytes]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.NetworkMonitor.Header.sparkline)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            NetworkMonitorBars(values: history, spacing: 1.5, cornerRadius: 1)
                .frame(height: 28)
        }
    }

    private func totalsBlock(_ live: TrafficLive) -> some View {
        let bytes = totals(for: live)
        return VStack(alignment: .trailing, spacing: 2) {
            ChipGroup(items: TrafficTotalsTab.allCases, title: { $0.title }, isOn: { $0 == totalsTab },
                      action: { totalsTab = $0 })
            Text(TrafficFormat.bytes(Double(bytes.total)))
                .font(Type.row.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func totals(for live: TrafficLive) -> TrafficBytes {
        switch totalsTab {
        case .today: return NetworkMonitorText.sum(live.today)
        case .sinceBoot: return NetworkMonitorText.sum(live.sinceBoot)
        case .all: return NetworkMonitorText.sum(live.allTime)
        }
    }

    @ViewBuilder
    private func activeRow(_ slots: [TrafficActiveSlots.Slot]) -> some View {
        if slots.isEmpty {
            Text(L10n.NetworkMonitor.Header.activeEmpty)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .networkMonitorSurface(cornerRadius: Layout.Metric.tileCornerRadius)
        } else {
            HStack(spacing: Layout.Spacing.s) {
                ForEach(0..<3, id: \.self) { index in
                    if index < slots.count {
                        activeSlot(slots[index])
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .networkMonitorSurface(cornerRadius: Layout.Metric.tileCornerRadius)
                    }
                }
            }
        }
    }

    private func activeSlot(_ slot: TrafficActiveSlots.Slot) -> some View {
        let active = slot.rx + slot.tx > 0
        return HStack(spacing: Layout.Spacing.s) {
            NetworkMonitorAppIcon(identity: slot.identity, size: 18)
                .opacity(active ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 0) {
                Text(slot.identity.displayName)
                    .font(Type.label.weight(.medium))
                    .foregroundStyle(active ? Theme.rowText : Theme.textBody)
                    .lineLimit(1)
                Text(active ? "↓ \(TrafficFormat.rate(slot.rx))  ↑ \(TrafficFormat.rate(slot.tx))" : "—")
                    .font(Type.meta)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 38)
        .networkMonitorSurface(cornerRadius: Layout.Metric.tileCornerRadius)
        .opacity(active ? 1 : 0.6)
        .accessibilityElement(children: .combine)
    }
}