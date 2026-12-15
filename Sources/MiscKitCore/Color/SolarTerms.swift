import Foundation

/// 二十四节气。这里只承担两件事：给 384 个传统色编索引，以及回答"今天在哪个节气"。
///
/// 日期用的是常年值（太阳黄经每 15° 交一个节），与实际天文时刻最多差一天 ——
/// 用来决定"打开面板默认落在哪一格"够了，不做历法计算。
public struct SolarTermInfo: Identifiable, Hashable, Sendable {
    public enum Season: String, CaseIterable, Hashable, Sendable {
        case spring, summer, autumn, winter

        public var name: String {
            switch self {
            case .spring: return L10n.Color.seasonSpring
            case .summer: return L10n.Color.seasonSummer
            case .autumn: return L10n.Color.seasonAutumn
            case .winter: return L10n.Color.seasonWinter
            }
        }
    }

    public let name: String
    public let season: Season
    public let month: Int
    public let day: Int

    public var id: String { name }

    public init(name: String, season: Season, month: Int, day: Int) {
        self.name = name
        self.season = season
        self.month = month
        self.day = day
    }
}

extension SolarTermInfo {
    /// 从立春起、按节气本身的顺序（不是按公历顺序）排。
    public static let all: [SolarTermInfo] = [
        .init(name: "立春", season: .spring, month: 2, day: 4),
        .init(name: "雨水", season: .spring, month: 2, day: 19),
        .init(name: "惊蛰", season: .spring, month: 3, day: 6),
        .init(name: "春分", season: .spring, month: 3, day: 21),
        .init(name: "清明", season: .spring, month: 4, day: 5),
        .init(name: "谷雨", season: .spring, month: 4, day: 20),
        .init(name: "立夏", season: .summer, month: 5, day: 6),
        .init(name: "小满", season: .summer, month: 5, day: 21),
        .init(name: "芒种", season: .summer, month: 6, day: 6),
        .init(name: "夏至", season: .summer, month: 6, day: 21),
        .init(name: "小暑", season: .summer, month: 7, day: 7),
        .init(name: "大暑", season: .summer, month: 7, day: 23),
        .init(name: "立秋", season: .autumn, month: 8, day: 8),
        .init(name: "处暑", season: .autumn, month: 8, day: 23),
        .init(name: "白露", season: .autumn, month: 9, day: 8),
        .init(name: "秋分", season: .autumn, month: 9, day: 23),
        .init(name: "寒露", season: .autumn, month: 10, day: 8),
        .init(name: "霜降", season: .autumn, month: 10, day: 23),
        .init(name: "立冬", season: .winter, month: 11, day: 7),
        .init(name: "小雪", season: .winter, month: 11, day: 22),
        .init(name: "大雪", season: .winter, month: 12, day: 7),
        .init(name: "冬至", season: .winter, month: 12, day: 22),
        .init(name: "小寒", season: .winter, month: 1, day: 6),
        .init(name: "大寒", season: .winter, month: 1, day: 20),
    ]

    /// 按公历顺序找"今天所在的节气"。1 月 6 日之前算冬至，跨年不用特判。
    public static func current(on date: Date = Date(), calendar: Calendar = .current) -> SolarTermInfo {
        let parts = calendar.dateComponents([.month, .day], from: date)
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let ordered = all.sorted { ($0.month, $0.day) < ($1.month, $1.day) }
        guard let fallback = all.first(where: { $0.name == "冬至" }) else { return all[0] }
        var current = fallback
        for term in ordered where (term.month, term.day) <= (month, day) {
            current = term
        }
        return current
    }

    public static func named(_ name: String) -> SolarTermInfo? {
        all.first { $0.name == name }
    }
}