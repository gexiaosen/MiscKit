import AppKit
import MiscKitCore
import os

/// App 侧宿主：把需要 AppKit / 窗口系统的部分从内核与功能里分出来。
///
/// 内核（MiscKitCore）只声明「功能是谁、从哪进、何时启停」；
/// 这里负责把功能的外部入口（目前是流量监控的菜单栏速率状态项）接到启动器面板。
/// AppDelegate 只认这一个门面，不再出现按功能写死的字段与方法。
@MainActor
final class FeatureHosts {
    private let networkMonitor = NetworkMonitorMenuBarHost()
    private let openWorkspace: (WorkspaceRoute) -> Void
    private let isFeatureEnabled: (ToolID) -> Bool

    init(openWorkspace: @escaping (WorkspaceRoute) -> Void,
         isFeatureEnabled: @escaping (ToolID) -> Bool) {
        self.openWorkspace = openWorkspace
        self.isFeatureEnabled = isFeatureEnabled
    }

    /// 启动时接线一次：实时速率回调 + 偏好变化观察 + 初始状态项。
    func install() {
        networkMonitor.install(
            openWorkspace: { [openWorkspace] route in openWorkspace(route) },
            isFeatureEnabled: { [isFeatureEnabled] id in isFeatureEnabled(id) })
    }

    /// 把 App 侧才知道的生命周期挂到内核注册表里的功能运行时上：
    /// 提醒中枢依赖 AppKit/浮层窗口，放在 App 侧，但开关仍统一由 `FeatureRegistry.applyLifecycle()` 驱动。
    func attachLifecycles(reminders: ReminderCenter) {
        FeatureRegistry.shared.runtime(for: .reminder)?.lifecycle = ReminderCenterLifecycle(center: reminders)
    }

    /// 功能开关变化后重算外部入口（状态项增减/改样式）。
    func applyLifecycle() {
        networkMonitor.applyStatusItem()
    }

    /// 进程退出前收尾。
    func stop() {
        networkMonitor.stop()
    }
}

/// 提醒中枢的生命周期适配：开启即启动 1 秒对齐调度与观察者；关闭/退出即停表并撤观察者，
/// 不再让已关掉的功能白跑每秒一次的空转 tick。
@MainActor
private final class ReminderCenterLifecycle: FeatureLifecycle {
    private let center: ReminderCenter

    init(center: ReminderCenter) {
        self.center = center
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            center.start()
        } else {
            center.stop()
        }
    }

    func stop() {
        center.stop()
    }
}

/// 流量监控的菜单栏速率状态项宿主：创建/移除 `NSStatusItem`、把运行时实时数值画上去、
/// 点击后唤起面板并进工作区。它只消费内核暴露的东西（`NetworkMonitorPreferences.shared`、
/// `NetworkMonitorRuntime.shared.liveModel`）与 `FeatureRegistry` 声明的路由。
@MainActor
final class NetworkMonitorMenuBarHost {
    private var statusItem: NetworkStatusItemController?
    private var preferencesObserver: NSObjectProtocol?
    private var openWorkspace: ((WorkspaceRoute) -> Void)?
    private var isFeatureEnabled: ((ToolID) -> Bool)?
    private let log = Logger(subsystem: "app.misckit.launcher", category: "network-monitor-host")

    func install(openWorkspace: @escaping (WorkspaceRoute) -> Void,
                 isFeatureEnabled: @escaping (ToolID) -> Bool) {
        self.openWorkspace = openWorkspace
        self.isFeatureEnabled = isFeatureEnabled
        NetworkMonitorRuntime.shared.onRateUpdate = { [weak self] up, down in
            self?.statusItem?.update(up: up, down: down)
        }
        preferencesObserver = NotificationCenter.default.addObserver(
            forName: NetworkMonitorPreferences.changed, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyStatusItem() }
        }
        applyStatusItem()
    }

    /// 设置页改了「菜单栏速率 / 箭头」或功能开关：当场增减/重画状态项。
    func applyStatusItem() {
        let prefs = NetworkMonitorPreferences.shared
        let enabled = isFeatureEnabled?(.networkMonitor) ?? false
        let shouldShow = enabled && prefs.menuBarEnabled
        if shouldShow {
            if let controller = statusItem {
                controller.setShowArrows(prefs.showArrows)
            } else {
                let controller = NetworkStatusItemController(showArrows: prefs.showArrows)
                controller.onOpen = { [weak self] in
                    self?.openNetworkMonitorWorkspace()
                }
                statusItem = controller
                let latest = NetworkMonitorRuntime.shared.liveModel.latest
                controller.update(up: latest.tx, down: latest.rx)
            }
        } else if let controller = statusItem {
            controller.remove()
            statusItem = nil
        }
    }

    /// 点菜单栏速率：打开启动器面板并直接落在流量监控工作区。
    private func openNetworkMonitorWorkspace() {
        guard isFeatureEnabled?(.networkMonitor) ?? false else { return }
        guard FeatureRegistry.shared.workspace(for: .networkMonitor) != nil else {
            log.error("networkMonitor workspace not registered")
            return
        }
        openWorkspace?(.networkMonitor)
    }

    func stop() {
        if let preferencesObserver {
            NotificationCenter.default.removeObserver(preferencesObserver)
        }
        preferencesObserver = nil
        statusItem?.remove()
        statusItem = nil
    }
}