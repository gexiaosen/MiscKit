import Foundation

/// 文件搜索接入内核契约（Phase 3 批 1）。
///
/// - 归属地：`Features/files/`（索引库、搜索偏好、历史、别名都在里面）；
/// - 工作区：`file` 路由；
/// - 生命周期：按功能开关起停 `FileIndex`（扫描任务、事件源与只读连接回收）；
/// - 后台任务记账：SQLite 增量批写 + 只读连接闲置回收。
@MainActor
public enum FilesFeature: MiscFeature {
    public static let id = ToolID.files

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id)
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(route: .file, toolID: id, openQuery: "")
        runtime.lifecycle = FilesFeatureLifecycle()
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "file-index-sqlite", cadence: "FSEvents 增量批写 SQLite；只读连接闲置 5 分钟关闭"),
            FeatureBackgroundTask(name: "spotlight-availability", cadence: "启动仅探测可用性，无常驻任务"),
        ]
        return runtime
    }
}

@MainActor
private final class FilesFeatureLifecycle: FeatureLifecycle {
    func setEnabled(_ enabled: Bool) {
        FileIndex.shared.setEnabled(enabled)
    }

    func stop() {
        FileIndex.shared.setEnabled(false)
    }
}
