import MiscKitCore
import SwiftUI

/// `WorkspaceUI` 的通用实现：把每个工作区的行为装进同一组闭包里，由目录统一登记。
@MainActor
struct WorkspaceUISpec: WorkspaceUI {
    let route: WorkspaceRoute
    let modeID: String
    let takesSearchFocusOnEnter: Bool
    let shortcuts: [WorkspaceShortcut]
    private let active: @MainActor () -> Bool
    private let height: @MainActor (CGFloat) -> CGFloat
    private let bodyContent: @MainActor () -> AnyView
    private let onEnter: @MainActor () -> Void
    private let onExit: @MainActor () -> Void
    private let onQueryChange: @MainActor (String) -> Void
    private let onMove: @MainActor (Int) -> Void
    private let onSubmit: @MainActor () -> Void
    private let onCommandSubmit: @MainActor () -> Void
    private let onPanelVisibility: @MainActor (Bool) -> Void

    init(route: WorkspaceRoute,
         modeID: String,
         takesSearchFocusOnEnter: Bool = false,
         shortcuts: [WorkspaceShortcut] = [],
         active: @escaping @MainActor () -> Bool,
         height: @escaping @MainActor (CGFloat) -> CGFloat,
         content: @escaping @MainActor () -> AnyView,
         onEnter: @escaping @MainActor () -> Void = {},
         onExit: @escaping @MainActor () -> Void = {},
         onQueryChange: @escaping @MainActor (String) -> Void = { _ in },
         onSubmit: @escaping @MainActor () -> Void = {},
         onCommandSubmit: @escaping @MainActor () -> Void = {},
         onMove: @escaping @MainActor (Int) -> Void = { _ in },
         onPanelVisibility: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.route = route
        self.modeID = modeID
        self.takesSearchFocusOnEnter = takesSearchFocusOnEnter
        self.shortcuts = shortcuts
        self.active = active
        self.height = height
        self.bodyContent = content
        self.onEnter = onEnter
        self.onExit = onExit
        self.onQueryChange = onQueryChange
        self.onMove = onMove
        self.onSubmit = onSubmit
        self.onCommandSubmit = onCommandSubmit
        self.onPanelVisibility = onPanelVisibility
    }

    func isActive() -> Bool { active() }
    func contentHeight(panelWidth: CGFloat) -> CGFloat { height(panelWidth) }
    func content() -> AnyView { bodyContent() }
    func didEnter() { onEnter() }
    func didExit() { onExit() }
    func queryDidChange(_ query: String) { onQueryChange(query) }
    func move(_ delta: Int) { onMove(delta) }
    func submit() { onSubmit() }
    func commandSubmit() { onCommandSubmit() }
    func panelVisibilityChanged(_ visible: Bool) { onPanelVisibility(visible) }
}

/// 启动器工作区目录：每个 `WorkspaceRoute` 在这里登记一条 `WorkspaceUISpec`。
/// 顺序无关于路由优先级（同一时刻只有一个工作区激活），按界面顺序排列便于对照。
/// 门禁 `WorkspaceUIGateTests` 会核对 `WorkspaceRoute.allCases` 每一项都已登记。
@MainActor
enum WorkspaceUICatalog {
    static func specs(host: WorkspaceUIHost) -> [any WorkspaceUI] {
        let state = host.state

        /// 钉住某个工作区的判定；输入条展开是前提。
        func isPinned(_ route: WorkspaceRoute) -> @MainActor () -> Bool {
            { host.isExpanded() && host.pinned() == route }
        }

        /// 离开任何非文件工作区时都把文件搜索结果停掉（与改造前进入各工作区时的清理一致）。
        let leaveFileSearch: @MainActor () -> Void = { host.deactivateFileSearch() }

        let translate = WorkspaceUISpec(
            route: .translate,
            modeID: "translate",
            active: isPinned(.translate),
            height: { _ in TranslatePane.contentHeight },
            content: {
                AnyView(TranslatePane(model: state.translateModel, seed: state.translateSeed ?? ""))
            },
            onEnter: leaveFileSearch,
            onExit: {
                state.translateModel.reset()
                state.translateSeed = nil
            },
            onCommandSubmit: { _ = state.translateModel.copyResult() }
        )

        let networkMonitor = WorkspaceUISpec(
            route: .networkMonitor,
            modeID: "networkMonitor",
            active: isPinned(.networkMonitor),
            height: { _ in NetworkMonitorPane.contentHeight },
            content: { AnyView(NetworkMonitorPane()) },
            onEnter: leaveFileSearch,
            onPanelVisibility: { visible in
                // 面板收起时视图还挂着，流量工作区的「可见」要跟着面板显隐走。
                NetworkMonitorRuntime.shared.setWorkspaceVisible(
                    visible && host.isExpanded() && host.pinned() == .networkMonitor)
            }
        )

        let hosts = WorkspaceUISpec(
            route: .hosts,
            modeID: "hosts",
            takesSearchFocusOnEnter: true,
            active: isPinned(.hosts),
            height: { _ in HostsPane.contentHeight },
            content: { AnyView(HostsPane(store: HostsStore.shared, model: state.hostsModel)) },
            onEnter: leaveFileSearch,
            // ↵ = 进入下一层：段列表里展开该段，段内容页里编辑该行。
            // 「应用 hosts」要管理员授权，不挂快捷键。
            onSubmit: { _ = state.hostsModel.activate(store: HostsStore.shared) },
            // ⌘↵ = 勾选/取消该段，或临时禁用/恢复该行；关基座的二次确认由 HostsPane 负责。
            onCommandSubmit: { _ = state.hostsModel.toggleFocused(store: HostsStore.shared) },
            onMove: { delta in
                // 段列表走行选段、段内容页走行选行；跳过空行。
                state.hostsModel.move(by: delta, store: HostsStore.shared)
            }
        )

        let reminder = WorkspaceUISpec(
            route: .reminder,
            modeID: "reminder",
            takesSearchFocusOnEnter: true,
            active: isPinned(.reminder),
            height: { _ in ReminderPane.contentHeight },
            content: { AnyView(ReminderPane()) },
            onEnter: leaveFileSearch
        )

        let otp = WorkspaceUISpec(
            route: .otp,
            modeID: "otp",
            takesSearchFocusOnEnter: true,
            active: isPinned(.otp),
            height: { _ in OTPPane.contentHeight },
            content: { AnyView(OTPPane(model: state.otpModel)) },
            onEnter: leaveFileSearch,
            onExit: { state.otpModel.clear() },
            onSubmit: { _ = state.otpModel.requestCopy(in: OTPStore.shared) },
            // ⌘↵ = 编辑备注（无害）。删除要连钥匙串一起抹掉，不挂快捷键。
            onCommandSubmit: { _ = state.otpModel.requestNote(in: OTPStore.shared) },
            onMove: { delta in
                state.otpModel.move(by: delta, in: OTPStore.shared)
            }
        )

        let calc = WorkspaceUISpec(
            route: .calc,
            modeID: "calc",
            active: isPinned(.calc),
            height: { _ in CalcPane.contentHeight },
            content: { AnyView(CalcPane(model: state.calcModel)) },
            onEnter: leaveFileSearch,
            onSubmit: { _ = state.calcModel.submitFocused() },
            onMove: { delta in
                state.calcModel.move(delta)
            }
        )

        let color = WorkspaceUISpec(
            route: .color,
            modeID: "color",
            takesSearchFocusOnEnter: true,
            active: isPinned(.color),
            height: { _ in ColorPane.contentHeight },
            content: { AnyView(ColorPane(seed: host.query())) },
            onEnter: leaveFileSearch
        )

        let json = WorkspaceUISpec(
            route: .json,
            modeID: "json",
            active: isPinned(.json),
            height: { _ in JsonPane.contentHeight },
            content: { AnyView(JsonPane(seed: JSONTool.payload(from: host.query()))) },
            onEnter: leaveFileSearch,
            onExit: { state.jsonModel.reset() },
            onSubmit: { _ = state.jsonModel.copyResult() },
            onCommandSubmit: { _ = state.jsonModel.copyResult() }
        )

        let memo = WorkspaceUISpec(
            route: .memo,
            modeID: "memo",
            active: isPinned(.memo),
            height: { _ in MemoPane.contentHeight },
            content: { AnyView(MemoPane(seed: MemoTool.seed(from: host.query()))) },
            onEnter: leaveFileSearch
        )

        let githubStars = WorkspaceUISpec(
            route: .githubStars,
            modeID: "githubStars",
            active: isPinned(.githubStars),
            height: { _ in GitHubStarsPane.contentHeight },
            content: { AnyView(GitHubStarsPane()) },
            onEnter: leaveFileSearch
        )

        let file = WorkspaceUISpec(
            route: .file,
            modeID: "files",
            takesSearchFocusOnEnter: true,
            shortcuts: [
                // ⌘C / ⌘A 先让给输入框：有选中文字时是「复制文字」，有输入文字时是「全选文字」；
                // 没有可作用的文字才落到文件上，否则隐藏按钮会全局劫持这两个键。
                WorkspaceShortcut(key: "c", modifiers: .command, action: { host.copyWithTextPriority() }),
                WorkspaceShortcut(key: "a", modifiers: .command, action: { host.selectAllWithTextPriority() }),
                // 输入框里永远可能有字，文件全选需要一个专属出口。
                WorkspaceShortcut(key: "a", modifiers: [.command, .shift], action: { state.fileModel.selectAll() }),
            ],
            active: {
                let pinned = host.pinned()
                let allowFiles = pinned == nil || pinned == .file
                return host.isExpanded() && allowFiles
                    && host.isEnabled(.files)
                    && (pinned == .file || state.fileModel.isFileQuery(host.query()))
            },
            height: { panelWidth in
                state.fileModel.contentHeight(panelWidth: panelWidth)
            },
            content: {
                AnyView(FileSearchPane(model: state.fileModel,
                                       panelWidth: host.panelWidth(),
                                       onAction: { action in host.execute(action) }))
            },
            onEnter: { state.fileModel.update(query: host.query()) },
            onExit: { state.fileModel.deactivate() },
            onQueryChange: { raw in
                // 与改造前 syncFileMode 一致：非文件工作区只管停掉文件搜索；文件模式按查询联动。
                if let pinned = host.pinned(), pinned != .file {
                    state.fileModel.deactivate()
                    return
                }
                // 「文件」关掉后连查询都不该再发，否则界面看不见它、索引却在每次击键后跑一遍。
                guard host.isEnabled(.files) else {
                    state.fileModel.deactivate()
                    return
                }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    if host.pinned() == .file { host.unpinFile() }
                    state.fileModel.deactivate()
                    return
                }
                if host.pinned() == .file || state.fileModel.isFileQuery(trimmed) {
                    state.fileModel.update(query: trimmed)
                } else {
                    state.fileModel.deactivate()
                }
            },
            onSubmit: {
                guard let item = state.fileModel.selectedItem else { return }
                host.execute(state.fileModel.primaryAction(for: item))
            },
            onCommandSubmit: {
                guard let item = state.fileModel.selectedItem else { return }
                host.execute(.openInTerminal(item.url))
            },
            onMove: { delta in
                state.fileModel.move(delta)
            }
        )

        return [translate, networkMonitor, hosts, reminder, otp, calc, color, json, memo, githubStars, file]
    }
}