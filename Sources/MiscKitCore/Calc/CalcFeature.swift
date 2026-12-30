import Foundation

/// 稿纸接入内核契约（Phase 3 收尾）：数据与显示偏好归 `Features/calc/`，工作区路由 `calc`；
/// 仅在用户打开工作区与按键时求值，无常驻后台任务。
@MainActor
public enum CalcFeature: MiscFeature {
    public static let id = ToolID.calc

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .calc, toolID: id, openQuery: CalcTool.openQuery)
        return runtime
    }
}
