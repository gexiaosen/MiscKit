import AppKit
import CoreGraphics
import MiscKitCore
import Observation

/// 提醒的运行时中枢：唯一持有"下一次触发"的地方。
///
/// 调度用单触发器按秒对齐：排程持久化在提醒功能自己的设置里，重启与休眠唤醒沿用原排程，
/// 过期较久时沿原节奏推到下一个未来时刻，既不重置倒计时也不补发一串。
/// 到点先过不打扰判定，再弹屏幕中央的浮层（`ReminderOverlayController`）。
@MainActor
@Observable
final class ReminderCenter {
    static let shared = ReminderCenter()

    private let settings = AppSettings.shared
    private let reminderPreferences = ReminderPreferences.shared
    private let log = ReminderLogStore.shared
    private let calendar = Calendar.current

    /// 每个种类当前排定的触发时刻；nil 表示该计划未启用或时段无效。
    private(set) var nextFireDates: [ReminderKind: Date] = [:]
    private(set) var remainingSeconds: [ReminderKind: Int] = [:]
    private var timer: Timer?
    private var observers: [any NSObjectProtocol] = []
    private var lastPublishedCountdowns: [ReminderKind: String] = [:]

    /// 菜单栏倒计时数据的唯一取数入口：由 AppDelegate 挂到统一菜单栏协调器，避免两处各起一个计时器。
    var onDisplayChanged: (() -> Void)?

    /// 上一次见过的计划快照：字段没动的 kind 不改它的排程，
    /// 动了的从「此刻」重计——把已排好的未来时刻再喂给调度器会每次往后滑一个间隔。
    private var planSnapshots: [ReminderKind: ReminderPlan] = [:]

    /// 某个提醒计划自己的分钟级倒计时，供菜单栏对应数据源直接取用。
    func countdownText(for kind: ReminderKind) -> String? {
        guard let next = nextFireDates[kind] else { return nil }
        return ReminderDisplay.menuBarValue(now: Date(), next: next, calendar: calendar)
    }

    /// 所有提醒里更早到期的那个倒计时（调试/旧入口用）；菜单栏按种类分别读取。
    var countdownText: String? {
        let now = Date()
        var nearest: Date?
        for kind in ReminderKind.allCases {
            guard let next = nextFireDates[kind] else { continue }
            if nearest == nil || next < nearest! { nearest = next }
        }
        guard let nearest else { return nil }
        return ReminderDisplay.menuBarValue(now: now, next: nearest, calendar: calendar)
    }

    /// 看的是**生效**计划而不是已写盘的字典：没动过设置时 reminderPlans 是空的，
    /// 但两种默认计划照样在跑。是否在菜单栏展示由统一菜单栏选择控制。
    func isCountdownVisible(for kind: ReminderKind) -> Bool {
        settings.isEnabled(.reminder) && reminderPreferences.plan(for: kind).enabled
    }

    // MARK: 生命周期

    func start() {
        guard timer == nil else { return }
        // 先认回上次退出前写下的排程：重启后倒计时接着走，而不是从此刻重新计满一个间隔。
        for kind in ReminderKind.allCases {
            nextFireDates[kind] = reminderPreferences.scheduledFire(for: kind)
            planSnapshots[kind] = reminderPreferences.plan(for: kind)
        }
        rescheduleAll()
        // 1 秒对齐：既要按时弹，也要让面板卡的秒级倒计时走得动。
        // 菜单栏只到分钟，`updateRemaining` 比出文字变化才会重绘。
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        #if DEBUG
        // 验收用：立刻弹一次屏幕提醒，不用等一个真实间隔。
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG_POST_REMINDER"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.presentReminder(.water)
            }
        }
        #endif

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // 唤醒后沿用原排程：还没到点的继续倒数，睡眠期间错过的按原节奏顺延，不从醒来时刻重置
                self?.rescheduleAll()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .misckitReminderSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rescheduleAll() }
        })
        // 功能开关不再在这里自己观察：启停由 `FeatureRegistry` 经 App 侧生命周期驱动。
        // 关掉功能时调用 `stop(clearSchedule: true)` 清掉排程，重新打开从此刻起算；
        // 正常退出只停表，排程留在磁盘上给下次启动认回。
    }

    /// `clearSchedule` 为真表示功能被关闭（而不是正常退出）：同时清掉持久化排程，
    /// 重新打开时从此刻起算，不补发关掉期间错过的提醒。
    func stop(clearSchedule: Bool = false) {
        timer?.invalidate()
        timer = nil
        for token in observers {
            NotificationCenter.default.removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observers.removeAll()
        planSnapshots.removeAll()
        nextFireDates.removeAll()
        remainingSeconds.removeAll()
        lastPublishedCountdowns.removeAll()
        if clearSchedule {
            reminderPreferences.clearScheduledFires()
        }
    }

    // MARK: 调度

    private func rescheduleAll() {
        let now = Date()
        for kind in ReminderKind.allCases {
            let plan = reminderPreferences.plan(for: kind)
            let previous = planSnapshots[kind]
            planSnapshots[kind] = plan
            guard settings.isEnabled(.reminder) else {
                // 整件功能关掉：不排下一次，tick 自然到不了点，浮层也就不会弹
                applyNextFire(nil, for: kind)
                continue
            }
            applyNextFire(ReminderScheduler.rescheduled(now: now, previous: previous,
                                                        current: plan,
                                                        existing: nextFireDates[kind],
                                                        calendar: calendar),
                          for: kind)
        }
        updateRemaining(now: now)
    }

    /// 内存排程与磁盘排程一起改，保持重启后可恢复。
    private func applyNextFire(_ date: Date?, for kind: ReminderKind) {
        nextFireDates[kind] = date
        reminderPreferences.setScheduledFire(date, for: kind)
    }

    private func tick() {
        let now = Date()
        for kind in ReminderKind.allCases {
            guard let scheduled = nextFireDates[kind] else { continue }
            // 时钟被手动改过、或系统睡过一觉：落后超过容差就沿原节奏顺延，不补弹也不重置。
            if now.timeIntervalSince(scheduled) > ReminderScheduler.lateTolerance {
                let plan = reminderPreferences.plan(for: kind)
                applyNextFire(ReminderScheduler.rolledForward(now: now, from: scheduled,
                                                              plan: plan, calendar: calendar),
                              for: kind)
                continue
            }
            if now >= scheduled {
                deliver(kind: kind, at: now)
            }
        }
        updateRemaining(now: now)
    }

    private func updateRemaining(now: Date) {
        for kind in ReminderKind.allCases {
            remainingSeconds[kind] = ReminderScheduler.remaining(now: now, next: nextFireDates[kind])
        }
        var changed = false
        for kind in ReminderKind.allCases {
            let text = countdownText(for: kind)
            if text != lastPublishedCountdowns[kind] {
                lastPublishedCountdowns[kind] = text
                changed = true
            }
        }
        if changed { onDisplayChanged?() }
    }

    /// 到点：先判打扰，再弹。被抑制时静默顺延，不记完成也不记稍后。
    private func deliver(kind: ReminderKind, at now: Date) {
        let plan = reminderPreferences.plan(for: kind)
        let next = ReminderScheduler.nextFire(now: now, lastDue: now, plan: plan, calendar: calendar)
        applyNextFire(next, for: kind)

        let context = Self.currentContext(now: now, settings: settings, calendar: calendar)
        guard !ReminderSuppression.isSuppressed(at: now, context: context,
                                                blacklist: reminderPreferences.reminderSuppressionBlacklist,
                                                calendar: calendar) else { return }
        // 锁屏 / 显示器睡眠时浮层叫不出来，这次直接跳过（和睡眠错过不补发一致）
        guard Self.screenCanShowReminder else { return }
        presentReminder(kind)
    }

    private func presentReminder(_ kind: ReminderKind) {
        let plan = reminderPreferences.plan(for: kind)
        ReminderOverlayController.shared.show(
            kind: kind,
            snoozeMinutes: plan.snoozeMinutes,
            onComplete: { [weak self] in self?.markCompleted(kind) },
            onSnooze: { [weak self] in self?.markSnoozed(kind) }
        )
    }

    /// 屏幕睡着、锁屏时窗口不会出现在用户眼前；此时跳过这次，不补发。
    private static var screenCanShowReminder: Bool {
        guard !NSScreen.screens.isEmpty else { return false }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return false }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           session["CGSSessionScreenIsLocked"] as? Bool == true {
            return false
        }
        return true
    }

    // MARK: 用户处置

    /// 完成：重置到下一个整间隔，并记一次完成。
    func markCompleted(_ kind: ReminderKind) {
        let now = Date()
        log.record(ReminderRecord(kind: kind, date: now, outcome: .completed))
        applyNextFire(ReminderScheduler.nextFire(now: now, lastDue: now,
                                                 plan: reminderPreferences.plan(for: kind),
                                                 calendar: calendar),
                      for: kind)
        updateRemaining(now: now)
    }

    /// 稍后：只顺延 snooze 时长，不计入完成次数。
    func markSnoozed(_ kind: ReminderKind) {
        let now = Date()
        let plan = reminderPreferences.plan(for: kind)
        log.record(ReminderRecord(kind: kind, date: now, outcome: .snoozed))
        applyNextFire(ReminderScheduler.snoozed(from: now, plan: plan, calendar: calendar), for: kind)
        updateRemaining(now: now)
    }

    func todayCount(_ kind: ReminderKind) -> Int {
        log.count(kind: kind, on: Date())
    }

    func dailyCounts(_ kind: ReminderKind, days: Int) -> [(day: Date, count: Int)] {
        log.dailyCounts(kind: kind, days: days, now: Date())
    }

    // MARK: 打扰上下文采集

    private static func currentContext(now: Date, settings: AppSettings,
                                       calendar: Calendar) -> ReminderContext {
        let front = NSWorkspace.shared.frontmostApplication
        return ReminderContext(
            frontmostBundleID: front?.bundleIdentifier,
            hasFullscreenWindow: hasFullscreenWindow(ownerPID: front?.processIdentifier),
            focusWindows: settings.focusWindows)
    }

    /// 前台 App 是否有一个铺满整块屏幕的普通层窗口。只读窗口几何，不需要屏幕录制权限。
    private static func hasFullscreenWindow(ownerPID: pid_t?) -> Bool {
        guard let ownerPID,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        let frames = NSScreen.screens.map(\.frame)
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == ownerPID,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { continue }
            // CGRect 也满足 contains(_:)，必须写 where: 才不会被解析成元素相等判断
            let covers = frames.contains(where: { screen in
                width >= screen.width * 0.98 && height >= screen.height * 0.98
            })
            if covers { return true }
        }
        return false
    }
}

extension Notification.Name {
    /// 设置页改过计划后广播，让中枢立刻重排而不是等下一次对齐。
    static let misckitReminderSettingsChanged = Notification.Name("app.misckit.reminderSettingsChanged")
}
