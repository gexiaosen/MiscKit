import Foundation

/// 字节 / 速率 / 时长格式化。全权负责 UI 的文本口径，单元测试钉住边界。
public enum TrafficFormat {
    /// 拆成「数值 + 单位」两段，供菜单栏绘制（数字加粗、单位小一号）与面板排版共用。
    public static func parts(_ value: Double) -> (value: String, unit: String) {
        if value < 1000 { return (trim(value), "B") }
        var v = value / 1000
        let units = ["KB", "MB", "GB", "TB"]
        var i = 0
        while v >= 1000, i < units.count - 1 {
            v /= 1000
            i += 1
        }
        if v >= 1000 { return (trim(1023), "PB") }
        return (trim(v), units[i])
    }

    public static func bytes(_ value: Double) -> String {
        let p = parts(value)
        return "\(p.value) \(p.unit)"
    }

    /// 速率：`12.3 MB/s`。数值与单位之间留空格，贴合中文排版。
    public static func rate(_ bytesPerSecond: Double) -> String {
        let p = parts(bytesPerSecond)
        return "\(p.value) \(p.unit)/s"
    }

    public static func trim(_ v: Double) -> String {
        if v >= 100 { return String(format: "%.0f", v) }
        if v >= 10 { return String(format: "%.1f", v) }
        return String(format: "%.2f", v)
    }

    public static func percent(_ x: Double) -> String {
        "\(Int((x * 100).rounded()))%"
    }

    /// 时长的口语写法，供「开机以来」的说明使用。
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds)
        let d = Int(s / 86400)
        let h = Int(s.truncatingRemainder(dividingBy: 86400) / 3600)
        let m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
        if d > 0 {
            return h > 0
                ? L10n.NetworkMonitor.Format.daysHours(d, h)
                : L10n.NetworkMonitor.Format.days(d)
        }
        if h > 0 {
            return m > 0
                ? L10n.NetworkMonitor.Format.hoursMinutes(h, m)
                : L10n.NetworkMonitor.Format.hours(h)
        }
        return L10n.NetworkMonitor.Format.minutes(m)
    }
}

/// 本地日期键：`yyyy-MM-dd`（阳历、固定 GMT 本地时区），跨天归属与数据库主键都用它。
public enum TrafficDay {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func key(_ date: Date = Date()) -> String {
        formatter.string(from: date)
    }

    public static func date(_ key: String) -> Date? {
        formatter.date(from: key)
    }

    public static func offset(_ days: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return key(d)
    }

    /// 以某个日期键为基点的偏移（Recorder 跨天统计用）。
    public static func offset(_ key: String, _ days: Int) -> String {
        guard let base = date(key),
              let moved = Calendar.current.date(byAdding: .day, value: days, to: base) else { return key }
        return self.key(moved)
    }
}

/// 本地时间「日 + 时不补零」：明细/月报横轴的展示口径，也是 `hourly` 的桶键。
public enum TrafficClock {
    private static let hourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-H"
        return f
    }()

    public static func hourKey(_ date: Date) -> String {
        hourFormatter.string(from: date)
    }

    public static func hour(from key: String) -> Date? {
        hourFormatter.date(from: key)
    }
}

/// 数据落盘位置：按 MiscKit 自己的 bundle identity 分目录（Dev 与正式包互不踩踏）。
public enum NetworkMonitorPaths {
    public static var directory: URL {
        FeatureStorage.standard(for: .networkMonitor, legacyDirectoryName: "NetworkMonitor").directory
    }

    public static var database: URL {
        directory.appendingPathComponent("traffic.sqlite", isDirectory: false)
    }
}