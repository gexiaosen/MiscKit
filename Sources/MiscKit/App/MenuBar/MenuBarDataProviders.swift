import AppKit
import MiscKitCore

/// 实时流量数据源：直接消费 `NetworkMonitorRuntime` 的每秒速率，沿用原有两行速率渲染器。
@MainActor
final class NetworkRateMenuBarProvider: MenuBarDataProvider {
    let kind: MenuBarData = .networkRate
    var title: String { L10n.Menu.menuBarNetworkRate }
    var onUpdate: (() -> Void)?

    private let preferences: NetworkMonitorPreferences
    private let runtime: NetworkMonitorRuntime
    private let isFeatureEnabled: (ToolID) -> Bool
    private var renderer: NetworkRatesRenderer
    private var renderedArrows: Bool
    private var latestUp: Double
    private var latestDown: Double
    private var lastNotifiedText = ""
    private var cachedText = ""
    private var cachedImage: NSImage?
    private var cachedWidth: CGFloat = 0
    private var preferencesObserver: NSObjectProtocol?

    init(preferences: NetworkMonitorPreferences = .shared,
         runtime: NetworkMonitorRuntime = .shared,
         isFeatureEnabled: @escaping (ToolID) -> Bool) {
        self.preferences = preferences
        self.runtime = runtime
        self.isFeatureEnabled = isFeatureEnabled
        let arrows = preferences.showArrows
        self.renderer = NetworkRatesRenderer(showArrows: arrows)
        self.renderedArrows = arrows
        let latest = runtime.liveModel.latest
        self.latestUp = latest.tx
        self.latestDown = latest.rx
    }

    var isAvailable: Bool { isFeatureEnabled(.networkMonitor) }

    func start() {
        runtime.onRateUpdate = { [weak self] up, down in
            guard let self else { return }
            self.receive(up: up, down: down)
        }
        preferencesObserver = NotificationCenter.default.addObserver(
            forName: NetworkMonitorPreferences.changed, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.preferencesChanged() }
        }
    }

    func stop() {
        if let preferencesObserver {
            NotificationCenter.default.removeObserver(preferencesObserver)
        }
        preferencesObserver = nil
        runtime.onRateUpdate = nil
        onUpdate = nil
    }

    private func receive(up: Double, down: Double) {
        latestUp = up
        latestDown = down
        // 显示文本没变就不通知、不重画：菜单栏每换一次图系统都要重拍一张快照。
        let text = TrafficFormat.rate(up) + "|" + TrafficFormat.rate(down)
        guard text != lastNotifiedText else { return }
        lastNotifiedText = text
        onUpdate?()
    }

    private func preferencesChanged() {
        let arrows = preferences.showArrows
        if arrows != renderedArrows {
            renderedArrows = arrows
            renderer = NetworkRatesRenderer(showArrows: arrows)
            cachedImage = nil
        }
        onUpdate?()
    }

    func currentBadge() -> MenuBarBadge? {
        let text = TrafficFormat.rate(latestUp) + "|" + TrafficFormat.rate(latestDown)
        if cachedImage == nil || cachedText != text {
            cachedText = text
            cachedImage = renderer.image(up: latestUp, down: latestDown)
            cachedWidth = renderer.width
        }
        guard let image = cachedImage else { return nil }
        let tooltip = L10n.NetworkMonitor.MenuBar.tooltip(down: TrafficFormat.rate(latestDown),
                                                          up: TrafficFormat.rate(latestUp))
        let label = "\(L10n.NetworkMonitor.MenuBar.accessibility) \(tooltip)"
        return MenuBarBadge(content: .image(image, width: cachedWidth),
                            tooltip: tooltip,
                            accessibilityLabel: label)
    }
}

/// 某个提醒计划独立的菜单栏倒计时数据源：喝水、站立各注册一个，互不抢显示。
@MainActor
final class ReminderCountdownMenuBarProvider: MenuBarDataProvider {
    let kind: MenuBarData
    let title: String
    var onUpdate: (() -> Void)?

    private let reminderKind: ReminderKind
    private let reminders: ReminderCenter

    init(reminderKind: ReminderKind, reminders: ReminderCenter) {
        self.reminderKind = reminderKind
        self.reminders = reminders
        switch reminderKind {
        case .water:
            self.kind = .waterReminder
            self.title = L10n.Menu.menuBarWaterReminder
        case .stand:
            self.kind = .standReminder
            self.title = L10n.Menu.menuBarStandReminder
        }
    }

    var isAvailable: Bool { reminders.isCountdownVisible(for: reminderKind) }

    func currentBadge() -> MenuBarBadge? {
        guard isAvailable, let text = reminders.countdownText(for: reminderKind) else { return nil }
        let label = "\(title) \(text)"
        return MenuBarBadge(content: .text(text), tooltip: label, accessibilityLabel: "MiscKit \(label)")
    }
}
