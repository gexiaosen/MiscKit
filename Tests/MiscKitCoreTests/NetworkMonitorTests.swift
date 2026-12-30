import Foundation
import Testing

@testable import MiscKitCore

private final class NetworkMonitorNotificationCounter: @unchecked Sendable {
    var value = 0
}

@Suite("流量监控：格式化、归类、区间与存储")
struct NetworkMonitorTests {

    // MARK: 格式化

    @Test("字节/速率/百分比格式化边界")
    func formatBoundaries() {
        #expect(TrafficFormat.parts(999).value == "999")
        #expect(TrafficFormat.parts(999).unit == "B")
        #expect(TrafficFormat.parts(1000).value == "1.00")
        #expect(TrafficFormat.parts(1000).unit == "KB")
        #expect(TrafficFormat.bytes(1_500_000) == "1.50 MB")
        #expect(TrafficFormat.rate(1234) == "1.23 KB/s")
        #expect(TrafficFormat.trim(98.77) == "98.8")
        #expect(TrafficFormat.percent(0.126) == "13%")
    }

    @Test("时长口语写法跟随界面语言")
    func durationLocalization() {
        let zh = L10n.withLanguage(.zhHans) { TrafficFormat.duration(90) }
        #expect(zh == "1 分钟")
        let zhHours = L10n.withLanguage(.zhHans) { TrafficFormat.duration(3600 * 2 + 60) }
        #expect(zhHours == "2 小时 1 分")
        let enHours = L10n.withLanguage(.en) { TrafficFormat.duration(3600 * 2 + 60) }
        #expect(enHours == "2 h 1 m")
    }

    // MARK: 日期与路径

    @Test("日期键、偏移与小时键")
    func dayAndClock() {
        var comps = DateComponents()
        comps.calendar = Calendar.current
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 9
        let date = comps.date!
        #expect(TrafficDay.key(date) == "2026-12-30")
        #expect(TrafficDay.date("2026-12-30") != nil)
        #expect(TrafficDay.offset("2026-12-30", -1) == "2026-12-29")
        #expect(TrafficDay.offset("2026-12-30", 2) == "2027-01-01")
        #expect(TrafficClock.hourKey(date) == "30-9")
        #expect(TrafficClock.hour(from: "30-9") != nil)
    }

    @Test("落盘路径按 bundle 分目录，统一落 Features/networkMonitor，库文件名固定")
    func paths() {
        #expect(NetworkMonitorPaths.directory.lastPathComponent == "networkMonitor")
        #expect(NetworkMonitorPaths.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(NetworkMonitorPaths.database.lastPathComponent == "traffic.sqlite")
    }

    // MARK: 进程归类

    @Test("进程归类：最外层 App、系统进程、CLI、版本号目录与兜底")
    func appIdentity() {
        let app = TrafficAppResolver.identify(path: "/Applications/Foo.app/Contents/MacOS/Foo",
                                              fallbackName: "Foo")
        #expect(app.kind == .app)
        #expect(app.path == "/Applications/Foo.app")
        #expect(app.name == "Foo")

        let helper = TrafficAppResolver.identify(
            path: "/Applications/Foo.app/Contents/Frameworks/FooHelper.app/Contents/MacOS/FooHelper",
            fallbackName: "FooHelper")
        #expect(helper.kind == .app)
        #expect(helper.path == "/Applications/Foo.app")

        let system = TrafficAppResolver.identify(path: "/usr/libexec/foo", fallbackName: "foo")
        #expect(system.kind == .system)
        #expect(system.key == TrafficAppIdentity.systemKey)

        let cli = TrafficAppResolver.identify(path: "/opt/homebrew/bin/foo", fallbackName: "")
        #expect(cli.kind == .cli)
        #expect(cli.key == "cli:foo")
        #expect(cli.name == "foo")

        let versioned = TrafficAppResolver.identify(path: "/opt/homebrew/Cellar/node/versions/1.2.3/node",
                                                    fallbackName: "")
        #expect(versioned.kind == .cli)
        #expect(versioned.name == "node")

        #expect(TrafficAppResolver.looksLikeVersion("1.2.3"))
        #expect(!TrafficAppResolver.looksLikeVersion("node"))

        let fallback = L10n.withLanguage(.zhHans) {
            TrafficAppResolver.identify(path: "", fallbackName: "mystery")
        }
        #expect(fallback.kind == .cli)
        #expect(fallback.name == "mystery")

        let unknown = L10n.withLanguage(.zhHans) {
            TrafficAppResolver.identify(path: "", fallbackName: "")
        }
        let expectedUnknown = L10n.withLanguage(.zhHans) {
            L10n.NetworkMonitor.App.unknownProcess
        }
        #expect(unknown.name == expectedUnknown)
    }

    // MARK: 统计口径

    @Test("时间范围：今天/昨天/近 7 天/近 30 天/单日/all/sinceBoot")
    func periodRanges() {
        var comps = DateComponents()
        comps.calendar = Calendar.current
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 12
        let now = comps.date!

        let today = NetworkMonitorPeriod.today.range(firstDay: nil, now: now)
        #expect(today?.from == "2026-12-30" && today?.to == "2026-12-30")
        let yesterday = NetworkMonitorPeriod.yesterday.range(firstDay: nil, now: now)
        #expect(yesterday?.from == "2026-12-29" && yesterday?.to == "2026-12-29")
        let last7 = NetworkMonitorPeriod.last7.range(firstDay: nil, now: now)
        #expect(last7?.from == "2026-12-24" && last7?.to == "2026-12-30")
        let last30 = NetworkMonitorPeriod.last30.range(firstDay: nil, now: now)
        #expect(last30?.from == "2026-12-01" && last30?.to == "2026-12-30")
        #expect(NetworkMonitorPeriod.all.range(firstDay: nil, now: now) == nil)
        let day = NetworkMonitorPeriod.day("2026-12-05").range(firstDay: nil, now: now)
        #expect(day?.from == "2026-12-05" && day?.to == "2026-12-05")
        let boot = NetworkMonitorPeriod.sinceBoot.range(firstDay: nil, now: now)
        #expect(boot?.to == "2026-12-30")
        #expect(NetworkMonitorPeriod.today.isSingleDay)
        #expect(!NetworkMonitorPeriod.last7.isSingleDay)
    }

    @Test("网卡减 App 的差值按方向各自不小于 0")
    func recorderGap() {
        let gap = TrafficRecorder.gap(TrafficBytes(rx: 1000, tx: 500),
                                      ["a": TrafficBytes(rx: 200, tx: 100),
                                       "b": TrafficBytes(rx: 300, tx: 400)])
        #expect(gap == TrafficBytes(rx: 500, tx: 0))
        let overflow = TrafficRecorder.gap(TrafficBytes(rx: 100, tx: 100),
                                           ["a": TrafficBytes(rx: 500, tx: 600)])
        #expect(overflow == TrafficBytes(rx: 0, tx: 0))
    }

    @Test("正在用网三槽位：固定位置、掉出置灰保位、新项补位、主动清除")
    func activeSlots() {
        let a = TrafficAppIdentity(key: "cli:a", name: "a", kind: .cli, bundleID: nil, path: "")
        let b = TrafficAppIdentity(key: "cli:b", name: "b", kind: .cli, bundleID: nil, path: "")
        let c = TrafficAppIdentity(key: "cli:c", name: "c", kind: .cli, bundleID: nil, path: "")
        let d = TrafficAppIdentity(key: "cli:d", name: "d", kind: .cli, bundleID: nil, path: "")
        let now = Date()
        var slots = TrafficActiveSlots()
        slots.update([
            TrafficAppRate(identity: a, rx: 10, tx: 0),
            TrafficAppRate(identity: b, rx: 0, tx: 5),
            TrafficAppRate(identity: c, rx: 1, tx: 0),
        ], now: now)
        #expect(slots.slots.map(\.identity.key) == ["cli:a", "cli:b", "cli:c"])
        #expect(slots.slots[0].rx == 10)
        #expect(slots.slots[2].tx == 0 && slots.slots[2].rx == 1)

        // 这一秒只有 b 和 d 在跑：a 掉出置灰，d 补到第一个空位（a 的位置）
        slots.update([
            TrafficAppRate(identity: b, rx: 0, tx: 20),
            TrafficAppRate(identity: d, rx: 30, tx: 0),
        ], now: now.addingTimeInterval(1))
        #expect(slots.slots.count == 3)
        #expect(slots.slots[0].identity.key == "cli:d")
        #expect(slots.slots[1].identity.key == "cli:b")
        #expect(slots.slots[1].tx == 20)
        #expect(slots.slots[2].identity.key == "cli:c")
        #expect(slots.slots[2].rx == 0 && slots.slots[2].tx == 0)

        slots.clear(at: 1)
        #expect(slots.slots[1].rx == 0 && slots.slots[1].tx == 0)
    }

    // MARK: 偏好

    @Test("偏好：默认全开、落盘恢复、只有变化才发通知")
    @MainActor
    func preferences() throws {
        // 偏好已迁到功能自己的目录：settings.json（见 FeatureSettings），不再是 UserDefaults。
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-nm-prefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = FeatureStorage(id: .networkMonitor, directory: dir)
        let box = NetworkMonitorNotificationCounter()
        let token = NotificationCenter.default.addObserver(
            forName: NetworkMonitorPreferences.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { box.value += 1 }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let prefs = NetworkMonitorPreferences(settings: storage.settings())
        #expect(prefs.menuBarEnabled)
        #expect(prefs.showArrows)
        #expect(prefs.notifyNewApp)

        prefs.menuBarEnabled = false
        #expect(box.value == 1)
        prefs.menuBarEnabled = false
        #expect(box.value == 1)
        let saved = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: storage.file("settings.json"))) as? [String: Any])
        #expect(saved["networkMonitor.menuBarEnabled"] as? Bool == false)

        prefs.notifyNewApp = false
        prefs.showArrows = false
        #expect(box.value == 3)

        let reloaded = NetworkMonitorPreferences(settings: storage.settings())
        #expect(!reloaded.menuBarEnabled)
        #expect(!reloaded.showArrows)
        #expect(!reloaded.notifyNewApp)
    }

    // MARK: 数据库

    @Test("流量库：排行、其他、按小时、分钟序列、开机汇总与清除口径")
    func databaseQueries() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-nm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("traffic.sqlite")
        let db = try TrafficDatabase(url: url)

        try db.exec("""
            INSERT INTO apps(key, name, kind, bundle_id, path, first_seen, last_seen)
            VALUES('cli:foo', 'foo', 1, NULL, '/tmp/foo', 0, 0);
            INSERT INTO apps(key, name, kind, bundle_id, path, first_seen, last_seen)
            VALUES('system', 'System', 2, NULL, '', 0, 0);
            INSERT INTO daily(day, app_key, rx, tx) VALUES('2026-12-30', 'cli:foo', 1000, 500);
            INSERT INTO daily(day, app_key, rx, tx) VALUES('2026-12-30', 'system', 200, 100);
            INSERT INTO daily_proc(day, app_key, proc, rx, tx) VALUES('2026-12-30', 'cli:foo', 'foo', 1000, 500);
            INSERT INTO daily_if(day, rx, tx) VALUES('2026-12-30', 1500, 700);
            """)

        let day = "2026-12-30"
        let ids = db.identities()
        #expect(ids["cli:foo"]?.name == "foo")
        #expect(ids["system"]?.kind == .system)

        let ranking = db.ranking(from: day, to: day)
        #expect(ranking.map(\.identity.key) == ["cli:foo", "other", "system"])
        #expect(ranking[0].bytes == TrafficBytes(rx: 1000, tx: 500))
        #expect(ranking[1].identity.key == TrafficAppIdentity.otherKey)
        #expect(ranking[1].bytes == TrafficBytes(rx: 300, tx: 100))
        #expect(ranking[2].bytes == TrafficBytes(rx: 200, tx: 100))

        #expect(db.otherBytes(from: day, to: day) == TrafficBytes(rx: 300, tx: 100))
        let totals = db.dayTotals(from: day, to: day)
        #expect(totals[day] == TrafficBytes(rx: 1500, tx: 700))
        #expect(db.firstDay() == day)

        let procs = db.processes(app: "cli:foo", from: day, to: day)
        #expect(procs.count == 1)
        #expect(procs[0].name == "foo")
        #expect(procs[0].bytes == TrafficBytes(rx: 1000, tx: 500))

        let base = Int(TrafficDay.date(day)!.timeIntervalSince1970)
        let hour1 = base + 3600
        let hour2 = base + 2 * 3600
        try db.exec("""
            INSERT INTO minute_if(ts, rx, tx) VALUES(\(hour1), 100, 50);
            INSERT INTO minute_if(ts, rx, tx) VALUES(\(hour2), 80, 20);
            INSERT INTO minute_app(ts, app_key, rx, tx) VALUES(\(hour1), 'cli:foo', 100, 50);
            """)
        let fooHourly = db.hourly(app: "cli:foo", day: day)
        #expect(fooHourly[1] == TrafficBytes(rx: 100, tx: 50))
        #expect(fooHourly[2] == TrafficBytes())
        let ifaceHourly = db.hourly(app: nil, day: day)
        #expect(ifaceHourly[1] == TrafficBytes(rx: 100, tx: 50))
        let otherHourly = db.hourly(app: TrafficAppIdentity.otherKey, day: day)
        #expect(otherHourly[2] == TrafficBytes(rx: 80, tx: 20))

        let minutes = db.minuteSeries(from: hour1, to: hour1 + 60)
        #expect(minutes[hour1] == TrafficBytes(rx: 100, tx: 50))
        let appBetween = db.appsBetween(from: hour1, to: hour1 + 60)
        #expect(appBetween.count == 1)
        #expect(appBetween[0].key == "cli:foo")
        #expect(appBetween[0].bytes == TrafficBytes(rx: 100, tx: 50))

        try db.exec("""
            INSERT INTO boot_app(boot, app_key, rx, tx) VALUES('boot1', 'cli:foo', 500, 200);
            INSERT INTO boot_if(boot, start, rx, tx) VALUES('boot1', 0, 700, 300);
            """)
        let boot = db.bootRanking(boot: "boot1", nicSinceBoot: TrafficBytes(rx: 900, tx: 400))
        let bootByKey = Dictionary(uniqueKeysWithValues: boot.map { ($0.identity.key, $0.bytes) })
        #expect(bootByKey["cli:foo"] == TrafficBytes(rx: 500, tx: 200))
        #expect(bootByKey[TrafficAppIdentity.otherKey] == TrafficBytes(rx: 200, tx: 100))
        #expect(bootByKey[TrafficAppIdentity.unrecordedKey] == TrafficBytes(rx: 200, tx: 100))

        #expect(db.fileSize > 0)
        #expect(TrafficDatabase.fileSize(at: url) > 0)

        try db.clearStats(meta: ["networkMonitor.firstLaunch": "1"])
        #expect(db.ranking(from: day, to: day).isEmpty)
        #expect(db.identities().count == 2, "清除统计要保留已识别的 App 列表")
        #expect(db.metaValue("networkMonitor.firstLaunch") == "1")
    }
}