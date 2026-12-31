import Foundation
import os

/// 提醒种类。两套计划完全独立：各自的开关、间隔与时段。
public enum ReminderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case water
    case stand

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .water: return L10n.Reminder.Label.water
        case .stand: return L10n.Reminder.Label.stand
        }
    }
    public var symbol: String {
        switch self {
        case .water: return "drop.fill"
        case .stand: return "figure.stand"
        }
    }
    /// 默认间隔：喝水 60 分钟、站立 45 分钟
    public var defaultIntervalMinutes: Int {
        switch self {
        case .water: return 60
        case .stand: return 45
        }
    }
    public var reminderTitle: String {
        switch self {
        case .water: return L10n.Reminder.Overlay.titleWater
        case .stand: return L10n.Reminder.Overlay.titleStand
        }
    }
    public var reminderBody: String {
        switch self {
        case .water: return L10n.Reminder.Overlay.bodyWater
        case .stand: return L10n.Reminder.Overlay.bodyStand
        }
    }
}

/// 单个提醒计划。`enabled == false` 时不参与调度，其余字段仍保留用户设定。
public struct ReminderPlan: Codable, Equatable, Sendable {
    public var kind: ReminderKind
    public var enabled: Bool
    public var intervalMinutes: Int
    public var windowStart: MinuteOfDay
    public var windowEnd: MinuteOfDay
    public var skipWeekends: Bool
    public var snoozeMinutes: Int

    public init(kind: ReminderKind, enabled: Bool = true, intervalMinutes: Int? = nil,
                windowStart: MinuteOfDay = MinuteOfDay(hour: 9, minute: 30),
                windowEnd: MinuteOfDay = MinuteOfDay(hour: 18, minute: 30),
                skipWeekends: Bool = true, snoozeMinutes: Int = 10) {
        self.kind = kind
        self.enabled = enabled
        self.intervalMinutes = max(5, intervalMinutes ?? kind.defaultIntervalMinutes)
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.skipWeekends = skipWeekends
        self.snoozeMinutes = max(1, snoozeMinutes)
    }

    /// 时段反了（18:30–09:30）按整段不可用处理，而不是悄悄交换：交换会让用户以为设错了还能跑。
    public var windowIsValid: Bool { windowStart < windowEnd }

    /// 决定「下一次在什么时候」的字段是否一致。`snoozeMinutes` 不在内：
    /// 改顺延时长不该把手上已经排好的那一次重置。
    public func sameSchedule(as other: ReminderPlan) -> Bool {
        enabled == other.enabled && intervalMinutes == other.intervalMinutes
            && windowStart == other.windowStart && windowEnd == other.windowEnd
            && skipWeekends == other.skipWeekends
    }
}

/// 提醒时机的唯一裁决者：纯函数，可注入 now / calendar，所有跨天与周末分支都有单测。
public enum ReminderScheduler {
    /// 到点后 90 秒内仍按准点处理，允许浮层迟一点弹出；超过就视为这次已错过。
    public static let lateTolerance: TimeInterval = 90

    /// 找不到下一个落在时段内的时刻（计划关闭、时段无效）时返回 nil。
    public static func nextFire(now: Date, lastDue: Date?, plan: ReminderPlan,
                                calendar: Calendar = .current) -> Date? {
        guard plan.enabled, plan.windowIsValid else { return nil }
        let interval = TimeInterval(plan.intervalMinutes * 60)
        var candidate = (lastDue ?? now).addingTimeInterval(interval)
        // 基准时刻距现在超过一个间隔（刚改设置、时钟跳跃）：从此刻起算一个间隔，不补发积压的每一次。
        if candidate < now { candidate = now.addingTimeInterval(interval) }
        return clamp(candidate, plan: plan, calendar: calendar)
    }

    /// 原排程已错过（睡眠、退出期间过去）时，沿原节奏按整间隔向前推到下一个未来时刻：
    /// 既不把倒计时重置成「从此刻起满一个间隔」，也不把错过的每一次补发出来。
    public static func rolledForward(now: Date, from scheduled: Date, plan: ReminderPlan,
                                     calendar: Calendar = .current) -> Date? {
        guard plan.enabled, plan.windowIsValid else { return nil }
        let interval = TimeInterval(plan.intervalMinutes * 60)
        let nowDay = calendar.startOfDay(for: now)
        var candidate = scheduled
        for _ in 0..<20_000 {
            let stepped = candidate.addingTimeInterval(interval)
            guard let next = clamp(stepped, plan: plan, calendar: calendar) else { return nil }
            if next > now { return next }
            let nextDay = calendar.startOfDay(for: next)
            if nextDay < nowDay {
                // 还停在更早的日期：直接跳到那天的时段末尾，下一步就会被推到下一天，不必逐次跨天。
                candidate = date(in: nextDay, minuteOfDay: plan.windowEnd.minutes, calendar: calendar)
            } else {
                candidate = next
            }
        }
        return nil
    }

    /// 稍后：只顺延 snooze 时长，不再叠加一个完整间隔。
    public static func snoozed(from now: Date, plan: ReminderPlan,
                              calendar: Calendar = .current) -> Date? {
        guard plan.enabled, plan.windowIsValid else { return nil }
        return clamp(now.addingTimeInterval(TimeInterval(plan.snoozeMinutes * 60)),
                     plan: plan, calendar: calendar)
    }

    /// 计划被改动、应用重启或休眠唤醒之后重新排一次。
    ///
    /// 不能拿「还没到的排程」当 `nextFire` 的基准：设置页每敲一个数字都会提交一次计划，
    /// 每次提交都等于再往后推一个间隔，倒计时于是越改越长，而且排程在未来的那一次
    /// 永远不会被「过期重算」分支拉回来。只认两种情况——排期字段真变了（含首次启用、
    /// 修改间隔/时段）从此刻重计；没变就沿用原排程：还没到期（或刚过 90 秒容差）原样保留，
    /// 过期较久则沿原节奏推到下一个未来时刻，不重置倒计时。
    public static func rescheduled(now: Date, previous: ReminderPlan?, current: ReminderPlan,
                                   existing: Date?, calendar: Calendar = .current) -> Date? {
        guard current.enabled, current.windowIsValid else { return nil }
        if let previous, !previous.sameSchedule(as: current) {
            return nextFire(now: now, lastDue: now, plan: current, calendar: calendar)
        }
        if let existing {
            if existing > now || now.timeIntervalSince(existing) <= lateTolerance {
                return existing
            }
            return rolledForward(now: now, from: existing, plan: current, calendar: calendar)
        }
        return nextFire(now: now, lastDue: now, plan: current, calendar: calendar)
    }

    private static func date(in dayStart: Date, minuteOfDay: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60,
                      second: 0, of: dayStart)
            ?? calendar.date(byAdding: .minute, value: minuteOfDay, to: dayStart)
            ?? dayStart.addingTimeInterval(TimeInterval(minuteOfDay * 60))
    }

    /// 把任意时刻往前推进到最近的合法触发点：时段内、且（按需）不是周末。
    private static func clamp(_ input: Date, plan: ReminderPlan, calendar: Calendar) -> Date? {
        var candidate = input
        let dateForMinute: (Date, Int) -> Date = { dayStart, minuteOfDay in
            date(in: dayStart, minuteOfDay: minuteOfDay, calendar: calendar)
        }
        let nextDayWindowStart: (Date) -> Date = { day in
            let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))
                ?? calendar.startOfDay(for: day).addingTimeInterval(24 * 3600)
            return dateForMinute(nextDay, plan.windowStart.minutes)
        }
        // 最多往前找 400 天：足够覆盖"周末 + 长假"，又能保证异常输入不会死循环。
        for _ in 0..<400 {
            let startOfDay = calendar.startOfDay(for: candidate)
            if plan.skipWeekends && isWeekend(startOfDay, calendar: calendar) {
                candidate = nextDayWindowStart(startOfDay)
                continue
            }
            let windowStart = dateForMinute(startOfDay, plan.windowStart.minutes)
            let windowEnd = dateForMinute(startOfDay, plan.windowEnd.minutes)
            if candidate < windowStart {
                candidate = windowStart
                continue
            }
            if candidate > windowEnd {
                candidate = nextDayWindowStart(startOfDay)
                continue
            }
            return candidate
        }
        return nil
    }

    /// 周六/周日。`weekday` 按系统约定 1 = 周日、7 = 周六。
    static func isWeekend(_ date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }

    /// 倒计时用的整秒剩余；没有下次触发时返回 nil（面板显示「已暂停」）。
    public static func remaining(now: Date, next: Date?) -> Int? {
        guard let next else { return nil }
        return max(0, Int(next.timeIntervalSince(now)))
    }
}

/// 一次提醒的处置结果。只记「哪天、哪类、几点」，不记任何内容。
public struct ReminderRecord: Codable, Equatable, Sendable {
    public let kind: ReminderKind
    public let date: Date
    public let outcome: Outcome

    public enum Outcome: String, Codable, Sendable {
        case completed
        case snoozed
    }

    public init(kind: ReminderKind, date: Date, outcome: Outcome) {
        self.kind = kind
        self.date = date
        self.outcome = outcome
    }
}

/// 完成/稍后的流水，只保留最近 30 天，供设置页统计。
/// 存储：功能自己的目录 `Features/reminder/reminder-log.json`（`FeatureBlob`）；
/// 旧版存在标准 `UserDefaults` 的 `reminder.log.v1` 首次加载时一次性迁入并删除旧键。
public final class ReminderLogStore: @unchecked Sendable {
    public static let shared = ReminderLogStore(
        blob: FeatureBlob(fileURL: FeatureStorage.standard(for: .reminder).file("reminder-log.json")),
        legacyDefaults: .standard)

    private static let legacyKey = "reminder.log.v1"
    private let blob: FeatureBlob
    private let retentionDays = 30
    private let calendar: Calendar
    private let cache = OSAllocatedUnfairLock<[ReminderRecord]?>(initialState: nil)

    public init(blob: FeatureBlob, legacyDefaults: UserDefaults? = nil, calendar: Calendar = .current) {
        self.blob = blob
        self.calendar = calendar
        if let legacyDefaults {
            blob.migrateLegacyData(defaults: legacyDefaults, key: Self.legacyKey)
        }
    }

    public var records: [ReminderRecord] { cachedRecords() }

    public func record(_ record: ReminderRecord) {
        cache.withLock { cached in
            var all = cached ?? loadFromBlob()
            all.append(record)
            let kept = pruned(all, now: record.date)
            cached = kept
            persist(kept)
        }
    }

    public func count(kind: ReminderKind, on day: Date, now: Date? = nil) -> Int {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(24 * 3600)
        return cachedRecords().filter {
            $0.kind == kind && $0.outcome == .completed
                && $0.date >= dayStart && $0.date < dayEnd
        }.count
    }

    /// 最近 n 天（含今天）每天完成次数，缺日补 0，方便画柱状。
    public func dailyCounts(kind: ReminderKind, days: Int, now: Date) -> [(day: Date, count: Int)] {
        let today = calendar.startOfDay(for: now)
        let all = cachedRecords()
        return (0..<max(1, days)).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let next = calendar.date(byAdding: .day, value: 1, to: day)
                ?? day.addingTimeInterval(24 * 3600)
            let count = all.filter {
                $0.kind == kind && $0.outcome == .completed && $0.date >= day && $0.date < next
            }.count
            return (day, count)
        }
    }

    public func prune(now: Date) {
        cache.withLock { cached in
            let current = cached ?? loadFromBlob()
            let kept = pruned(current, now: now)
            cached = kept
            persist(kept)
        }
    }

    private func pruned(_ records: [ReminderRecord], now: Date) -> [ReminderRecord] {
        let todayStart = calendar.startOfDay(for: now)
        let floor = calendar.date(byAdding: .day, value: -(retentionDays - 1), to: todayStart)
            ?? todayStart.addingTimeInterval(-Double(retentionDays - 1) * 24 * 3600)
        return records.filter { $0.date >= floor }
    }

    private func cachedRecords() -> [ReminderRecord] {
        cache.withLock { cached in
            if let cached { return cached }
            let loaded = loadFromBlob()
            cached = loaded
            return loaded
        }
    }

    private func loadFromBlob() -> [ReminderRecord] {
        guard let data = blob.load(),
              let decoded = try? JSONDecoder().decode([ReminderRecord].self, from: data) else { return [] }
        return decoded
    }

    private func persist(_ records: [ReminderRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        blob.save(data)
    }
}

/// 不打扰判定要的状态。由 App 层采集（前台 App、全屏、通用专注时段），判定本身是纯函数。
public struct ReminderContext: Equatable, Sendable {
    public var frontmostBundleID: String?
    public var hasFullscreenWindow: Bool
    /// 来自通用 `AppSettings.focusWindows` 的专注时段，可多段
    public var focusWindows: [MinuteWindow]

    public init(frontmostBundleID: String? = nil, hasFullscreenWindow: Bool = false,
                focusWindows: [MinuteWindow] = []) {
        self.frontmostBundleID = frontmostBundleID
        self.hasFullscreenWindow = hasFullscreenWindow
        self.focusWindows = focusWindows
    }
}

public enum ReminderSuppression {
    /// 命中任一条件就不该弹提醒：全屏、黑名单前台 App、通用专注时段。
    public static func isSuppressed(at date: Date, context: ReminderContext,
                                    blacklist: [String], calendar: Calendar = .current) -> Bool {
        if context.hasFullscreenWindow { return true }
        if let bundleID = context.frontmostBundleID,
           blacklist.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            return true
        }
        return FocusSchedule.isActive(at: date, windows: context.focusWindows, calendar: calendar)
    }
}
