import Foundation

// MARK: - 流量基础类型

/// 一对网卡计数器读数：下载（rx）与上传（tx）。
/// 计数来自 64 位接口计数器，减法已做饱和处理，不会因重置出现负数回绕。
public struct TrafficBytes: Equatable, Sendable {
    public var rx: UInt64
    public var tx: UInt64

    public init(rx: UInt64 = 0, tx: UInt64 = 0) {
        self.rx = rx
        self.tx = tx
    }

    public var total: UInt64 { rx &+ tx }

    public static func += (lhs: inout TrafficBytes, rhs: TrafficBytes) {
        lhs.rx &+= rhs.rx
        lhs.tx &+= rhs.tx
    }

    public func minus(_ rhs: TrafficBytes) -> TrafficBytes {
        TrafficBytes(rx: rx > rhs.rx ? rx - rhs.rx : 0,
                     tx: tx > rhs.tx ? tx - rhs.tx : 0)
    }
}

/// 联网主体的身份：应用包（最外层 .app）、命令行进程、系统进程，以及两个聚合桶。
/// `name` 是落库名字；系统/其他/未记录三个桶的名字随界面语言变化，展示时走 `displayName`。
public struct TrafficAppIdentity: Hashable, Sendable {
    public enum Kind: Int, Sendable {
        case app = 0
        case cli = 1
        case system = 2
        case other = 3
    }

    public var key: String
    public var name: String
    public var kind: Kind
    public var bundleID: String?
    public var path: String

    public init(key: String, name: String, kind: Kind, bundleID: String?, path: String) {
        self.key = key
        self.name = name
        self.kind = kind
        self.bundleID = bundleID
        self.path = path
    }

    public static let systemKey = "system"
    public static let otherKey = "other"
    public static let unrecordedKey = "unrecorded"

    public static var other: TrafficAppIdentity {
        TrafficAppIdentity(key: otherKey, name: L10n.NetworkMonitor.App.other,
                           kind: .other, bundleID: nil, path: "")
    }

    public static var unrecorded: TrafficAppIdentity {
        TrafficAppIdentity(key: unrecordedKey, name: L10n.NetworkMonitor.App.unrecorded,
                           kind: .other, bundleID: nil, path: "")
    }

    public static var system: TrafficAppIdentity {
        TrafficAppIdentity(key: systemKey, name: L10n.NetworkMonitor.App.system,
                           kind: .system, bundleID: nil, path: "")
    }

    /// 展示名：三个聚合桶跟随界面语言，其余用落库名字。
    public var displayName: String {
        switch key {
        case Self.systemKey: return L10n.NetworkMonitor.App.system
        case Self.otherKey: return L10n.NetworkMonitor.App.other
        case Self.unrecordedKey: return L10n.NetworkMonitor.App.unrecorded
        default: return name
        }
    }
}

/// 正在用网的某一项（收集器每秒输出、实时条固定三行）。
public struct TrafficAppRate: Sendable {
    public var identity: TrafficAppIdentity
    public var rx: Double
    public var tx: Double

    public init(identity: TrafficAppIdentity, rx: Double, tx: Double) {
        self.identity = identity
        self.rx = rx
        self.tx = tx
    }
}

/// 采集器每秒构建并交回主线程的一帧读数。
public struct TrafficLive: Sendable {
    public var rx: Double = 0
    public var tx: Double = 0
    public var history: [TrafficBytes] = []
    public var active: [TrafficAppRate] = []
    /// 今天各 App 累计（含系统/其他），按总量降序。
    public var today: [(TrafficAppIdentity, TrafficBytes)] = []
    public var todayIface: TrafficBytes = TrafficBytes()
    /// 开机以来各 App 累计，以及开机以来的网卡增量。
    public var sinceBoot: [(TrafficAppIdentity, TrafficBytes)] = []
    public var sinceBootIface: TrafficBytes = TrafficBytes()
    /// 全部历史（受 3 天明细保留期约束）。
    public var allTime: [(TrafficAppIdentity, TrafficBytes)] = []
    public var firstLaunch: Date?
    /// 开机计数基点；nil 表示开机后没有采样过，期间流量并入今天。
    public var bootBase: TrafficBytes?
    /// `NetworkStatistics` 是否可用；不可用时只展示总速率。
    public var available: Bool = true
    public var todayOther: TrafficBytes = TrafficBytes()

    public init() {}

    public var todayTotal: TrafficBytes {
        var s = TrafficBytes()
        for (_, b) in today { s += b }
        return s
    }
}

/// 落库 / 排序用的一条 App 累计。
public struct TrafficAppTotal: Identifiable, Sendable {
    public var identity: TrafficAppIdentity
    public var bytes: TrafficBytes
    public var processCount: Int

    public var id: String { identity.key }

    public init(identity: TrafficAppIdentity, bytes: TrafficBytes, processCount: Int) {
        self.identity = identity
        self.bytes = bytes
        self.processCount = processCount
    }
}

/// 排行页一次查询的结果：排行行 + 实际统计的日期范围（yyyy-MM-dd，含两端）。
public struct TrafficRankingSnapshot: Sendable {
    public var rows: [TrafficAppTotal]
    public var from: String
    public var to: String

    public init(rows: [TrafficAppTotal], from: String, to: String) {
        self.rows = rows
        self.from = from
        self.to = to
    }
}

/// `Recorder` 交给写库器的每秒增量桶。
public struct TrafficBucket: Sendable {
    public var start: Int
    public var iface: TrafficBytes
    public var apps: [String: TrafficBytes]

    public init(start: Int, iface: TrafficBytes = TrafficBytes(), apps: [String: TrafficBytes] = [:]) {
        self.start = start
        self.iface = iface
        self.apps = apps
    }
}

// MARK: - 实时条固定槽位

/// 「正在用网」固定 3 个槽位：某 App 掉出前三后仍然留在原位变灰，新的 App 补位才替换它，
/// 避免列表每秒重排跳动。
public struct TrafficActiveSlots: Sendable {
    public struct Slot: Sendable {
        public var identity: TrafficAppIdentity
        public var rx: Double
        public var tx: Double
        public var updated: Date
    }

    public private(set) var slots: [Slot] = []

    public init() {}

    public mutating func update(_ rates: [TrafficAppRate], now: Date) {
        let total = { (rate: TrafficAppRate) in rate.rx + rate.tx }
        let top = Array(rates.filter { $0.rx + $0.tx > 0 }
            .sorted { total($0) > total($1) }.prefix(3))
        let topByKey = Dictionary(uniqueKeysWithValues: top.map { ($0.identity.key, $0) })
        for i in slots.indices {
            if let current = topByKey[slots[i].identity.key] {
                slots[i].rx = current.rx
                slots[i].tx = current.tx
                slots[i].updated = now
            } else {
                slots[i].rx = 0
                slots[i].tx = 0
            }
        }
        for rate in top where !slots.contains(where: { $0.identity.key == rate.identity.key }) {
            if let empty = slots.firstIndex(where: { $0.rx == 0 && $0.tx == 0 }) {
                slots[empty] = Slot(identity: rate.identity, rx: rate.rx, tx: rate.tx, updated: now)
            } else if slots.count < 3 {
                slots.append(Slot(identity: rate.identity, rx: rate.rx, tx: rate.tx, updated: now))
            }
        }
    }

    /// 主动关掉某项的实时显示（置灰后下次自然被替换掉）。
    public mutating func clear(at index: Int) {
        guard slots.indices.contains(index) else { return }
        slots[index].rx = 0
        slots[index].tx = 0
        slots[index].updated = .distantPast
    }
}

// MARK: - 统计口径（时间范围）

/// 排行页的时间范围。日期键一律是本地时区的 `yyyy-MM-dd`。
public enum NetworkMonitorPeriod: Hashable, Sendable {
    case today
    case yesterday
    case last7
    case last30
    case sinceBoot
    case all
    case day(String)

    public static let presets: [NetworkMonitorPeriod] = [.today, .yesterday, .last7, .last30, .sinceBoot, .all]

    public var title: String {
        switch self {
        case .today: return L10n.NetworkMonitor.Period.today
        case .yesterday: return L10n.NetworkMonitor.Period.yesterday
        case .last7: return L10n.NetworkMonitor.Period.last7
        case .last30: return L10n.NetworkMonitor.Period.last30
        case .sinceBoot: return L10n.NetworkMonitor.Period.sinceBoot
        case .all: return L10n.NetworkMonitor.Period.all
        case .day(let key): return Self.dayTitle(key)
        }
    }

    public var isSingleDay: Bool {
        switch self {
        case .today, .yesterday, .day: return true
        default: return false
        }
    }

    /// 该范围的起止日期键（含两端）；nil 表示不做日期过滤。
    public func range(firstDay: String?, now: Date = Date()) -> (from: String, to: String)? {
        let todayKey = TrafficDay.key(now)
        switch self {
        case .today:
            return (todayKey, todayKey)
        case .yesterday:
            let y = TrafficDay.key(Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
            return (y, y)
        case .last7:
            return (TrafficDay.key(Calendar.current.date(byAdding: .day, value: -6, to: now) ?? now), todayKey)
        case .last30:
            return (TrafficDay.key(Calendar.current.date(byAdding: .day, value: -29, to: now) ?? now), todayKey)
        case .sinceBoot:
            let b = TrafficBootSession.bootTime ?? now
            return (TrafficDay.key(b), todayKey)
        case .all:
            return nil
        case .day(let key):
            return (key, key)
        }
    }

    public static func dayTitle(_ key: String) -> String {
        guard let date = TrafficDay.date(key) else { return key }
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        let formatter = DateFormatter()
        formatter.locale = L10n.effectiveLanguage.locale
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMMd" : "yMMMd")
        return formatter.string(from: date)
    }
}

/// 实时条的今日/开机以来/全部 三档。
public enum TrafficTotalsTab: String, CaseIterable, Sendable {
    case today
    case sinceBoot
    case all

    public var title: String {
        switch self {
        case .today: return L10n.NetworkMonitor.Totals.today
        case .sinceBoot: return L10n.NetworkMonitor.Totals.sinceBoot
        case .all: return L10n.NetworkMonitor.Totals.all
        }
    }
}