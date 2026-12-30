import Foundation
import os

/// 功能模块契约（内核 ↔ 功能之间唯一约定）。
///
/// 一个功能 = 元数据（`Tool` / `FeatureCatalog` 已有）+ 一个 `FeatureRuntime`：
/// - 它自己目录里的存储与设置（`FeatureStorage` / `FeatureSettings`，经 `FeatureContext` 注入）；
/// - 在启动器里的工作区声明（`FeatureWorkspaceDescriptor`，取代 LauncherView 里按功能写死的入口）；
/// - 生命周期（`FeatureLifecycle`，内核按功能开关统一起停）；
/// - 常驻/后台任务声明（记账用，供内存与 CPU 预算审计）。
///
/// 内核不碰功能内部实现；功能不碰别的功能与全局 `UserDefaults` 标准域。
/// 未迁移的功能继续按老路走（ToolRegistry + 各自分支），按 Phase 3 分批接进来。
@MainActor
public protocol MiscFeature {
    static var id: ToolID { get }

    /// 由功能自己组装运行时（存储、生命周期、声明）。注册时调用一次。
    static func makeRuntime() -> FeatureRuntime
}

/// 注入给功能的上下文：归属地、设置、日志。功能拿到什么用什么，不再全局乱抓。
@MainActor
public struct FeatureContext {
    public let id: ToolID
    public let storage: FeatureStorage
    public let settings: FeatureSettings
    public let log: Logger

    public init(id: ToolID, storage: FeatureStorage, settings: FeatureSettings) {
        self.id = id
        self.storage = storage
        self.settings = settings
        self.log = Logger(subsystem: "app.misckit.feature", category: id.rawValue)
    }

    /// 标准组装：`Features/<id>/`（或沿用旧目录名）下的目录 + `settings.json`。
    /// 传入旧键时可一次性从旧 `UserDefaults` 迁移（幂等，见 `FeatureSettings.migrateLegacy`）。
    public static func standard(for id: ToolID,
                                legacyDirectoryName: String? = nil,
                                legacyDefaults: UserDefaults? = nil,
                                legacyKeys: [String] = []) -> FeatureContext {
        let storage = FeatureStorage.standard(for: id, legacyDirectoryName: legacyDirectoryName)
        let settings = storage.settings(legacyDefaults: legacyDefaults, legacyKeys: legacyKeys)
        return FeatureContext(id: id, storage: storage, settings: settings)
    }
}

/// 功能在启动器里的工作区声明：谁、从哪进、外部入口（菜单栏等）带什么输入进来。
@MainActor
public struct FeatureWorkspaceDescriptor: Equatable, Sendable {
    public let route: WorkspaceRoute
    public let toolID: ToolID
    /// 从外部入口进入工作区时预填到输入条的文本（工作区要求输入非空才保持展开）。
    public let openQuery: String

    public init(route: WorkspaceRoute, toolID: ToolID, openQuery: String) {
        self.route = route
        self.toolID = toolID
        self.openQuery = openQuery
    }
}

/// 常驻/后台任务的声明（记账用，不驱动执行）：
/// 写清楚这个功能会持续占什么资源，让内存/CPU 预算与启动审计有账可查。
public struct FeatureBackgroundTask: Equatable, Sendable {
    public let name: String
    public let cadence: String

    public init(name: String, cadence: String) {
        self.name = name
        self.cadence = cadence
    }
}

/// 内核控制功能生命周期（按设置页开关启停）的接口。
@MainActor
public protocol FeatureLifecycle: AnyObject {
    func setEnabled(_ enabled: Bool)
    func stop()
}

/// 一个功能注册进内核后的全部内容。
@MainActor
public final class FeatureRuntime {
    public let context: FeatureContext
    public var workspace: FeatureWorkspaceDescriptor?
    public var lifecycle: (any FeatureLifecycle)?
    public var backgroundTasks: [FeatureBackgroundTask] = []

    public init(context: FeatureContext) {
        self.context = context
    }
}