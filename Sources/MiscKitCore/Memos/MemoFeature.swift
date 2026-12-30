import Foundation

/// 备忘接入内核契约（Phase 3 收尾）：数据归 `Features/memo/`，工作区路由 `memo`；
/// 只在打开工作区与编辑时读写，无常驻后台任务。
@MainActor
public enum MemoFeature: MiscFeature {
    public static let id = ToolID.memo

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .memo, toolID: id, openQuery: MemoTool.openQuery)
        return runtime
    }
}
