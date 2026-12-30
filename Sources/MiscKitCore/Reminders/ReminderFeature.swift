import Foundation

/// 提醒接入内核契约（Phase 3 收尾）：偏好与流水已归 `Features/reminder/`，
/// 工作区路由 `reminder`。调度器（1 秒对齐 Timer + 睡眠唤醒重算）与到点浮层由 App 侧
/// `ReminderCenter` 执行，生命周期由 `FeatureHosts` 挂到本运行时上，按功能开关启停：
/// 关闭功能时停表、撤观察者，不再白跑每秒一次的空转 tick。
@MainActor
public enum ReminderFeature: MiscFeature {
    public static let id = ToolID.reminder

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(
            route: .reminder, toolID: id, openQuery: ReminderTool.openQuery)
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "reminder-scheduler",
                                  cadence: "功能开启时 1s 对齐；睡眠唤醒重算不补发"),
            FeatureBackgroundTask(name: "reminder-overlay",
                                  cadence: "到点且通过不打扰判定时展示；无常驻 UI"),
        ]
        return runtime
    }
}
