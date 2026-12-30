import Foundation
import os

/// 内核的功能注册表：与 `ToolRegistry`（匹配/结果）并存，管「运行起来的东西」——
/// 功能自己的存储/设置、工作区入口、生命周期与后台任务声明。
///
/// 生产用 `shared`，测试可建独立实例（不写真实设置文件）。
@MainActor
public final class FeatureRegistry {
    public static let shared = FeatureRegistry()

    /// 与 `ToolRegistry.enabledCheck` 同一个语义：功能的唯一开关取数口。
    public var enabledCheck: (ToolID) -> Bool = { AppSettings.shared.isEnabled($0) }

    private var runtimes: [ToolID: FeatureRuntime] = [:]
    private let log = Logger(subsystem: "app.misckit.launcher", category: "feature-registry")

    /// 独立实例只供隔离测试；生产仍通过 shared 保持唯一注册表。
    init() {}

    public var registeredIDs: [ToolID] { runtimes.keys.sorted { $0.rawValue < $1.rawValue } }

    public func register<F: MiscFeature>(_ feature: F.Type) {
        let id = F.id
        if runtimes[id] != nil {
            log.info("replace feature \(id.rawValue, privacy: .public)")
        }
        runtimes[id] = F.makeRuntime()
    }

    public func runtime(for id: ToolID) -> FeatureRuntime? { runtimes[id] }

    /// 外部入口（菜单栏状态项等）按路由反查工作区声明。
    public func workspace(for route: WorkspaceRoute) -> FeatureWorkspaceDescriptor? {
        runtimes.values.compactMap(\.workspace).first { $0.route == route }
    }

    /// 按当前开关把已注册功能的生命周期统一落一遍；启动与设置页切换都走这里。
    public func applyLifecycle() {
        for (id, runtime) in runtimes {
            runtime.lifecycle?.setEnabled(enabledCheck(id))
        }
    }

    /// 进程退出前统一收尾（让功能把内存里的增量落盘）。
    public func stopAll() {
        for runtime in runtimes.values {
            runtime.lifecycle?.stop()
        }
    }
}