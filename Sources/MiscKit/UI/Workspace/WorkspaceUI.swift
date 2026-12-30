import MiscKitCore
import Observation
import SwiftUI

/// 启动器工作区的 UI 契约。
///
/// 内容视图、内容高度、焦点归属、进入/退出、键盘语义与输入联动都从这一个协议取；
/// `LauncherView` 只问「当前哪个工作区接管内容区」，不再按功能逐个写 `isXxxMode` 分支。
/// 新增工作区 = 在 `WorkspaceUICatalog.specs(host:)` 里登记一条。
@MainActor
protocol WorkspaceUI {
    var route: WorkspaceRoute { get }
    /// 切换动画与面包屑日志的稳定标识（沿用原 ContentMode 的 case 名）
    var modeID: String { get }
    /// 进入后键盘焦点是否留在顶部输入条；false 表示交给内容区
    var takesSearchFocusOnEnter: Bool { get }
    /// 输入条上额外挂的快捷键（如文件模式的 ⌘C / ⌘A / ⇧⌘A）
    var shortcuts: [WorkspaceShortcut] { get }
    func isActive() -> Bool
    func contentHeight(panelWidth: CGFloat) -> CGFloat
    func content() -> AnyView
    func didEnter()
    func didExit()
    func queryDidChange(_ query: String)
    func move(_ delta: Int)
    func submit()
    func commandSubmit()
    func panelVisibilityChanged(_ visible: Bool)
}

extension WorkspaceUI {
    var takesSearchFocusOnEnter: Bool { false }
    var shortcuts: [WorkspaceShortcut] { [] }
    func didEnter() {}
    func didExit() {}
    func queryDidChange(_ query: String) {}
    func move(_ delta: Int) {}
    func submit() {}
    func commandSubmit() {}
    func panelVisibilityChanged(_ visible: Bool) {}
}

/// 输入条上由工作区追加的快捷键绑定（键 + 修饰键 + 动作）。
struct WorkspaceShortcut {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let action: @MainActor () -> Void
}

/// 各工作区模型与临时状态的持有者，由 `LauncherView` 以 `@State` 持有一次，生命周期与改造前一致。
@MainActor
@Observable
final class WorkspaceUIState {
    var fileModel = FileSearchModel()
    var calcModel = CalcModel()
    var jsonModel = JSONWorkspaceModel()
    var translateModel = TranslatePageModel()
    var translateSeed: String?
    var hostsModel = HostsPaneModel()
    var otpModel = OTPWorkspaceModel()

    init() {}
}

/// 工作区与启动器之间的回调面：工作区不直接持有面板，而是通过这里读状态、发动作。
@MainActor
struct WorkspaceUIHost {
    let state: WorkspaceUIState
    let pinned: @MainActor () -> WorkspaceRoute?
    let isExpanded: @MainActor () -> Bool
    let query: @MainActor () -> String
    let panelWidth: @MainActor () -> CGFloat
    let isEnabled: @MainActor (ToolID) -> Bool
    let deactivateFileSearch: @MainActor () -> Void
    let unpinFile: @MainActor () -> Void
    let copyWithTextPriority: @MainActor () -> Void
    let selectAllWithTextPriority: @MainActor () -> Void
    let execute: @MainActor (ToolAction) -> Void
}