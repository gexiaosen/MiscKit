import AppKit
import MiscKitCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let settings = AppSettings.shared
    private let hotkeys = HotkeyCenter.shared
    private let doubleTap = DoubleTapMonitor.shared
    private var controller: PanelController<LauncherView>!
    private var statusItem: NSStatusItem?
    private var statusButton: NSStatusBarButton?
    private var featureHosts: FeatureHosts?
    private var menuBarDisplayItems: [NSMenuItem] = []
    private var menuBar: MenuBarCoordinator? { featureHosts?.menuBar }
    private var settingsWindow: NSWindow?
    /// 设置窗上一次关闭时的位置：重建窗口时沿用，体验上跟「同一个窗口」一致。
    private var lastSettingsFrame: NSRect?
    private var permissionTimer: Timer?
    private var wakePermissionObserver: NSObjectProtocol?
    private let reminders = ReminderCenter.shared
    private let reminderPreferences = ReminderPreferences.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 抢不到锁 = 已经有一个我在跑。热键、面板、UserDefaults 都只能有一个主人，
        // 两边同时活着时"偶现的输入框/placeholder 毛病"全是它们互相踩出来的。
        if case .blockedBy(let holder) = ProcessGuard.claimSingleton() {
            Breadcrumbs.event("app.duplex", ["holder": String(holder)])
            exit(0)
        }
        Breadcrumbs.event("app.launch", [
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
        ])
        // 安装新版本时接收分布式通知正常退出，避免依赖 Apple Event 自动化权限。
        DistributedNotificationCenter.default().addObserver(
            forName: .init("app.misckit.quit"), object: Bundle.main.bundleIdentifier, queue: .main) { _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Breadcrumbs.event("app.wake") }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Breadcrumbs.event("app.sleep") }
        }
        NSApp.setActivationPolicy(.accessory)
        migrateMenuBarDataIfNeeded()
        migrateFocusWindowsIfNeeded()
        let hosts = FeatureHosts(isFeatureEnabled: { [weak self] id in self?.settings.isEnabled(id) ?? false })
        hosts.install()
        featureHosts = hosts
        hosts.menuBar.register(ReminderCountdownMenuBarProvider(reminderKind: .water, reminders: reminders))
        hosts.menuBar.register(ReminderCountdownMenuBarProvider(reminderKind: .stand, reminders: reminders))
        hosts.menuBar.onOptionsChanged = { [weak self] in self?.rebuildStatusItem() }
        reminders.onDisplayChanged = { [weak self] in
            self?.menuBar?.providerDidUpdate(.waterReminder)
            self?.menuBar?.providerDidUpdate(.standReminder)
        }
        prewarmMainExecutor()
        FileSearchService.shared.prewarmSpotlightAvailability()
        // 先注册功能，再按开关起生命周期：FeatureRegistry 里没有注册项时 applyLifecycle 不会做任何事。
        BuiltinTools.registerAll()
        // 提醒中枢在 App 侧，生命周期挂到注册表后与其它功能同一条起停路径。
        hosts.attachLifecycles(reminders: reminders)
        applyFeatureLifecycle()
        PermissionCenter.shared.refresh()
        // 剪贴板"几秒前复制的"只能靠盯 changeCount 得知（见 ClipboardWatch 的查证注释）
        if settings.prefillFromClipboard { ClipboardWatch.shared.start() }

        controller = PanelController { panel in
            LauncherView(panel: panel, settings: self.settings)
        }
        controller.prewarm()

        #if DEBUG
        // 调试：指定了要开的面板就顺手展开，省掉"启动完再按一次 ⌥Z"这一步。
        // 只是把面板叫出来，不模拟任何输入。
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_OPEN_PANE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.controller.show()
            }
        }
        #endif

        #if DEBUG
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_OPEN_SETTINGS"] == "1" {
            openSettings()
        }
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_SHOW_COPY_HUD"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                CopyHUDController.shared.showCopied()
            }
        }
        #endif
        hotkeys.onAction = { [weak self] key in
            guard key == HotkeyKeys.summon else { return }
            self?.controller.toggle()
        }
        doubleTap.onTrigger = { [weak self] in self?.controller.toggle() }
        applySummonTrigger()
        observeSummonChange()
        startPermissionWatch()
        observeMenuBarItemChange()
        observeMenuBarDataChange()
        observeFeatureChange()
        observeLanguageChange()
        applyStatusItemVisibility()
        #if DEBUG
        installDebugTrigger()
        #endif
        observeOpenSettings()
        // Sparkle 要求启动完成后再起 updater：菜单/绑定就绪，首次调度也才安全。
        // 静默策略（每日一查、发现新版只标红点）见 UpdateCenter。
        UpdateCenter.shared.start()
    }

    /// 设置页里其它入口（如快捷指令）发来的「打开设置」通知。
    /// 提醒中枢的启动/停止已归 `ReminderFeature` 生命周期，不再在这里手动 start。
    private func observeOpenSettings() {
        NotificationCenter.default.addObserver(
            forName: .misckitOpenSettings, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.openSettings() }
        }
    }

    // MARK: 快捷键（仅保留面板唤起）

    #if DEBUG
    private func debugLogHotkeys() {
        guard ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil else { return }
        let keys = hotkeys.registeredKeys.sorted().joined(separator: ",")
        let error = hotkeys.registrationError ?? "none"
        let monitor = doubleTap.isMonitoring ? 1 : 0
        let comboActive = hotkeys.registeredKeys.contains(HotkeyKeys.summon) ? 1 : 0
        let permission = PermissionCenter.shared.inputMonitoring.rawValue
        FileHandle.standardError.write("hotkeys registered=[\(keys)] error=\(error) mode=\(settings.summonMode.rawValue) comboActive=\(comboActive) doubleTap=\(monitor) inputMonitoring=\(permission)\n".data(using: .utf8)!)
    }
    #endif

    #if DEBUG
    /// 仅当 MISCKIT_DEBUG=1 时生效：`kill -USR1 <pid>` 等价于按一次唤起键。
    /// 用于在没有辅助功能权限的环境里做延迟测量与截图。
    private func installDebugTrigger() {
        guard ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil else { return }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_HOTKEY_PATH"] == "1" {
                // 只走真实唤起回调链路（热键回调 → 面板），不激活、不钉住：
                // 用来复现"自己开了又自己没了"，钉住会把失焦隐藏这条路堵死。
                self.hotkeys.onAction?(HotkeyKeys.summon)
                return
            }
            // 让无边框面板成为 key window，CUA/AX 才能枚举到内容；仅调试构建生效。
            NSApp.activate()
            self.controller.model.previewPinned = true
            self.controller.show()
        }
        source.resume()
        debugSignalSource = source

        // SIGUSR2 = 从 /tmp/misckit-debug-query.txt 读查询并展开面板，结果表打到 stderr
        signal(SIGUSR2, SIG_IGN)
        let inputSource = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        inputSource.setEventHandler { [weak self] in self?.runDebugQuery() }
        inputSource.resume()
        debugInputSource = inputSource

        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openSettings() }
        }
        // 验收用：塞三个合成账户，既看 OTP 工作区的排版，也真走一次 Keychain 写入。
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_OTP_SEED"] == "1" {
            OTPDebugSeed.installSyntheticAccounts()
        }
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_OTP_UNSEED"] == "1" {
            OTPDebugSeed.removeSyntheticAccounts()
        }
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_CALC_SEED"] == "1" {
            CalcDebugSeed.installSyntheticSheets()
        }
        // 调试辅助：测试「计划已改」通知分发与排程时间展示。
        if let posts = Int(ProcessInfo.processInfo.environment["MISCKIT_DEBUG_RESCHEDULE_POST"] ?? "") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.debugPostReschedules(times: posts)
            }
        }
    }

    /// 每次广播后把菜单栏会显示的那句原文打出来，连同一个格式化后的排程时刻。
    private func debugPostReschedules(times: Int) {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        for index in 0...max(0, times) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index)) { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name: .misckitReminderSettingsChanged, object: nil)
                let scheduled = ReminderKind.allCases.compactMap { kind -> String? in
                    guard let date = self.reminders.nextFireDates[kind] else { return nil }
                    return "\(kind.rawValue)=\(formatter.string(from: date))"
                }.joined(separator: " ")
                let line = "[reschedule-sim] #\(index) title=\"\(self.reminders.countdownText ?? "nil")\" \(scheduled)\n"
                FileHandle.standardError.write(line.data(using: .utf8)!)
                guard index == max(0, times) else { return }
                // 跨天那两条只能等真实时段走完才看得见，这里用真实格式化器当场读一遍
                let calendar = Calendar.current
                let tomorrow = calendar.date(byAdding: .day, value: 1,
                                             to: calendar.startOfDay(for: Date()))!
                    .addingTimeInterval(9 * 3600 + 30 * 60)
                let weekday = calendar.date(byAdding: .day, value: 3, to: tomorrow)!
                let probe = "[reschedule-sim] probe 明日=\""
                    + ReminderDisplay.value(now: Date(), next: tomorrow, calendar: calendar)
                    + "\" 跨周末=\"" + ReminderDisplay.value(now: Date(), next: weekday, calendar: calendar)
                    + "\"\n"
                FileHandle.standardError.write(probe.data(using: .utf8)!)

            }
        }
    }

    /// 调试查询：无辅助功能权限也能驱动展开态、核对排序；`MISCKIT_DEBUG_AUTORUN=1` 时执行第一条。
    private func runDebugQuery() {
        controller.show()
        let raw = (try? String(contentsOfFile: "/tmp/misckit-debug-query.txt", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // `<empty>` 用来回到收起态截图；空文件仍按原来的 hosts 兜底。
        let query = raw == "<empty>" ? "" : (raw.isEmpty ? "hosts" : raw)
        controller.model.query = query

        Task { @MainActor in
            let deadline = ContinuousClock.now + .seconds(5)
            while !AppIndex.shared.hasLoaded, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            let started = Date()
            let rows = ToolRegistry.shared.rankedResults(for: MatchInput(text: query))
            let elapsed = Date().timeIntervalSince(started) * 1000
            var dump = String(format: "debug query=\"%@\" apps=%ld rows=%ld query=%.2fms\n",
                              query, AppIndex.shared.apps.count, rows.count, elapsed)
            for (index, row) in rows.enumerated() {
                let icon = row.iconURL == nil ? 0 : 1
                dump += "[\(index)] score=\(row.score) prio=\(row.sortPriority) icon=\(icon) "
                    + "src=\(row.source) key=\(row.key) title=\(row.title)\n"
            }
            FileHandle.standardError.write(dump.data(using: .utf8)!)

            if let path = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_CAPTURE_PANEL"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.capturePanel(to: path)
                }
            }

            // MISCKIT_DEBUG_FILE_OPEN=1：路径查询直接走真实 .openFile 动作（验收用）
            if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_FILE_OPEN"] == "1",
               case .path(let path) = FileQueryParser(
                   aliases: FileAliasStore.shared.aliases,
                   keywords: FeatureKeywordStore.shared.effectiveKeywordSet(for: .files)
               ).parse(query) {
                do {
                    try await ActionDispatcher.perform(.openFile(path.url))
                    FileHandle.standardError.write("file open ok: \(path.url.path)\n".data(using: .utf8)!)
                    controller.hide()
                } catch {
                    FileHandle.standardError.write("file open failed: \(error.localizedDescription)\n".data(using: .utf8)!)
                }
            }

            guard ProcessInfo.processInfo.environment["MISCKIT_DEBUG_AUTORUN"] == "1",
                  let first = rows.first else { return }
            do {
                try await ActionDispatcher.perform(first.action)
                controller.hide()
                FileHandle.standardError.write("autorun ok: \(first.title)\n".data(using: .utf8)!)
            } catch {
                FileHandle.standardError.write("autorun failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            }
        }
    }

    /// 验收用：把当前可见的最大窗口（启动器面板）用 cacheDisplay 画成位图。
    /// 玻璃由 Metal 合成，离屏可能没有像素；看布局/文案/行高足够。
    private func capturePanel(to path: String) {
        let visible = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
        guard let window = visible.max(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }), let view = window.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            NSLog("[panel] capture 失败：找不到面板"); return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            NSLog("[panel] capture 失败：写不出 PNG"); return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            NSLog("[panel] captured %@ (%dx%d) %@", path, rep.pixelsWide, rep.pixelsHigh,
                  NSStringFromRect(window.frame))
        } catch {
            NSLog("[panel] capture 失败：%@", error.localizedDescription)
        }
    }

    private var debugSignalSource: DispatchSourceSignal?
    private var debugInputSource: DispatchSourceSignal?
    #endif

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { false }

    /// 状态栏应用：双击图标 / 重新打开时不要弹任何窗口壳。
    /// 真正的界面由 ⌥Z（或双击修饰键）唤起，设置从状态栏菜单进。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        FeatureRegistry.shared.stopAll()
        featureHosts?.stop()
        Breadcrumbs.event("app.terminate")
    }

    /// 启动时预热主执行器环境，确保无窗口期类加载正常。
    private func prewarmMainExecutor() {
        MainActor.assumeIsolated {
            _ = NSApp.currentEvent
            _ = NSApp.mainMenu
        }
    }

    /// 组合键始终注册，双击只是额外加一条：输入监控被系统收走后，⌥Z 仍然能唤起。
    private func applySummonTrigger() {
        hotkeys.register(key: HotkeyKeys.summon, combo: settings.summonCombo)
        if settings.summonMode == .doubleTap,
           PermissionCenter.shared.inputMonitoring == .granted {
            doubleTap.start(modifier: settings.summonDoubleTapModifier)
        } else {
            doubleTap.stop()
        }
        #if DEBUG
        debugLogHotkeys()
        #endif
    }

    private func observeSummonChange() {
        withObservationTracking {
            _ = settings.summonMode
            _ = settings.summonCombo
            _ = settings.summonDoubleTapModifier
            _ = PermissionCenter.shared.inputMonitoring
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applySummonTrigger()
                self.observeSummonChange()
            }
        }
    }

    /// TCC 在登录初期可能还没就绪，授权也可能在 App 运行中才被勾上：
    /// 定时重读一次，权限到位后自动启用双击；组合键始终注册，不受这个状态影响。
    private func startPermissionWatch() {
        permissionTimer?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissionsIfNeeded() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer

        // 登录后 TCC 就绪通常比进程启动晚一拍；2 秒时强制重放一次。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.refreshPermissionsIfNeeded(forceReapply: true)
        }
        // 睡眠唤醒后全局事件监视器可能失效，重新挂一次双击。
        wakePermissionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissionsIfNeeded(forceReapply: true)
            }
        }
    }

    private func refreshPermissionsIfNeeded(forceReapply: Bool = false) {
        let before = PermissionCenter.shared.inputMonitoring
        PermissionCenter.shared.refresh()
        if forceReapply || PermissionCenter.shared.inputMonitoring != before {
            applySummonTrigger()
        }
    }

    /// 「显示菜单栏图标」改了要当场生效：装上或摘掉状态项，不能等重启。
    private func observeMenuBarItemChange() {
        withObservationTracking {
            _ = settings.showMenuBarItem
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyStatusItemVisibility()
                self.observeMenuBarItemChange()
            }
        }
    }

    private func applyStatusItemVisibility() {
        if settings.showMenuBarItem {
            guard statusItem == nil else { return }
            installStatusItem()
        } else if let item = statusItem {
            if let statusButton { menuBar?.detach(button: statusButton) }
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusButton = nil
        }
    }

    private func applyFeatureLifecycle() {
        #if DEBUG
        let debugAllowsApps = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_NO_INDEX"] == nil
        #else
        let debugAllowsApps = true
        #endif
        AppIndex.shared.setEnabled(settings.isEnabled(.apps) && debugAllowsApps)
        // 已接入内核契约的功能（流量监控 / 文件搜索 / 翻译 / Hosts）在这里按开关统一起停。
        FeatureRegistry.shared.applyLifecycle()
        // App 侧外部入口（统一菜单栏数据源等）跟着开关与偏好重算。
        featureHosts?.applyLifecycle()
        menuBar?.refresh()
    }

    /// 「功能」页的开关改动不落任何现有键的观察路径，所以这里自己盯：
    /// 菜单栏的条目要跟着增减，不能等到下次重启才对齐。
    private func observeFeatureChange() {
        withObservationTracking {
            _ = settings.disabledTools
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyFeatureLifecycle()
                self.rebuildStatusItem()
                self.observeFeatureChange()
            }
        }
    }

    private func observeLanguageChange() {
        withObservationTracking {
            _ = settings.language
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                SettingsPaneIndex.shared.syncLanguage(self.settings.language)
                self.rebuildStatusItem()
                self.settingsWindow?.title = L10n.Settings.windowTitle
                self.observeLanguageChange()
            }
        }
    }

    private func rebuildStatusItem() {
        guard let item = statusItem else { return }
        if let statusButton { menuBar?.detach(button: statusButton) }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
        statusButton = nil
        installStatusItem()
    }

    private func installStatusItem() {
        guard settings.showMenuBarItem else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let mark = menuBarMark()
        if let button = item.button {
            button.image = mark
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: L10n.Menu.togglePanel, action: #selector(togglePanel), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        // 统一菜单栏数据区：按注册顺序直接列出当前可用的数据源，全应用只能显示一项。
        // 不再加「菜单栏显示」分组标题：选项本身（仅图标 / 实时流量 / …）已说明含义。
        rebuildMenuBarDisplayItems(in: menu)
        menu.addItem(.separator())
        let updateItem = menu.addItem(withTitle: L10n.Menu.checkUpdates, action: #selector(UpdateCenter.checkForUpdates), keyEquivalent: "")
        updateItem.target = UpdateCenter.shared
        let settingsItem = menu.addItem(withTitle: L10n.Menu.settings, action: #selector(openSettings), keyEquivalent: "")
        settingsItem.target = self
        let quitItem = menu.addItem(withTitle: L10n.Menu.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quitItem.target = NSApp
        if #available(macOS 27.0, *) {
            // 保持纯文字菜单风格，隐藏系统自动附加的标准图标。
            settingsItem.preferredImageVisibility = .hidden
            quitItem.preferredImageVisibility = .hidden
            updateItem.preferredImageVisibility = .hidden
        }
        item.menu = menu
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil {
            // 菜单栏看不见也测得了：把展开出来的条目打出来
            NSLog("[menu] %@", menu.items.map {
                $0.isSeparatorItem ? "—" : $0.title
            }.joined(separator: " / "))
        }
        #endif
        statusItem = item
        statusButton = item.button
        menuBar?.attach(button: item.button, mark: mark)
    }

    /// logo 原图上不了菜单栏：Template 渲染会把整张图压成单色，白瓦片变成实心色块。
    /// 所以用 Resources/MenuBar/MiscKitMark.png —— 由 Scripts/make-icon-master.swift 同源矢量导出的剪影。
    private func menuBarMark() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "MiscKitMark", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        // 按照系统托盘标准比例缩放，与原生状态栏图标视觉高度保持一致。
        image.size = NSSize(width: 20, height: 14)
        image.accessibilityDescription = "MiscKit"
        return image
    }

    @objc private func menuBarDataSelected(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        settings.menuBarData = MenuBarData(rawValue: raw)
        menuBar?.refresh()
    }

    /// 统一菜单栏选择落盘后立即重画；右键菜单里的状态在下次展开时同步。
    private func observeMenuBarDataChange() {
        withObservationTracking {
            _ = settings.menuBarData
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.menuBar?.refresh()
                self.observeMenuBarDataChange()
            }
        }
    }

    /// 首次启动统一菜单栏选择：旧版两个开关同时开时优先保留「实时流量」。
    private func migrateMenuBarDataIfNeeded() {
        guard !settings.hasStoredMenuBarData else { return }
        settings.menuBarData = MenuBarData.migrated(
            networkMenuBarEnabled: NetworkMonitorPreferences.shared.menuBarEnabled,
            reminderCountdownEnabled: reminderPreferences.reminderCountdownInMenuBar)
    }

    /// 专注时段已从提醒功能提升为通用设置：先把旧提醒文件里的时段搬到 `AppSettings.focusWindows`，
    /// 搬完清空旧字段；新键已存在时以新键为准，不覆盖用户后来在通用设置里的修改。
    private func migrateFocusWindowsIfNeeded() {
        let legacy = reminderPreferences.reminderFocusWindows
        if !settings.hasStoredFocusWindows, !legacy.isEmpty {
            settings.focusWindows = legacy
        }
        if !legacy.isEmpty {
            reminderPreferences.reminderFocusWindows = []
        }
    }

    @objc private func togglePanel() { controller.toggle() }

    /// 每次展开右键菜单都按当前功能开关与提醒计划重算选项：
    /// 功能设置里没开的数据源不出现在菜单里，而不是灰着占位；选中项暂时不可用时按「仅图标」勾选。
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenuBarDisplayItems(in: menu)
    }

    /// 重建「仅图标 + 各可用数据源」这一段菜单项，插在第一个分隔符（打开面板）之后。
    private func rebuildMenuBarDisplayItems(in menu: NSMenu) {
        for item in menuBarDisplayItems {
            menu.removeItem(item)
        }
        menuBarDisplayItems.removeAll()
        let anchorIndex = menu.items.firstIndex(where: \.isSeparatorItem) ?? 1
        let coordinator = menuBar
        let options = coordinator?.menuOptions
            ?? [MenuBarOption(data: .none, title: L10n.Menu.menuBarNone)]
        let selected = coordinator?.effectiveSelection ?? (settings.menuBarData == .none ? .none : settings.menuBarData)
        var insertion = anchorIndex + 1
        for option in options {
            let item = NSMenuItem(title: option.title,
                                  action: #selector(menuBarDataSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = option.data.rawValue
            item.state = selected == option.data ? .on : .off
            menu.insertItem(item, at: insertion)
            insertion += 1
            menuBarDisplayItems.append(item)
        }
    }

    #if DEBUG
    /// 验收用：`MISCKIT_DEBUG_CAPTURE=/tmp/x.png` 把设置窗画成位图。
    /// 走 `cacheDisplay` 而不是 `screencapture` —— 前者是视图自己画，不需要屏幕录制权限。
    /// ⚠ 已知局限：Liquid Glass 由 Metal 合成，离屏可能没有像素，抓到的是"去掉玻璃"的那层。
    private func captureSettingsIfNeeded(_ window: NSWindow) {
        guard let path = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_CAPTURE"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                NSLog("[settings] capture 失败：拿不到位图上下文"); return
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]),
                  (try? png.write(to: URL(fileURLWithPath: path))) != nil else {
                NSLog("[settings] capture 失败：写不出 PNG"); return
            }
            NSLog("[settings] captured %@ (%dx%d)", path, rep.pixelsWide, rep.pixelsHigh)
        }
    }
    #endif

    /// 红绿灯对齐标签：圆点左缘与图标左缘同一条线（`SettingsChrome.inset`），自身上=左。
    ///
    /// ⚠ 只能改 frame，**不能把按钮搬进自建容器**：标准窗口按钮一旦离开原标题栏视图，
    /// AppKit 就不再把命中转给它 —— 上一版正是这样把三个按钮点没了的。
    /// 偏移量按按钮实际尺寸自标定（12pt 圆点居中于按钮 frame），不写死数字。
    ///
    /// AppKit 在首次展示/重新布局标题栏时会把按钮 frame 重置回系统默认位置，
    /// 所以窗口显示后、尺寸变化或重新成为主窗口时都要重新对齐一次。
    private func alignTrafficLights(in window: NSWindow) {
        guard let close = window.standardWindowButton(.closeButton),
              let bar = close.superview else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3 else { return }
        let pitch = buttons.count > 1 ? buttons[1].frame.minX - buttons[0].frame.minX : 20
        let hInset = (buttons[0].frame.width - SettingsChrome.trafficLightDiameter) / 2
        let vInset = (buttons[0].frame.height - SettingsChrome.trafficLightDiameter) / 2
        let x = SettingsChrome.inset - hInset
        let y = bar.bounds.height - SettingsChrome.inset - SettingsChrome.trafficLightDiameter - vInset
        for (index, button) in buttons.enumerated() {
            button.setFrameOrigin(NSPoint(x: x + CGFloat(index) * pitch, y: y))
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil {
            let hit = bar.hitTest(NSPoint(x: SettingsChrome.inset + 6,
                                          y: y + buttons[0].frame.height / 2))
            NSLog("[settings] lights 圆点左上=(%.1f, %.1f) 命中=%@ bar=%.0f",
                  x + hInset,
                  bar.bounds.height - y - vInset - SettingsChrome.trafficLightDiameter,
                  hit is NSButton ? "按钮（点得到）" : "空（点不到！）",
                  bar.bounds.height)
        }
        #endif
    }

    @objc private func openSettings() {
        // accessory 应用没有主菜单，showSettingsWindow: 没有接收者；自建窗口才能稳定打开。
        if settingsWindow == nil {
            // 不能用 NSWindow(contentViewController:)：那条路会把 hosting view 钉到
            // contentLayoutRect（实测 900×488），标题栏那 32pt 永远留给透明背景，
            // 玻璃外框就少一条，红绿灯落在玻璃外面看着像"又加了一层透明的"。
            // 直接把铺满安全区的 hosting view 当 contentView，玻璃才吃满整窗。
            let hosting = FullBleedHostingView(rootView: SettingsRootView())
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0,
                                                      width: SettingsWindowSize.width,
                                                      height: SettingsWindowSize.height),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                              .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = L10n.Settings.windowTitle
            // 外框那层 Liquid Glass 得有桌面可透：标题栏透明、窗口不许不透明、
            // 也不要那条分隔线（内容卡自己带描边）。红绿灯位置保持系统默认。
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.delegate = self
            window.contentMinSize = NSSize(width: SettingsChrome.minWidth, height: SettingsChrome.minHeight)
            if let lastSettingsFrame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(lastSettingsFrame) }) {
                window.setFrame(lastSettingsFrame, display: false)
            } else {
                window.center()
            }
            alignTrafficLights(in: window)
            #if DEBUG
            if ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil {
                // 验收探针：fullSizeContentView 没落地时，窗口会比内容高出一条标题栏，
                // 红绿灯就落在玻璃外面（看着像"上面又加了一层透明的"）。
                let f = window.frame, c = window.contentLayoutRect
                NSLog("[settings] frame=%.0fx%.0f layout=%.0fx%.0f mask=%d",
                      f.width, f.height, c.width, c.height, window.styleMask.rawValue)
            }
            captureSettingsIfNeeded(window)
            #endif
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        guard let window = settingsWindow else { return }
        // 首次打开做一次短淡入；已经可见时只前置，避免每次点设置都闪一下。
        if window.isVisible {
            window.makeKeyAndOrderFront(nil)
            alignTrafficLights(in: window)
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.alignTrafficLights(in: window)
            }
            return
        }
        let duration = AccessibilityPreferences.shared.motionDuration(Layout.Motion.settingsOpen)
        window.alphaValue = duration > 0 ? 0 : 1
        window.makeKeyAndOrderFront(nil)
        // 首次展示时 AppKit 会重新布局标题栏并把红绿灯放回系统默认位置，展示后再对齐一次。
        alignTrafficLights(in: window)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.alignTrafficLights(in: window)
        }
        guard duration > 0 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }
    }

    /// 设置窗切回前台、调整尺寸或屏幕参数变化时，AppKit 可能重新排标题栏，红绿灯重新落位。
    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        alignTrafficLights(in: window)
    }

    func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        alignTrafficLights(in: window)
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        alignTrafficLights(in: window)
    }

    /// 设置窗关掉时做两件事：
    /// 1. 预览的钉住必须一起退：否则面板从此不再响应失焦隐藏，`stateIsStale` 也永远不算过期。
    ///    （切页签那条路由由 GeneralPane.onDisappear 管）
    /// 2. 放掉窗口本身：`isReleasedWhenClosed = false` 时我们持有它，不置 nil 的话整棵设置页
    ///    SwiftUI 树会跟着进程常驻。下次打开按上次的窗口位置重建（屏幕已不在就回到居中）。
    func windowWillClose(_ notification: Notification) {
        if controller.model.previewPinned {
            controller.model.previewPinned = false
            controller.hide()
        }
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        lastSettingsFrame = window.frame
        settingsWindow = nil
    }
}
