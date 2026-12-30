import Foundation

/// 流量监控接入内核契约（Phase 2 的第一个试点功能）。
///
/// 这里只声明「内核需要知道的事」：
/// - 归属地：从 `NetworkMonitor/` 一次性迁入 `Features/networkMonitor/`（旧目录保留兜底），设置文件同目录 `settings.json`；
/// - 工作区：`networkMonitor` 路由、从状态项进入时预填 `openQuery`；
/// - 生命周期：按功能开关启停 `NetworkMonitorRuntime`（采集器 + 1s 定时器 + 写库）；
/// - 后台任务记账：给内存/CPU 预算与启动审计留底。
@MainActor
public enum NetworkMonitorFeature: MiscFeature {
    public static let id = ToolID.networkMonitor

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(
            for: id,
            legacyDirectoryName: "NetworkMonitor",
            legacyDefaults: .standard,
            legacyKeys: NetworkMonitorPreferences.legacyDefaultsKeys)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(
            route: .networkMonitor, toolID: id, openQuery: NetworkMonitorTool.openQuery)
        runtime.lifecycle = NetworkMonitorFeatureLifecycle()
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "rate-timer", cadence: "1s（菜单栏速率与实时读数）"),
            FeatureBackgroundTask(name: "nstat-poll", cadence: "工作区可见 1s / 隐藏 2s"),
            FeatureBackgroundTask(name: "traffic-sqlite", cadence: "WAL 串行队列按帧落库"),
        ]
        return runtime
    }
}

/// 生命周期适配：内核只管按开关调这两个方法，采集器细节留在 `NetworkMonitorRuntime`。
@MainActor
private final class NetworkMonitorFeatureLifecycle: FeatureLifecycle {
    func setEnabled(_ enabled: Bool) {
        NetworkMonitorRuntime.shared.setEnabled(enabled)
    }

    func stop() {
        NetworkMonitorRuntime.shared.stop()
    }
}