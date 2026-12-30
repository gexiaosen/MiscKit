import Foundation

/// 翻译接入内核契约（Phase 3 批 1）：偏好归 `Features/translate/settings.json`，
/// 工作区路由 `translate`；本地模型 helper 的进程生命周期由 App 侧运行时管理
/// （`LocalModelRuntime`：请求期间存活、空闲 5 分钟退出、关闭功能时立即回收），
/// 这里把它的资源形态记进后台任务账本。
@MainActor
public enum TranslateFeature: MiscFeature {
    public static let id = ToolID.translate

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .translate, toolID: id, openQuery: "")
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "translate-helper", cadence: "按需启动（上下文 1024 起步按档扩）；空闲 5 分钟退出"),
            FeatureBackgroundTask(name: "model-download", cadence: "仅用户触发下载/校验模型时运行"),
        ]
        return runtime
    }
}
