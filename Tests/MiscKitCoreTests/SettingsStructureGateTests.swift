import Foundation
import Testing

@testable import MiscKitCore

/// 设置页信息架构门禁：页面归属不能靠口头约定，后续新增功能也不应重新扩张侧栏。
@Suite("设置信息架构门禁")
struct SettingsStructureGateTests {
    private func source(_ relative: String) throws -> String {
        let root = #filePath.components(separatedBy: "/Tests/").first!
        return try String(contentsOfFile: "\(root)/Sources/MiscKit/\(relative)", encoding: .utf8)
    }

    @Test("六个分类顺序排列，关于紧跟数据，侧栏图标无底色")
    func navigationStructure() throws {
        let root = try source("UI/Settings/SettingsRootView.swift")
        #expect(root.contains("case general, launcher, tools, shortcuts, data, about"))
        #expect(root.contains("static let primary: [SettingsTab] = [.general, .launcher, .tools, .shortcuts, .data, .about]"))
        #expect(root.contains("ForEach(SettingsTab.primary)"))
        #expect(!root.contains("tabRow(.about)"), "关于不再作为固定底部的独立行")
        #expect(!root.contains("var tint:") && !root.contains(".fill(tab.tint)"))
        #expect(!root.contains("RoundedRectangle(cornerRadius: 6"), "分类符号外不再铺圆角色块")
        #expect(!root.contains("case .quicklinks") && !root.contains("case .reminders")
                && !root.contains("case .permissions"))
    }

    @Test("网址、片段与提醒进入功能详情，OTP 只保留开关且没有备份入口")
    func featureDetails() throws {
        let features = try source("UI/Settings/FeaturesPane.swift")
        #expect(features.contains("[.quicklink, .snippet, .reminder]"))
        #expect(features.contains("QuickContentPane(initialMode: .links, showsModeSwitch: false)"))
        #expect(features.contains("QuickContentPane(initialMode: .snippets, showsModeSwitch: false)"))
        #expect(features.contains("ReminderSettingsPane(settings: settings)"))
        #expect(!features.contains("OTPFeatureDetail") && !features.contains("case .otp:"))
        #expect(!features.contains("keywordChips"), "功能主页不再平铺关键词 chips")
        let reminder = try source("UI/Reminder/ReminderPane.swift")
        #expect(reminder.contains("SettingsRoute.shared.openFeature(.reminder)"))
    }

    @Test("通用、启动器、数据与权限各只承担自己的设置")
    func pageOwnership() throws {
        let root = try source("UI/Settings/SettingsRootView.swift")
        let general = root.components(separatedBy: "struct GeneralPane: View {").last?
            .components(separatedBy: "struct AboutPane: View {").first ?? ""
        #expect(general.contains("settings.language") && general.contains("settings.appearance"))
        #expect(general.contains("settings.launchAtLogin") && general.contains("settings.showMenuBarItem"))
        #expect(!general.contains("settings.position") && !general.contains("settings.placeholderText"))
        #expect(!general.contains("UserContentBackupSettingsContent"))

        let launcher = try source("UI/Settings/LauncherPane.swift")
        #expect(launcher.contains("settings.position") && launcher.contains("settings.placeholderText"))
        #expect(launcher.contains("settings.hideOnBlur") && launcher.contains("settings.prefillFromClipboard"))
        #expect(launcher.contains("settings.motionScale"))

        let data = try source("UI/Settings/DataSettingsPane.swift")
        #expect(data.contains("UserContentBackupSettingsContent()"))
        #expect(data.contains("OTPBackupSettingsContent(settings: settings)"))
        #expect(data.contains("PermissionsSettingsContent()"))
    }

    @Test("快捷键诊断默认收起，减少动态效果继续覆盖详情切页")
    func diagnosticsAndMotion() throws {
        let shortcuts = try source("UI/Settings/SettingsPanes.swift")
        #expect(shortcuts.contains("diagnosticsExpanded = false"))
        #expect(shortcuts.contains("DisclosureGroup(L10n.Shortcuts.Section.diagnostics"))
        let root = try source("UI/Settings/SettingsRootView.swift")
        #expect(root.contains(".animation(tabAnimation, value: route.featureDetail)"))
    }
}
