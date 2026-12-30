import Foundation

/// 一天内的分钟数。调度与时间窗只用它，不用字符串，避免时区/格式化歧义。
public struct MinuteOfDay: Codable, Equatable, Hashable, Sendable, Comparable {
    public var minutes: Int

    public init(minutes: Int) {
        self.minutes = min(max(minutes, 0), 24 * 60 - 1)
    }

    public init(hour: Int, minute: Int) { self.init(minutes: hour * 60 + minute) }

    public var hour: Int { minutes / 60 }
    public var minute: Int { minutes % 60 }

    public var display: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (lhs: MinuteOfDay, rhs: MinuteOfDay) -> Bool { lhs.minutes < rhs.minutes }
}

/// 免打扰时段。`ClosedRange` 本身不是 Codable，所以自己带一个壳。
public struct MinuteWindow: Codable, Equatable, Sendable, Hashable {
    public var start: MinuteOfDay
    public var end: MinuteOfDay

    public init(start: MinuteOfDay, end: MinuteOfDay) {
        self.start = start
        self.end = end
    }

    public var range: ClosedRange<MinuteOfDay> { start...end }
    public var isValid: Bool { start < end }
    public var display: String { "\(start.display)–\(end.display)" }
}

/// 通用「专注时段」能力：任何需要避开用户专注时间的功能都共用这一套时间窗与判定，
/// 不再各自维护一份免打扰时段。当前由提醒功能消费，后续能力可直接复用。
public enum FocusSchedule {
    public static func minuteOfDay(at date: Date, calendar: Calendar = .current) -> MinuteOfDay {
        MinuteOfDay(minutes: calendar.component(.hour, from: date) * 60
                    + calendar.component(.minute, from: date))
    }

    public static func isActive(at date: Date, windows: [MinuteWindow],
                                calendar: Calendar = .current) -> Bool {
        let minute = minuteOfDay(at: date, calendar: calendar)
        return windows.contains { $0.isValid && $0.start <= minute && minute <= $0.end }
    }
}
