import AppKit
import Foundation
import Observation

/// 流量监控的运行入口：按功能开关启停采集器，向上把每秒读数交给菜单栏状态项与工作区。
/// 所有对外的可观察状态都在主线程上；采集、写库在 `TrafficCollector` / `TrafficRecorder` 自己的串行队列上。
@MainActor
@Observable
public final class NetworkMonitorRuntime {
    public static let shared = NetworkMonitorRuntime()

    public let preferences = NetworkMonitorPreferences.shared
    public let liveModel = NetworkMonitorLiveModel()

    /// 每秒一帧的速率回调（菜单栏状态项用）
    @ObservationIgnored public var onRateUpdate: ((Double, Double) -> Void)?
    @ObservationIgnored private var db: TrafficDatabase?
    @ObservationIgnored private var recorder: TrafficRecorder?
    @ObservationIgnored private var collector: TrafficCollector?
    @ObservationIgnored private var notifier: NetworkMonitorNotifier?
    @ObservationIgnored private var sleepObserver: NSObjectProtocol?
    @ObservationIgnored private var desiredEnabled = false

    public private(set) var isRunning = false
    /// 启动失败时的原因（数据库打不开之类）；正常为 nil
    public private(set) var startError: String?

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushBeforeSleep()
            }
        }
    }

    // MARK: - 生命周期

    /// 功能开关的唯一入口（AppDelegate.applyFeatureLifecycle 调）。
    public func setEnabled(_ on: Bool) {
        desiredEnabled = on
        if on {
            startIfNeeded()
        } else {
            stop()
        }
    }

    private func startIfNeeded() {
        guard desiredEnabled, !isRunning else { return }
        do {
            try FileManager.default.createDirectory(at: NetworkMonitorPaths.directory, withIntermediateDirectories: true)
            let database = try TrafficDatabase(url: NetworkMonitorPaths.database)
            let queue = DispatchQueue(label: "app.misckit.networkMonitor.engine", qos: .utility)
            let recorder = TrafficRecorder(db: database, engine: queue)
            let collector = TrafficCollector(recorder: recorder)
            recorder.onNewApp = { id in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        NetworkMonitorRuntime.shared.handleNewApp(id)
                    }
                }
            }
            collector.onLive = { snapshot in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        NetworkMonitorRuntime.shared.receive(snapshot)
                    }
                }
            }
            self.db = database
            self.recorder = recorder
            self.collector = collector
            let notifier = NetworkMonitorNotifier()
            self.notifier = notifier
            if preferences.notifyNewApp {
                notifier.prepareIfNeeded()
            }
            collector.start()
            isRunning = true
            startError = nil
            NetworkMonitorLog.info("启动成功，数据库 \(NetworkMonitorPaths.database.path)")
        } catch {
            startError = error.localizedDescription
            isRunning = false
            NetworkMonitorLog.info("启动失败：\(error.localizedDescription)")
        }
    }

    /// 停掉采集器（把内存里的增量写进库），保留已有数据。
    public func stop() {
        guard isRunning else { return }
        collector?.shutdown()
        collector = nil
        recorder = nil
        db = nil
        isRunning = false
        NetworkMonitorLog.info("已停止采集")
    }

    private func flushBeforeSleep() {
        guard let recorder, let collector else { return }
        let queue = collector.queue
        queue.async { recorder.flush() }
    }

    private func receive(_ snapshot: TrafficLive) {
        liveModel.receive(snapshot)
        onRateUpdate?(snapshot.tx, snapshot.rx)
    }

    private func handleNewApp(_ id: TrafficAppIdentity) {
        guard preferences.notifyNewApp else { return }
        notifier?.notify(id)
    }

    /// 设置页把「新程序联网通知」打开时补请一次授权（系统只弹一次）。
    public func refreshNotificationAuthorization() {
        guard isRunning, preferences.notifyNewApp else { return }
        notifier?.prepareIfNeeded()
    }

    // MARK: - 工作区可见性

    /// 启动器面板当前是否显示着流量工作区。视图里的定时刷新拿它做闸，面板收起后不再查库重画。
    public var workspaceVisible: Bool { liveModel.isVisible }

    /// 面板进入 / 离开流量工作区：可见时 1 秒问一次连接计数（正在用网跟得上），隐藏时 2 秒一次省 CPU。
    public func setWorkspaceVisible(_ visible: Bool) {
        if visible {
            liveModel.reveal()
        } else {
            liveModel.hide()
        }
        collector?.setFastPolling(visible)
    }

    // MARK: - 数据

    public func clearStats(completion: @escaping @MainActor (String?) -> Void) {
        guard let collector else {
            completion(L10n.NetworkMonitor.Settings.notRunning)
            return
        }
        collector.clearStats { failure in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(failure)
                }
            }
        }
    }

    public var databaseSize: Int64 {
        if let db { return db.fileSize }
        return TrafficDatabase.fileSize(at: NetworkMonitorPaths.database)
    }

    /// 把只读查询丢给 Recorder 的队列，结果回主线程。没启动时直接不回调。
    public func query<T: Sendable>(_ work: @escaping @Sendable (TrafficDatabase) -> T,
                                   completion: @escaping @MainActor (T) -> Void) {
        guard let recorder else { return }
        recorder.query(work) { result in
            MainActor.assumeIsolated {
                completion(result)
            }
        }
    }

    /// 排行页的区间查询：`sinceBoot` 要现场读网卡计数与开机基线，`all` 要查最早一天，
    /// 这些内部件不暴露给界面层，统一在这里拼好。
    public func rank(period: NetworkMonitorPeriod, completion: @escaping @MainActor (TrafficRankingSnapshot) -> Void) {
        guard let recorder else {
            let today = TrafficDay.key()
            completion(TrafficRankingSnapshot(rows: [], from: today, to: today))
            return
        }
        let now = Date()
        recorder.query { db in
            switch period {
            case .sinceBoot:
                let nic = TrafficInterfaceCounters.read().map { TrafficBytes(rx: $0.rx, tx: $0.tx) }
                let since = nic.map { $0.minus(db.bootBaseline() ?? TrafficBytes()) }
                let rows = db.bootRanking(boot: TrafficBootSession.id, nicSinceBoot: since)
                return TrafficRankingSnapshot(rows: rows,
                                              from: TrafficDay.key(TrafficBootSession.bootTime),
                                              to: TrafficDay.key(now))
            case .all:
                let to = TrafficDay.key(now)
                guard let first = db.firstDay() else {
                    return TrafficRankingSnapshot(rows: [], from: to, to: to)
                }
                return TrafficRankingSnapshot(rows: db.ranking(from: first, to: to), from: first, to: to)
            default:
                let range = period.range(firstDay: nil, now: now) ?? (TrafficDay.key(now), TrafficDay.key(now))
                return TrafficRankingSnapshot(rows: db.ranking(from: range.from, to: range.to),
                                              from: range.from, to: range.to)
            }
        } completion: { result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(result)
                }
            }
        }
    }

    /// 最近 1 小时的 10 秒格（曲线「1 小时」用）与当前认识的 App 表。
    public func buckets(_ completion: @escaping @MainActor ([TrafficBucket], [String: TrafficAppIdentity]) -> Void) {
        guard let recorder else { return }
        recorder.engine.async {
            let buckets = recorder.buckets
            let identities = recorder.identities
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(buckets, identities)
                }
            }
        }
    }

    /// 工具行副标题：运行中显示今天的累计，未运行给一句静态说明。
    public var summarySubtitle: String {
        guard isRunning else { return L10n.Tools.NetworkMonitor.subtitle }
        let total = liveModel.latest.todayTotal
        return L10n.Tools.NetworkMonitor.todayUsage(
            down: TrafficFormat.bytes(Double(total.rx)),
            up: TrafficFormat.bytes(Double(total.tx)))
    }
}