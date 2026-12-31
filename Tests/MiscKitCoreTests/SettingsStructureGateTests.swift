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

    @Test("五个分类顺序排列，关于紧跟数据，侧栏图标无底色")
    func navigationStructure() throws {
        let root = try source("UI/Settings/SettingsRootView.swift")
        #expect(root.contains("case general, launcher, tools, data, about"))
        #expect(root.contains("static let primary: [SettingsTab] = [.general, .launcher, .tools, .data, .about]"))
        #expect(!root.contains("case shortcuts") && !root.contains("ShortcutsPane"))
        #expect(root.contains("ForEach(SettingsTab.primary)"))
        #expect(!root.contains("tabRow(.about)"), "关于不再作为固定底部的独立行")
        #expect(!root.contains("var tint:") && !root.contains(".fill(tab.tint)"))
        #expect(!root.contains("RoundedRectangle(cornerRadius: 6"), "分类符号外不再铺圆角色块")
        #expect(!root.contains("case .quicklinks") && !root.contains("case .reminders")
                && !root.contains("case .permissions"))
    }

    @Test("所有功能卡片都能进详情，功能页保持搜索、筛选与两列紧凑卡片")
    func featureDetails() throws {
        let features = try source("UI/Settings/FeaturesPane.swift")
        #expect(!features.contains("FeatureCatalog.hasSettings(for:"), "可点进详情不再只限少数功能")
        #expect(!features.contains("private static let detailTools"))
        #expect(!features.contains("[.quicklink, .snippet, .reminder]"))
        #expect(!features.contains("FeatureManageButton"), "去掉只给少数功能使用的「管理」按钮")
        #expect(features.contains("onOpen: { route.showDetail(row.id) }"), "整张卡片都可点进详情")
        #expect(features.contains("QuickContentPane(initialMode: .links, showsModeSwitch: false)"))
        #expect(features.contains("QuickContentPane(initialMode: .snippets, showsModeSwitch: false)"))
        #expect(features.contains("ReminderSettingsPane(settings: settings)"))
        #expect(features.contains("OTPSettingsPane(settings: settings)"))
        #expect(features.contains("FeatureKeywordDetailPane(toolID: id)"))
        #expect(features.contains("FeatureGuideSection(toolID: toolID)"), "详情头部下方统一承载固定功能介绍模板")
        #expect(features.contains("FeatureCatalog.guide(for: toolID)"), "介绍文案来自 Core 元数据")
        #expect(features.contains("L10n.Features.Guide.title") && features.contains("L10n.Features.Guide.example"))
        #expect(features.contains("guide.points") && features.contains("guide.example.input") && features.contains("guide.example.result"))
        #expect(!features.contains("FeatureUsageIntro"), "旧单句介绍已由固定模板替换")
        #expect(features.contains("L10n.Features.searchPlaceholder"))
        #expect(features.contains("FeatureFilter.allCases"))
        #expect(features.contains("LazyVGrid("), "功能目录保持两列紧凑卡片")
        #expect(!features.contains("keywordChips"), "功能主页不再平铺关键词 chips")
        let reminder = try source("UI/Reminder/ReminderPane.swift")
        #expect(reminder.contains("SettingsRoute.shared.openFeature(.reminder)"))
    }

    @Test("关键词与功能专属配置只放在各自功能详情里")
    func keywordOwnership() throws {
        let editor = try source("UI/Settings/FeatureKeywordEditor.swift")
        #expect(editor.contains("struct FeatureKeywordEditor: View"))
        #expect(editor.contains("FeatureKeywordStore.shared"))
        #expect(editor.contains("L10n.Features.Keywords.defaults"))
        #expect(editor.contains("L10n.Features.Keywords.clear"))
        #expect(editor.contains("L10n.Features.Keywords.sectionMeeting"))
        #expect(editor.contains("struct FeatureKeywordSectionHeader: View"))
        #expect(editor.contains("FeatureCatalog.matchMode(for: toolID)"))
        #expect(editor.contains("L10n.Features.Keywords.sectionOptional"), "应用/文件显示可选快捷入口词标题")
        #expect(editor.contains("L10n.Features.Keywords.badgeAutoPrimary"), "应用/文件标出自动匹配为主")
        #expect(!editor.contains("L10n.Features.Keywords.note"), "详情页不再铺说明段落")
        #expect(!editor.contains("L10n.Features.Keywords.footer"), "详情页不再铺底部说明")
        #expect(!editor.contains("L10n.Features.Keywords.empty"), "空态不重复占位，直接用输入行引导添加")
        #expect(!editor.contains("defaultsHint"), "默认词只用一个锁图标与分组标题，不再堆提示文案")
        #expect(editor.contains("MKTextField("))
        #expect(editor.contains("MKButton("))
        let controls = try source("UI/SettingsControls.swift")
        #expect(controls.contains("struct MKTextFieldHost"))
        #expect(controls.contains("centerYAnchor.constraint(equalTo: host.centerYAnchor)"), "输入框占位与文字垂直居中")

        let features = try source("UI/Settings/FeaturesPane.swift")
        #expect(!features.contains("noteQuicklink"))
        #expect(!features.contains("noteSnippet"))
        #expect(!features.contains("noteApps"))
        #expect(!features.contains("noteMeeting"))
        #expect(!features.contains("noteGitHub"))

        let reminder = try source("UI/Settings/SettingsPanes.swift")
        #expect(reminder.contains("FeatureKeywordEditor(toolID: .reminder)"))
        #expect(reminder.contains("FeatureKeywordSectionHeader(toolID: .reminder)"))
        let otp = try source("UI/Settings/OTPBackupSettings.swift")
        #expect(otp.contains("FeatureKeywordEditor(toolID: .otp)"))
        #expect(otp.contains("FeatureKeywordSectionHeader(toolID: .otp)"))
        #expect(otp.contains("OTPBackupSettingsContent(settings: settings)"))

        let quick = try source("UI/Settings/QuicklinkPane.swift")
        #expect(!quick.contains("topNote"), "快捷网址/片段详情不再铺绑定说明段落")
    }

    @Test("OTP 备份只存在于 OTP 自己的管理页，不回流全局页")
    func otpBackupOwnership() throws {
        let data = try source("UI/Settings/DataSettingsPane.swift")
        #expect(!data.contains("OTPBackupSettingsContent"))
        #expect(!data.contains("OTPSettingsPane"))
        #expect(!data.contains("otpBackupEnabled"))
        #expect(!data.contains("settings:"), "数据页只保留跨功能能力，不再为了 OTP 持有 settings")
        let root = try source("UI/Settings/SettingsRootView.swift")
        #expect(root.contains("DataSettingsPane()"))
        #expect(!root.contains("DataSettingsPane(settings: settings)"))
        #expect(root.contains("case \"otp\": showDetail(.otp)"))
        let otp = try source("UI/Settings/OTPBackupSettings.swift")
        #expect(otp.contains("struct OTPSettingsPane: View"))
        #expect(otp.contains("OTPBackupSettingsContent(settings: settings)"))
    }

    @Test("通用、启动器、数据与权限各只承担自己的设置")
    func pageOwnership() throws {
        let root = try source("UI/Settings/SettingsRootView.swift")
        let general = root.components(separatedBy: "struct GeneralPane: View {").last?
            .components(separatedBy: "struct AboutPane: View {").first ?? ""
        #expect(general.contains("settings.language") && general.contains("settings.appearance"))
        #expect(general.contains("settings.launchAtLogin") && general.contains("settings.showMenuBarItem"))
        #expect(general.contains("SummonSettingsSection(settings: settings)"), "唤起方式归属于通用页")
        #expect(!general.contains("settings.position") && !general.contains("settings.placeholderText"))
        #expect(!general.contains("UserContentBackupSettingsContent"))

        let launcher = try source("UI/Settings/LauncherPane.swift")
        #expect(launcher.contains("settings.position") && launcher.contains("settings.placeholderText"))
        #expect(launcher.contains("settings.hideOnBlur") && launcher.contains("settings.prefillFromClipboard"))
        #expect(!launcher.contains("settings.motionScale") && !launcher.contains("preview"),
                 "动效区块已删，不再留在启动器页")

        let data = try source("UI/Settings/DataSettingsPane.swift")
        #expect(data.contains("UserContentBackupSettingsContent()"))
        #expect(!data.contains("OTPBackupSettingsContent"))
        #expect(!data.contains("OTPSettingsPane"))
        #expect(data.contains("PermissionsSettingsContent()"))
    }

    @Test("退出工作区后把焦点还给顶部输入框，Esc 阶梯不中断")
    func workspaceExitRestoresSearchFocus() throws {
        let launcher = try source("UI/LauncherView.swift")
        #expect(launcher.contains(".onChange(of: pinnedWorkspace) { old, new in"))
        #expect(launcher.contains("if old != nil, new == nil"))
        #expect(launcher.contains("restoreSearchFocus()"))
        #expect(launcher.contains("searchFocused = true"))
    }

    @Test("设置窗尺寸不被功能详情撑高，红绿灯在展示与窗口变化后重新对齐")
    func settingsWindowChrome() throws {
        let components = try source("UI/Components.swift")
        #expect(components.contains("sizingOptions = []"), "NSHostingView 不向窗口回写内容最小高度")
        let app = try source("App/AppDelegate.swift")
        #expect(app.contains("alignTrafficLights(in: window)"), "展示后重新对齐红绿灯")
        #expect(app.contains("windowDidBecomeKey") && app.contains("windowDidBecomeMain"))
        #expect(app.contains("windowDidResize"), "窗口尺寸变化后重新对齐红绿灯")
    }

    @Test("减少动态效果继续覆盖详情切页")
    func detailMotion() throws {
        let root = try source("UI/Settings/SettingsRootView.swift")
        #expect(root.contains(".animation(tabAnimation, value: route.featureDetail)"))
    }
}
