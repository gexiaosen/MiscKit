import Foundation
import Observation

/// 提醒功能自己的持久设置：`Features/reminder/settings.json`（与 `reminder-log.json` 同目录）。
/// 旧版放在标准设置域里的 `settings.reminderPlans` / `settings.reminderCountdown` /
/// `settings.reminderBlacklist` / `settings.reminderFocusWindows` 首次加载时一次性迁入并删旧键。
/// 其中专注时段现已归属通用 `AppSettings.focusWindows`，`reminderFocusWindows` 仅作旧版本迁移来源。
@MainActor
@Observable
public final class ReminderPreferences {
    public static let shared = ReminderPreferences(
        fileURL: ReminderPreferences.defaultFileURL, legacyDefaults: .standard)

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .reminder).file("settings.json")
    }

    public struct Defaults {
        /// 开会时不该弹提醒，所以腾讯会议默认在黑名单里
        public static let suppressionBlacklist: [String] = ["com.tencent.meeting"]
    }

    private static let plansKey = "settings.reminderPlans"
    private static let countdownKey = "settings.reminderCountdown"
    private static let blacklistKey = "settings.reminderBlacklist"
    private static let focusWindowsKey = "settings.reminderFocusWindows"
    private static let legacyKeys = [plansKey, countdownKey, blacklistKey, focusWindowsKey]

    @ObservationIgnored private let blob: FeatureBlob
    public var reminderPlans: [String: ReminderPlan] {
        didSet { persist() }
    }
    public var reminderCountdownInMenuBar: Bool {
        didSet { persist() }
    }
    public var reminderSuppressionBlacklist: [String] {
        didSet { persist() }
    }
    public var reminderFocusWindows: [MinuteWindow] {
        didSet { persist() }
    }
    /// 每个种类当前排定的下一次触发时刻。持久化后重启、休眠唤醒都能沿用原排程，
    /// 不会把倒计时重置成「从此刻起满一个间隔」。
    public var reminderScheduledFires: [String: Date] {
        didSet { persist() }
    }

    public init(fileURL: URL = ReminderPreferences.defaultFileURL,
                legacyDefaults: UserDefaults? = nil) {
        let blob = FeatureBlob(fileURL: fileURL)
        self.blob = blob
        if let legacyDefaults {
            Self.migrateLegacyIfNeeded(blob: blob, defaults: legacyDefaults)
        }
        if let data = blob.load(), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            reminderPlans = snapshot.plans
            reminderCountdownInMenuBar = snapshot.countdown
            reminderSuppressionBlacklist = snapshot.blacklist
            reminderFocusWindows = snapshot.focusWindows
            reminderScheduledFires = snapshot.scheduledFires ?? [:]
        } else {
            reminderPlans = [:]
            reminderCountdownInMenuBar = true
            reminderSuppressionBlacklist = Defaults.suppressionBlacklist
            reminderFocusWindows = []
            reminderScheduledFires = [:]
        }
    }

    /// 计划没存过就用该种类的默认值；这里做一次归一，调用方不必记得两种默认间隔。
    public func plan(for kind: ReminderKind) -> ReminderPlan {
        reminderPlans[kind.rawValue] ?? ReminderPlan(kind: kind)
    }

    public func setPlan(_ plan: ReminderPlan) {
        reminderPlans[plan.kind.rawValue] = plan
    }

    public func scheduledFire(for kind: ReminderKind) -> Date? {
        reminderScheduledFires[kind.rawValue]
    }

    /// 写排程时只在值真变了才落盘：每秒的倒计时更新不写，只在重排、到点、完成/稍后时写。
    public func setScheduledFire(_ date: Date?, for kind: ReminderKind) {
        var fires = reminderScheduledFires
        if let date {
            fires[kind.rawValue] = date
        } else {
            fires.removeValue(forKey: kind.rawValue)
        }
        guard fires != reminderScheduledFires else { return }
        reminderScheduledFires = fires
    }

    public func clearScheduledFires() {
        guard !reminderScheduledFires.isEmpty else { return }
        reminderScheduledFires = [:]
    }

    private struct Snapshot: Codable {
        let plans: [String: ReminderPlan]
        let countdown: Bool
        let blacklist: [String]
        let focusWindows: [MinuteWindow]
        /// 旧版本文件没有这个字段，解码时按空处理，不影响原有设置。
        var scheduledFires: [String: Date]? = nil
    }

    private func persist() {
        let snapshot = Snapshot(plans: reminderPlans, countdown: reminderCountdownInMenuBar,
                                blacklist: reminderSuppressionBlacklist, focusWindows: reminderFocusWindows,
                                scheduledFires: reminderScheduledFires)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        _ = blob.save(data)
    }

    private static func migrateLegacyIfNeeded(blob: FeatureBlob, defaults: UserDefaults) {
        guard !blob.exists else { return }
        guard legacyKeys.contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        let snapshot = Snapshot(
            plans: decode([String: ReminderPlan].self, defaults.data(forKey: plansKey)) ?? [:],
            countdown: defaults.object(forKey: countdownKey) as? Bool ?? true,
            blacklist: decode([String].self, defaults.data(forKey: blacklistKey))
                ?? Defaults.suppressionBlacklist,
            focusWindows: decode([MinuteWindow].self, defaults.data(forKey: focusWindowsKey)) ?? [])
        guard let data = try? JSONEncoder().encode(snapshot), blob.save(data) else { return }
        for key in legacyKeys { defaults.removeObject(forKey: key) }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
