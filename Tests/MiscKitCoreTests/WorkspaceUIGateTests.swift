import Foundation
import Testing

@testable import MiscKitCore

/// 工作区 UI 协议门禁：内容视图 / 高度 / 焦点 / 键盘语义只允许在 `WorkspaceUICatalog` 里登记，
/// 不允许 `LauncherView` 再按功能写 `isXxxMode` 分支，也防止新增 `WorkspaceRoute` 后漏挂 UI。
@Suite("工作区 UI 协议门禁")
struct WorkspaceUIGateTests {
    private func source(_ relative: String) throws -> String {
        let root = #filePath.components(separatedBy: "/Tests/").first!
        return try String(contentsOfFile: "\(root)/Sources/MiscKit/\(relative)", encoding: .utf8)
    }

    @Test("每个 WorkspaceRoute 都在工作区 UI 目录里登记了内容与高度")
    func everyRouteIsRegistered() throws {
        let catalog = try source("UI/Workspace/WorkspaceUICatalog.swift")
        for route in WorkspaceRoute.allCases {
            #expect(catalog.contains("route: .\(route.rawValue),"),
                    "WorkspaceRoute.\(route.rawValue) 没有在 WorkspaceUICatalog 登记")
        }
        #expect(catalog.contains("modeID:"))
        #expect(catalog.contains("func specs(host: WorkspaceUIHost) -> [any WorkspaceUI]"))
        let spec = try source("UI/Workspace/WorkspaceUI.swift")
        #expect(spec.contains("protocol WorkspaceUI"))
        #expect(spec.contains("func contentHeight(panelWidth: CGFloat) -> CGFloat"))
        #expect(spec.contains("func content() -> AnyView"))
        #expect(spec.contains("func isActive() -> Bool"))
    }

    @Test("LauncherView 不再按功能写模式分支，统一走工作区协议")
    func launcherHasNoPerFeatureModeBranches() throws {
        let launcher = try source("UI/LauncherView.swift")
        #expect(launcher.contains("WorkspaceUICatalog.specs(host:"))
        #expect(launcher.contains("active.content()"))
        #expect(launcher.contains("active?.contentHeight(panelWidth:"))
        #expect(launcher.contains("active.commandSubmit()"))
        #expect(launcher.contains("active.submit()"))
        for legacy in ["isHostsMode", "isReminderMode", "isOTPMode", "isCalcMode", "isColorMode",
                       "isJSONMode", "isMemoMode", "isGitHubStarsMode", "isTranslateMode",
                       "isNetworkMonitorMode", "isFileMode", "private enum ContentMode"] {
            #expect(!launcher.contains(legacy), "LauncherView 又写回了按功能分支：\(legacy)")
        }
        for pane in ["TranslatePane(", "NetworkMonitorPane(", "HostsPane(", "ReminderPane(",
                     "OTPPane(", "CalcPane(", "ColorPane(", "JsonPane(", "MemoPane(",
                     "GitHubStarsPane(", "FileSearchPane("] {
            #expect(!launcher.contains(pane), "工作区内容视图应在目录里登记：\(pane)")
        }
    }
}