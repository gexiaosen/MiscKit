import AppKit
import MiscKitCore

/// App 侧宿主：把需要 AppKit / 窗口系统的部分从内核与功能里分出来。
///
/// 内核（MiscKitCore）只声明「功能是谁、从哪进、何时启停」；
/// 这里负责把需要菜单栏展示的功能数据源注册到统一菜单栏协调器。
/// AppDelegate 只认这一个门面，不再出现按功能写死的字段与方法。
@MainActor
final class FeatureHosts {
    /// 全应用统一的菜单栏数据协调器；主状态项由 AppDelegate 创建并 attach 到这里。
    let menuBar: MenuBarCoordinator
    private let networkMonitor: NetworkMonitorMenuBarHost
    private let isFeatureEnabled: (ToolID) -> Bool

    init(isFeatureEnabled: @escaping (ToolID) -> Bool) {
        let coordinator = MenuBarCoordinator()
        self.menuBar = coordinator
        self.networkMonitor = NetworkMonitorMenuBarHost(coordinator: coordinator)
        self.isFeatureEnabled = isFeatureEnabled
    }

    /// 启动时接线一次：注册实时流量数据源并开始监听速率回调。
    func install() {
        networkMonitor.install(isFeatureEnabled: { [isFeatureEnabled] id in isFeatureEnabled(id) })
    }

    /// 把 App 侧才知道的生命周期挂到内核注册表里的功能运行时上：
    /// 提醒中枢依赖 AppKit/浮层窗口，放在 App 侧，但开关仍统一由 `FeatureRegistry.applyLifecycle()` 驱动。
    func attachLifecycles(reminders: ReminderCenter) {
        FeatureRegistry.shared.runtime(for: .reminder)?.lifecycle = ReminderCenterLifecycle(center: reminders)
    }

    /// 功能开关变化后重算外部入口（菜单栏数据源可用性、图标重画）。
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
            // 功能被关掉才清掉持久化排程；正常退出走 stop() 保留排程给下次启动认回。
            center.stop(clearSchedule: true)
        }
    }

    func stop() {
        center.stop()
    }
}

/// 流量监控的菜单栏数据源宿主：注册数据源、跟随功能开关与偏好重画主状态项；
/// 不再单独创建 `NSStatusItem`，展示位置由统一协调器决定。
@MainActor
final class NetworkMonitorMenuBarHost {
    private let coordinator: MenuBarCoordinator
    private var provider: NetworkRateMenuBarProvider?

    init(coordinator: MenuBarCoordinator) {
        self.coordinator = coordinator
    }

    func install(isFeatureEnabled: @escaping (ToolID) -> Bool) {
        let provider = NetworkRateMenuBarProvider(isFeatureEnabled: isFeatureEnabled)
        self.provider = provider
        coordinator.register(provider)
        provider.start()
    }

    /// 功能开关或偏好变化后刷新统一状态项。
    func applyStatusItem() {
        coordinator.refresh()
    }

    func stop() {
        guard let provider else { return }
        provider.stop()
        coordinator.unregister(provider.kind)
        self.provider = nil
    }
}
