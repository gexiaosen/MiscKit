import Foundation
import Testing

@testable import MiscKitCore

private func makeSuite() -> (defaults: UserDefaults, suite: String) {
    let suite = "misckit-settings-\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

private func cleanup(_ defaults: UserDefaults, _ suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

/// 不碰 `launchAtLogin`：它的 didSet 会真的注册/注销登录项，测试里不许动系统状态。
@MainActor
@Suite("设置：默认值与落盘")
struct AppSettingsTests {
    @Test("空域上是出厂默认")
    func factoryDefaults() {
        L10n.withLanguage(.zhHans) {
            let (defaults, suite) = makeSuite()
            defer { cleanup(defaults, suite) }
            let settings = AppSettings(store: defaults)
            #expect(settings.language == .system)
            #expect(settings.placeholderText == "起飞吧！")
            #expect(settings.position == .cursorScreen)
            #expect(settings.appearance == .system)
            #expect(settings.showMenuBarItem)
            #expect(settings.hideOnBlur)
            #expect(settings.prefillFromClipboard)
        }

        L10n.withLanguage(.en) {
            let (defaults, suite) = makeSuite()
            defer { cleanup(defaults, suite) }
            let settings = AppSettings(store: defaults)
            #expect(settings.placeholderText == "Ready to launch!")
        }
    }

    @Test("界面语言切换落盘并在未自定义提示词时跟随语言")
    func languagePersistence() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }

        let first = AppSettings(store: defaults)
        #expect(first.language == .system)
        first.language = .en
        #expect(first.placeholderText == "Ready to launch!")

        let second = AppSettings(store: defaults)
        #expect(second.language == .en)
        #expect(second.placeholderText == "Ready to launch!")

        second.language = .zhHans
        #expect(second.placeholderText == "起飞吧！")

        let third = AppSettings(store: defaults)
        #expect(third.language == .zhHans)
    }

    @Test("改过的值重开还在，没改过的仍回默认")
    func persistsAcrossReopen() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }
        let first = AppSettings(store: defaults)
        first.showMenuBarItem = false
        first.hideOnBlur = false
        first.placeholderText = "找点什么"
        first.position = .screenCenter
        first.appearance = .dark

        let second = AppSettings(store: defaults)
        #expect(!second.showMenuBarItem)
        #expect(!second.hideOnBlur)
        #expect(second.placeholderText == "找点什么")
        #expect(second.position == .screenCenter)
        #expect(second.appearance == .dark)
        #expect(second.prefillFromClipboard, "没动过的项不该被别人的落盘带着变")
    }

    @Test("已删功能的旧键在建实例时清掉，不会留在域里等复活")
    func removedFeatureKeyIsPurged() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }
        defaults.set(0.45, forKey: "settings.glassDim")
        defaults.set(1.6, forKey: "settings.motionScale")
        defaults.set(30, forKey: "settings.otpKeyReminderDays")
        defaults.set(true, forKey: "settings.otpSiteBadgesEnabled")
        defaults.set(try? JSONEncoder().encode(["app.com.example": HotkeyCombo(keyCode: 8, carbonModifiers: 1 << 8)]),
                     forKey: "settings.hotkeys.v1")
        defaults.set(try? JSONEncoder().encode(["com.example": HotkeyCombo(keyCode: 8, carbonModifiers: 1 << 8)]),
                     forKey: "settings.appHotkeys")
        _ = AppSettings(store: defaults)
        #expect(defaults.object(forKey: "settings.glassDim") == nil)
        #expect(defaults.object(forKey: "settings.motionScale") == nil, "动效倍率已删，旧值要清掉")
        #expect(defaults.object(forKey: "settings.otpKeyReminderDays") == nil)
        #expect(defaults.object(forKey: "settings.otpSiteBadgesEnabled") == nil)
        #expect(defaults.object(forKey: "settings.hotkeys.v1") == nil, "动作快捷键已删，旧绑定要清掉")
        #expect(defaults.object(forKey: "settings.appHotkeys") == nil, "旧版应用快捷键键要清掉")
    }

    @Test("功能开关落盘：关掉的重开还是关着，没关的照常开着")
    func disabledToolsPersist() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }
        let first = AppSettings(store: defaults)
        #expect(first.isEnabled(.hosts), "出厂状态所有功能都该是开的")
        first.setEnabled(.hosts, false)
        first.setEnabled(.calc, false)
        #expect(!first.isEnabled(.hosts))
        #expect(first.disabledTools == ["hosts", "calc"])

        let second = AppSettings(store: defaults)
        #expect(!second.isEnabled(.hosts))
        #expect(!second.isEnabled(.calc))
        #expect(second.isEnabled(.otp), "只关掉某两件不该把别的带走")

        second.setEnabled(.hosts, true)
        #expect(second.isEnabled(.hosts))
        #expect(second.disabledTools == ["calc"], "打开后不许把同一个 id 再塞一遍")
    }

    @Test("内置默认提示词（含旧版持久化残留或切语言时 TextField 回写）不会锁死后续语言切换")
    func builtInDefaultPlaceholderDoesNotFreezeAcrossLanguageSwitches() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }

        // 模拟旧版或前一次失焦把中文默认文案写入 UserDefaults
        defaults.set("起飞吧！", forKey: "settings.placeholderText")
        let settings = AppSettings(store: defaults)
        #expect(defaults.object(forKey: "settings.placeholderText") == nil)

        // 切到英文后，即使 TextField 在重建前把旧语言默认文案回写进绑定，也不应冻结为自定义值
        settings.language = .en
        settings.placeholderText = "起飞吧！"
        #expect(settings.placeholderText == "Ready to launch!")
        #expect(defaults.object(forKey: "settings.placeholderText") == nil)

        // 切回系统/中文继续跟随语言；自定义文本仍照常持久化；手工改回内置默认后重新解锁跟随
        L10n.withLanguage(.zhHans) {
            settings.language = .system
            #expect(settings.placeholderText == "起飞吧！")
            #expect(settings.language.label == "跟随系统")
            #expect(AppearanceMode.system.label == "跟随系统")
            #expect(PanelPosition.cursorScreen.label == "跟随光标")
        }

        settings.placeholderText = "Search..."
        settings.language = .zhHans
        #expect(settings.placeholderText == "Search...")

        settings.placeholderText = "起飞吧！"
        settings.language = .en
        #expect(settings.placeholderText == "Ready to launch!")
    }

    @Test("统一菜单栏选择：默认实时流量、可落盘并重置为仅图标")
    func menuBarDataDefaultsAndPersists() {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }

        let first = AppSettings(store: defaults)
        #expect(first.menuBarData == .networkRate)
        #expect(!first.hasStoredMenuBarData)

        first.menuBarData = .none
        let second = AppSettings(store: defaults)
        #expect(second.menuBarData == .none)
        #expect(second.hasStoredMenuBarData)

        second.menuBarData = .standReminder
        #expect(AppSettings(store: defaults).menuBarData == .standReminder)
    }

    @Test("旧版菜单栏开关迁移：流量优先，其次喝水提醒，否则仅图标")
    func menuBarDataMigration() {
        #expect(MenuBarData.migrated(networkMenuBarEnabled: true, reminderCountdownEnabled: true) == .networkRate)
        #expect(MenuBarData.migrated(networkMenuBarEnabled: true, reminderCountdownEnabled: false) == .networkRate)
        #expect(MenuBarData.migrated(networkMenuBarEnabled: false, reminderCountdownEnabled: true) == .waterReminder)
        #expect(MenuBarData.migrated(networkMenuBarEnabled: false, reminderCountdownEnabled: false) == .none)
    }

    @Test("过渡版已落盘的 reminderCountdown 自动归到喝水提醒")
    func legacyReminderCountdownValueMigratesToWater() throws {
        let (defaults, suite) = makeSuite()
        defer { cleanup(defaults, suite) }
        defaults.set(try JSONEncoder().encode("reminderCountdown"), forKey: "settings.menuBarData.v1")
        let settings = AppSettings(store: defaults)
        #expect(settings.menuBarData == .waterReminder)
        #expect(settings.hasStoredMenuBarData)
    }
}

@MainActor
@Suite("设置：通用专注时段")
struct FocusScheduleSettingsTests {
    @Test("默认无专注时段；添加后落盘，重开仍在")
    func persistsAcrossReopen() {
        let suite = "misckit-focus-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppSettings(store: defaults)
        #expect(first.focusWindows.isEmpty)
        #expect(!first.hasStoredFocusWindows)

        let window = MinuteWindow(start: MinuteOfDay(hour: 9, minute: 0),
                                  end: MinuteOfDay(hour: 10, minute: 0))
        first.focusWindows.append(window)

        let second = AppSettings(store: defaults)
        #expect(second.hasStoredFocusWindows)
        #expect(second.focusWindows == [window])
    }

    @Test("通用专注时段判定：区间内生效，区间外不生效")
    func activeWindow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let window = MinuteWindow(start: MinuteOfDay(hour: 14, minute: 0),
                                  end: MinuteOfDay(hour: 15, minute: 0))
        let inside = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 14, minute: 30))!
        let outside = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 15, minute: 1))!
        #expect(FocusSchedule.isActive(at: inside, windows: [window], calendar: calendar))
        #expect(!FocusSchedule.isActive(at: outside, windows: [window], calendar: calendar))
    }
}
