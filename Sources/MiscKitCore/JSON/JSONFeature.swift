import Foundation

/// JSON 工作区接入内核契约（Phase 3 收尾）：无自有持久化，工作区路由 `json`；
/// 解析与格式化只在用户输入/点按动作时发生，无常驻后台任务。
@MainActor
public enum JSONFeature: MiscFeature {
    public static let id = ToolID.json

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .json, toolID: id, openQuery: L10n.Tools.JSON.title)
        return runtime
    }
}
