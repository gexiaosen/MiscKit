import Foundation

/// 色典接入内核契约（Phase 3 收尾）：收藏归 `Features/color/`，工作区路由 `color`；
/// 色板数据只读、无常驻后台任务。
@MainActor
public enum ColorFeature: MiscFeature {
    public static let id = ToolID.color

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .color, toolID: id, openQuery: L10n.Tools.Color.title)
        return runtime
    }
}
