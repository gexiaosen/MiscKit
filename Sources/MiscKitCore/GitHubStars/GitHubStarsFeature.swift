import Foundation

/// GitHub 星标接入内核契约（Phase 3 收尾）：缓存、用户数据与偏好从 `GitHubStars/` 一次性迁入 `Features/githubStars/`，
/// 工作区路由 `githubStars`。同步、Release 检查与 AI 分析都是用户触发/打开工作区后的后台 Task；
/// 关闭功能或退出时统一取消在飞任务，避免不可见时继续耗网络与内存。重新打开功能不自动重跑，
/// 仍回到原本「打开工作区按设置自动同步/检查」的节奏。
@MainActor
public enum GitHubStarsFeature: MiscFeature {
    public static let id = ToolID.githubStars

    public static func makeRuntime() -> FeatureRuntime {
        let context = FeatureContext.standard(for: id, legacyDirectoryName: "GitHubStars")
        let runtime = FeatureRuntime(context: context)
        runtime.workspace = FeatureWorkspaceDescriptor(
            route: .githubStars, toolID: id, openQuery: GitHubStarsTool.openQuery)
        runtime.lifecycle = GitHubStarsFeatureLifecycle()
        runtime.backgroundTasks = [
            FeatureBackgroundTask(name: "github-sync",
                                  cadence: "手动 / 打开工作区按设置自动；后台 Task，可取消"),
            FeatureBackgroundTask(name: "release-check",
                                  cadence: "手动 / 每次进程自动一次；并发 3，可取消"),
            FeatureBackgroundTask(name: "ai-analysis",
                                  cadence: "仅用户触发；并发 1–5，可取消"),
        ]
        return runtime
    }
}

@MainActor
private final class GitHubStarsFeatureLifecycle: FeatureLifecycle {
    func setEnabled(_ enabled: Bool) {
        if !enabled { GitHubStarsStore.shared.cancelAllBackgroundWork() }
    }

    func stop() {
        GitHubStarsStore.shared.cancelAllBackgroundWork()
    }
}
