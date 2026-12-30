import Foundation

/// Hosts 接入内核契约（Phase 3 批 1）：状态与备份从 `Hosts/` 一次性迁入 `Features/hosts/`（旧目录保留兜底），
/// 工作区路由 `hosts`；编辑与提权应用只在用户操作时发生，无常驻后台任务。
@MainActor
public enum HostsFeature: MiscFeature {
    public static let id = ToolID.hosts

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id, legacyDirectoryName: "Hosts")
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .hosts, toolID: id, openQuery: "")
        return runtime
    }
}
