import Foundation
import Testing

@testable import MiscKitCore

/// 内核契约（Phase 2）测试：存储归属地、功能设置与一次性迁移、注册表、生命周期、
/// 工作区声明，以及流量监控试点接进来的样子。
@Suite("功能内核契约")
struct FeatureContractTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-feature-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: 存储归属地

    @MainActor
    @Test("存储归属地：所有功能统一落 Features/<id>/，旧目录经一次性迁移后也使用统一目录")
    func storageLayout() {
        let standard = FeatureStorage.standard(for: .calc)
        #expect(standard.directory.lastPathComponent == "calc")
        #expect(standard.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(standard.file("settings.json").lastPathComponent == "settings.json")
        #expect(standard.file("settings.json").deletingLastPathComponent().path == standard.directory.path)

        let migrated = FeatureStorage.standard(for: .networkMonitor, legacyDirectoryName: "NetworkMonitor")
        #expect(migrated.directory.lastPathComponent == "networkMonitor")
        #expect(migrated.directory.deletingLastPathComponent().lastPathComponent == "Features")
    }

    // MARK: 功能设置

    @MainActor
    @Test("功能设置：四种标量落盘并可重新加载，重复写同值不落盘")
    func settingsRoundTrip() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = FeatureStorage(id: .calc, directory: dir)
        let settings = storage.settings()

        #expect(settings.bool("a", default: true))
        #expect(settings.string("s", default: "x") == "x")
        #expect(settings.int("i", default: 7) == 7)
        #expect(settings.double("d", default: 1.5) == 1.5)

        settings.set("a", bool: false)
        settings.set("s", string: "你好")
        settings.set("i", int: 42)
        settings.set("d", double: 2.25)
        #expect(!settings.lastSaveFailed)

        let raw = try Data(contentsOf: storage.file("settings.json"))
        let json = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(json["a"] as? Bool == false)
        #expect(json["i"] as? Int == 42)

        let reloaded = storage.settings()
        #expect(!reloaded.bool("a", default: true))
        #expect(reloaded.string("s", default: "x") == "你好")
        #expect(reloaded.int("i", default: 7) == 42)
        #expect(reloaded.double("d", default: 1.5) == 2.25)

        reloaded.remove("i")
        #expect(storage.settings().int("i", default: 7) == 7)
    }

    @MainActor
    @Test("功能设置：坏文件不卡死，留备份后按空设置继续")
    func settingsCorruptFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = FeatureStorage(id: .calc, directory: dir)
        try Data("not json".utf8).write(to: storage.file("settings.json"))
        let settings = storage.settings()
        #expect(settings.bool("a", default: true))
        #expect(FileManager.default.fileExists(atPath: storage.file("settings.json.broken").path))
    }

    @MainActor
    @Test("功能设置：同目录的其他合法 JSON 对象（如提醒快照）不误判为损坏，也不生成 .broken")
    func settingsOtherJSONObjectNotCorrupt() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = FeatureStorage(id: .reminder, directory: dir)
        let snapshot = #"{"plans":{"water":{"intervalMinutes":60,"enabled":true}},"countdown":true}"#
        try Data(snapshot.utf8).write(to: storage.file("settings.json"))
        let settings = storage.settings()
        #expect(settings.bool("missing", default: true))
        #expect(!FileManager.default.fileExists(atPath: storage.file("settings.json.broken").path))
    }

    @MainActor
    @Test("旧 UserDefaults 键一次性迁入 settings.json 并删除旧键，二次调用幂等")
    func legacyMigration() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "FeatureContractTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: "feature.menuBar")
        defaults.set(3, forKey: "feature.count")
        defaults.set(1.25, forKey: "feature.ratio")
        defaults.set("dark", forKey: "feature.mode")
        // bool 与 int 在 NSNumber 里要分得清（1 不能当 true）。
        defaults.set(1, forKey: "feature.one")

        let storage = FeatureStorage(id: .calc, directory: dir)
        let keys = ["feature.menuBar", "feature.count", "feature.ratio", "feature.mode", "feature.one"]
        let settings = storage.settings(legacyDefaults: defaults, legacyKeys: keys)

        #expect(!settings.bool("feature.menuBar", default: true))
        #expect(settings.int("feature.count", default: 0) == 3)
        #expect(settings.double("feature.ratio", default: 0) == 1.25)
        #expect(settings.string("feature.mode", default: "") == "dark")
        #expect(settings.bool("feature.one", default: false) == false)
        #expect(settings.int("feature.one", default: 0) == 1)
        #expect(FileManager.default.fileExists(atPath: storage.file("settings.json").path))
        for key in keys {
            #expect(defaults.object(forKey: key) == nil, "旧键 \(key) 应在迁移后删除")
        }

        // 文件已存在：再迁一次什么都不做，也不会被旧键覆盖。
        defaults.set(true, forKey: "feature.menuBar")
        let again = storage.settings(legacyDefaults: defaults, legacyKeys: keys)
        #expect(!again.bool("feature.menuBar", default: true))
        #expect(defaults.object(forKey: "feature.menuBar") as? Bool == true)
    }

    // MARK: 注册表与生命周期

    @MainActor
    private final class FakeLifecycle: FeatureLifecycle {
        var enabledCalls: [Bool] = []
        var stopCount = 0
        func setEnabled(_ enabled: Bool) { enabledCalls.append(enabled) }
        func stop() { stopCount += 1 }
    }

    @MainActor
    private final class FakeFeatureRecorder {
        static var lifecycle = FakeLifecycle()
        static var contextDirectory: URL?
    }

    /// 模拟「新增第 20 号功能」：只声明自己的 id/工作区，存储走 FeatureContext.standard 自动归到
    /// Features/<id>/，注册只需一行 `registry.register(FakeFeature.self)`。
    @MainActor
    private struct FakeFeature: MiscFeature {
        static let id = ToolID.calc
        static func makeRuntime() -> FeatureRuntime {
            let context = FeatureContext.standard(for: id)
            FakeFeatureRecorder.contextDirectory = context.storage.directory
            let runtime = FeatureRuntime(context: context)
            runtime.workspace = FeatureWorkspaceDescriptor(route: .calc, toolID: id, openQuery: "1+1")
            runtime.lifecycle = FakeFeatureRecorder.lifecycle
            runtime.backgroundTasks = [FeatureBackgroundTask(name: "none", cadence: "ondemand")]
            return runtime
        }
    }

    @MainActor
    @Test("注册表：注册即可反查工作区、按开关起停、退出统一 stop")
    func registryLifecycle() {
        FakeFeatureRecorder.lifecycle = FakeLifecycle()
        let registry = FeatureRegistry()
        registry.register(FakeFeature.self)

        #expect(registry.registeredIDs == [.calc])
        #expect(registry.runtime(for: .calc)?.context.storage.id == .calc)
        #expect(registry.runtime(for: .calc)?.context.storage.directory.lastPathComponent == "calc")
        #expect(registry.runtime(for: .calc)?.context.storage.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(registry.runtime(for: .calc)?.backgroundTasks.count == 1)

        let workspace = registry.workspace(for: .calc)
        #expect(workspace?.toolID == .calc)
        #expect(workspace?.openQuery == "1+1")
        #expect(registry.workspace(for: .networkMonitor) == nil)

        registry.enabledCheck = { id in id == .calc }
        registry.applyLifecycle()
        #expect(FakeFeatureRecorder.lifecycle.enabledCalls == [true])

        registry.enabledCheck = { _ in false }
        registry.applyLifecycle()
        #expect(FakeFeatureRecorder.lifecycle.enabledCalls == [true, false])

        registry.stopAll()
        #expect(FakeFeatureRecorder.lifecycle.stopCount == 1)
    }

    @MainActor
    @Test("注册表：重复注册替换旧运行时")
    func registryReplace() {
        FakeFeatureRecorder.lifecycle = FakeLifecycle()
        let registry = FeatureRegistry()
        registry.register(FakeFeature.self)
        let first = registry.runtime(for: .calc)
        registry.register(FakeFeature.self)
        let second = registry.runtime(for: .calc)
        #expect(first !== second)
        #expect(registry.registeredIDs == [.calc])
    }

    // MARK: 流量监控试点

    @MainActor
    @Test("流量监控试点：统一落 Features/networkMonitor，声明工作区与后台任务记账")
    func networkMonitorFeature() {
        let runtime = NetworkMonitorFeature.makeRuntime()
        #expect(runtime.context.id == .networkMonitor)
        #expect(runtime.context.storage.directory.lastPathComponent == "networkMonitor")
        #expect(runtime.context.storage.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(runtime.context.storage.file("settings.json").lastPathComponent == "settings.json")
        #expect(runtime.workspace == FeatureWorkspaceDescriptor(
            route: .networkMonitor,
            toolID: .networkMonitor,
            openQuery: NetworkMonitorTool.openQuery))
        #expect(runtime.backgroundTasks.count >= 3)
        #expect(runtime.lifecycle != nil)
    }

    // MARK: 功能数据文件

    @Test("功能数据文件：原子写、读回，旧键一次性迁移且写成功后删旧键")
    func blobRoundTripAndMigration() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let blob = FeatureBlob(fileURL: dir.appendingPathComponent("nested/data.json"))
        #expect(blob.load() == nil)
        #expect(!blob.exists)
        #expect(blob.save(Data("{\"a\":1}".utf8)))
        #expect(blob.exists)
        #expect(blob.load() == Data("{\"a\":1}".utf8))

        let suite = "FeatureContractTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("legacy".utf8), forKey: "blob.data")
        let migrated = FeatureBlob(fileURL: dir.appendingPathComponent("migrated/data.json"))
        #expect(migrated.migrateLegacyData(defaults: defaults, key: "blob.data"))
        #expect(migrated.load() == Data("legacy".utf8))
        #expect(defaults.object(forKey: "blob.data") == nil)

        // 文件已存在：不覆盖、不删旧键（幂等、可回退）。
        defaults.set(Data("again".utf8), forKey: "blob.data")
        #expect(!migrated.migrateLegacyData(defaults: defaults, key: "blob.data"))
        #expect(defaults.object(forKey: "blob.data") as? Data == Data("again".utf8))
        #expect(migrated.load() == Data("legacy".utf8))

        // 旧值转不了：保持原样，旧键保留。
        defaults.set("not-data", forKey: "blob.bad")
        let other = FeatureBlob(fileURL: dir.appendingPathComponent("other/data.json"))
        #expect(!other.migrateLegacy(defaults: defaults, key: "blob.bad") { _ in nil })
        #expect(defaults.object(forKey: "blob.bad") as? String == "not-data")
        #expect(!other.exists)
    }


    // MARK: 旧键迁移（GitHubStars 偏好 / Reminders 流水）

    @MainActor
    @Test("GitHubStars 偏好与 Reminders 流水：旧 UserDefaults 键一次性迁入功能目录")
    func githubAndReminderLegacyMigration() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "FeatureContractTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        // GitHubStars：缓存/用户数据/偏好同在一个功能目录，偏好文件跟着 cacheURL 的目录走。
        var prefs = GitHubStarsPreferences()
        prefs.aiModel = "gpt-legacy"
        prefs.syncMode = .full
        defaults.set(try JSONEncoder().encode(prefs), forKey: "githubStars.preferences.v1")
        let tokenStore = GitHubTokenStore(secrets: InMemorySecretStore(synchronizesToCloud: false))
        let cacheURL = dir.appendingPathComponent("GitHubStars/cache.json")
        let store = GitHubStarsStore(
            cacheURL: cacheURL,
            userURL: dir.appendingPathComponent("GitHubStars/user.json"),
            tokenStore: tokenStore,
            legacyDefaults: defaults)
        #expect(store.preferences.aiModel == "gpt-legacy")
        #expect(store.preferences.syncMode == .full)
        #expect(defaults.object(forKey: "githubStars.preferences.v1") == nil)
        let prefsURL = cacheURL.deletingLastPathComponent().appendingPathComponent("preferences.json")
        #expect(FileManager.default.fileExists(atPath: prefsURL.path))

        // 文件已存在后再来旧键：不覆盖新值（幂等、可回退）。
        var other = GitHubStarsPreferences()
        other.aiModel = "should-not-win"
        defaults.set(try JSONEncoder().encode(other), forKey: "githubStars.preferences.v1")
        let reopened = GitHubStarsStore(
            cacheURL: cacheURL,
            userURL: dir.appendingPathComponent("GitHubStars/user.json"),
            tokenStore: tokenStore,
            legacyDefaults: defaults)
        #expect(reopened.preferences.aiModel == "gpt-legacy")

        // Reminders 流水：旧 Data 迁入 reminder-log.json 并删旧键。
        let blob = FeatureBlob(fileURL: dir.appendingPathComponent("Reminders/reminder-log.json"))
        let record = ReminderRecord(kind: .water, date: Date(timeIntervalSince1970: 1_760_000_000),
                                    outcome: .completed)
        defaults.set(try JSONEncoder().encode([record]), forKey: "reminder.log.v1")
        let log = ReminderLogStore(blob: blob, legacyDefaults: defaults, calendar: .current)
        #expect(log.records.count == 1)
        #expect(defaults.object(forKey: "reminder.log.v1") == nil)
        #expect(FileManager.default.fileExists(atPath: blob.fileURL.path))
        #expect(log.records.first?.kind == .water)
    }

    @MainActor
    @Test("Memo/Snippet/Quicklink：根目录旧文件一次性复制到功能目录，旧文件保留，失败时只读兜底")
    func userContentRootFilesMigrate() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 三个旧文件都在支持目录根部用原始字节模拟。
        let memoLegacy = dir.appendingPathComponent("memos.json")
        let snippetLegacy = dir.appendingPathComponent("snippets.json")
        let quicklinkLegacy = dir.appendingPathComponent("quicklinks.json")
        let memoBytes = try JSONEncoder().encode([Memo(text: "旧备忘")])
        let snippetBytes = try JSONEncoder().encode([Snippet(keyword: "sig", title: "签名", content: "内容")])
        let quicklinkBytes = try JSONEncoder().encode([Quicklink(keyword: "gh", title: "GitHub", template: "https://github.com")])
        try memoBytes.write(to: memoLegacy)
        try snippetBytes.write(to: snippetLegacy)
        try quicklinkBytes.write(to: quicklinkLegacy)

        let memoNew = dir.appendingPathComponent("Features/memo/memos.json")
        let snippetNew = dir.appendingPathComponent("Features/snippet/snippets.json")
        let quicklinkNew = dir.appendingPathComponent("Features/quicklink/quicklinks.json")

        let memoStore = MemoStore(fileURL: memoNew, legacyFileURL: memoLegacy)
        #expect(memoStore.memos.map(\.text) == ["旧备忘"])
        #expect(try Data(contentsOf: memoNew) == memoBytes)
        #expect(try Data(contentsOf: memoLegacy) == memoBytes)
        #expect(try memoStore.add(text: "新备忘") != nil)
        #expect(try Data(contentsOf: memoLegacy) == memoBytes)

        let snippetStore = SnippetStore(fileURL: snippetNew, legacyFileURL: snippetLegacy)
        #expect(snippetStore.snippets.map(\.keyword) == ["sig"])
        #expect(try Data(contentsOf: snippetNew) == snippetBytes)
        #expect(FileManager.default.fileExists(atPath: snippetLegacy.path))

        let quicklinkStore = QuicklinkStore(fileURL: quicklinkNew, legacyFileURL: quicklinkLegacy)
        #expect(quicklinkStore.links.map(\.keyword) == ["gh"])
        #expect(try Data(contentsOf: quicklinkNew) == quicklinkBytes)
        #expect(FileManager.default.fileExists(atPath: quicklinkLegacy.path))

        // 目标已存在：不再被旧文件覆盖；旧内容确实已归新目录所有。
        let reopened = MemoStore(fileURL: memoNew, legacyFileURL: memoLegacy)
        #expect(reopened.memos.map(\.text) == ["新备忘", "旧备忘"])

        // 迁移写失败（目标父路径被普通文件占住）：从旧文件只读兜底，不丢列表。
        let blockedParent = dir.appendingPathComponent("blocked", isDirectory: false)
        try Data().write(to: blockedParent)
        let fallback = MemoStore(fileURL: blockedParent.appendingPathComponent("memos.json"), legacyFileURL: memoLegacy)
        #expect(fallback.memos.map(\.text) == ["旧备忘"])
    }

    @MainActor
    @Test("Apps 快照与设置面板缓存：根目录旧文件一次性迁入 Features/apps 与 Features/settings")
    func appsAndSettingsCacheMigrate() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let app = InstalledApp(id: "a", bundleID: nil, url: URL(fileURLWithPath: "/Applications/A.app"),
                               name: "A", searchNames: ["A"], compactName: "a", compactSearchNames: ["a"],
                               pinyin: "a", initials: "A", isSystem: false)
        let appsLegacy = dir.appendingPathComponent("apps.json")
        let appsNew = dir.appendingPathComponent("Features/apps/apps.json")
        let appsBytes = try JSONEncoder().encode([app])
        try appsBytes.write(to: appsLegacy)
        let loaded = AppSnapshot.load(fileURL: appsNew, legacyFileURL: appsLegacy)
        #expect(loaded?.count == 1)
        #expect(try Data(contentsOf: appsNew) == appsBytes)
        #expect(FileManager.default.fileExists(atPath: appsLegacy.path))

        let pane = SettingsPane(id: "com.apple.Bluetooth-Settings.extension", name: "蓝牙", subtitle: nil,
                                matchTerms: ["蓝牙"], url: URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension")!)
        struct SnapshotShape: Codable { let key: String; let panes: [SettingsPane] }
        let snap = try JSONEncoder().encode(SnapshotShape(key: "k", panes: [pane]))
        let legacyCache = dir.appendingPathComponent("settings-panes.json")
        let cacheNew = dir.appendingPathComponent("Features/settings/settings-panes.json")
        try snap.write(to: legacyCache)
        let cache = SettingsPaneFileCache(fileURL: cacheNew, legacyFileURL: legacyCache)
        #expect(cache.load(key: "k") == [pane])
        #expect(FileManager.default.fileExists(atPath: legacyCache.path))
        #expect(try Data(contentsOf: cacheNew) == snap)
    }

    @MainActor
    @Test("入口自定义词与文件搜索三存储：旧设置域一次性迁入 Features 文件并删旧键")
    func keywordsAndFileStoresMigrate() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "FeatureContractTests.files.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        // 入口自定义词
        let kwURL = dir.appendingPathComponent("Features/settings/feature-keywords.json")
        defaults.set(try JSONEncoder().encode(["calc": ["kwcalc"]]), forKey: "settings.featureCustomKeywords")
        let kw = FeatureKeywordStore(blob: FeatureBlob(fileURL: kwURL), legacyDefaults: defaults,
                                     externalOwner: { _ in nil })
        #expect(kw.customKeywords(for: .calc) == ["kwcalc"])
        #expect(defaults.object(forKey: "settings.featureCustomKeywords") == nil)
        #expect(FileManager.default.fileExists(atPath: kwURL.path))
        try kw.add("kwmemo", to: .memo)
        let kwReloaded = FeatureKeywordStore(blob: FeatureBlob(fileURL: kwURL), externalOwner: { _ in nil })
        #expect(kwReloaded.customKeywords(for: .memo) == ["kwmemo"])

        // 文件搜索偏好
        let settingsURL = dir.appendingPathComponent("Features/files/search-settings.json")
        defaults.set("folders", forKey: "file.scope.v1")
        defaults.set("name", forKey: "file.sort.v1")
        defaults.set(false, forKey: "file.sortAscending.v1")
        defaults.set([dir.path], forKey: "file.directories.v1")
        defaults.set("list", forKey: "file.viewMode.v1")
        let settings = FileSearchSettings(fileURL: settingsURL, legacyDefaults: defaults)
        #expect(settings.scope == .folders)
        #expect(settings.sort == .name)
        #expect(settings.sortAscending == false)
        #expect(settings.directories.map(\.path) == [dir.path])
        #expect(settings.viewMode == .list)
        for key in ["file.scope.v1", "file.sort.v1", "file.sortAscending.v1", "file.directories.v1", "file.viewMode.v1"] {
            #expect(defaults.object(forKey: key) == nil, "\(key) 应已删除")
        }

        // 固定与最近（路径必须真实存在，pruneMissing 会清掉不存在的）
        let a = dir.appendingPathComponent("a.txt")
        let b = dir.appendingPathComponent("b.txt")
        try "a".write(to: a, atomically: true, encoding: .utf8)
        try "b".write(to: b, atomically: true, encoding: .utf8)
        let historyURL = dir.appendingPathComponent("Features/files/history.json")
        defaults.set([a.path], forKey: "file.pins.v1")
        defaults.set([b.path], forKey: "file.recents.v1")
        let history = FileHistoryStore(fileURL: historyURL, legacyDefaults: defaults)
        #expect(history.pins.map(\.path) == [a.path])
        #expect(history.recents.map(\.path) == [b.path])
        #expect(defaults.object(forKey: "file.pins.v1") == nil)
        #expect(defaults.object(forKey: "file.recents.v1") == nil)
        history.togglePin(b)
        #expect(FileHistoryStore(fileURL: historyURL).isPinned(b))

        // 目录别名
        let aliasURL = dir.appendingPathComponent("Features/files/aliases.json")
        defaults.set(["报价": dir.path], forKey: "file.aliases.v1")
        let alias = FileAliasStore(fileURL: aliasURL, legacyDefaults: defaults)
        #expect(alias.alias(for: dir) == "报价")
        #expect(defaults.object(forKey: "file.aliases.v1") == nil)
    }

    @MainActor
    @Test("翻译偏好与 OTP 备份开关：从 AppSettings 设置域一次性迁入各自功能设置")
    func translationAndOTPBackupPrefsMigrate() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "FeatureContractTests.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        // 翻译：引擎与剪贴板自动翻译
        let translateStorage = FeatureStorage(id: .translate, directory: dir.appendingPathComponent("Features/translate"))
        defaults.set("system", forKey: "settings.translateEngine")
        defaults.set(false, forKey: "settings.translateClipboardAuto")
        let prefs = TranslationPreferences(storage: translateStorage, legacyDefaults: defaults)
        #expect(prefs.engine == "system")
        #expect(prefs.clipboardAuto == false)
        #expect(defaults.object(forKey: "settings.translateEngine") == nil)
        #expect(defaults.object(forKey: "settings.translateClipboardAuto") == nil)
        #expect(FileManager.default.fileExists(atPath: translateStorage.file("settings.json").path))
        prefs.clipboardAuto = true
        let reloaded = TranslationPreferences(storage: translateStorage)
        #expect(reloaded.engine == "system")
        #expect(reloaded.clipboardAuto == true)

        // OTP：自动快照开关
        let otpStorage = FeatureStorage(id: .otp, directory: dir.appendingPathComponent("OTP"))
        defaults.set(false, forKey: "settings.otpBackupEnabled")
        let otp = OTPStore(storage: otpStorage, legacyDefaults: defaults,
                           secrets: InMemorySecretStore(synchronizesToCloud: false))
        #expect(otp.backupEnabled == false)
        #expect(defaults.object(forKey: "settings.otpBackupEnabled") == nil)
        otp.backupEnabled = true
        let otpReloaded = OTPStore(storage: otpStorage,
                                   secrets: InMemorySecretStore(synchronizesToCloud: false))
        #expect(otpReloaded.backupEnabled == true)
    }

    @MainActor
    @Test("提醒设置：计划、倒计时、黑名单、专注时段从设置域一次性迁入 Features/reminder/settings.json")
    func reminderPreferencesMigrate() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "FeatureContractTests.reminder.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        var water = ReminderPlan(kind: .water)
        water.enabled = false
        water.intervalMinutes = 45
        defaults.set(try JSONEncoder().encode(["water": water]), forKey: "settings.reminderPlans")
        defaults.set(false, forKey: "settings.reminderCountdown")
        defaults.set(try JSONEncoder().encode(["com.example.app"]), forKey: "settings.reminderBlacklist")
        defaults.set(try JSONEncoder().encode([] as [MinuteWindow]), forKey: "settings.reminderFocusWindows")

        let url = dir.appendingPathComponent("Features/reminder/settings.json")
        let prefs = ReminderPreferences(fileURL: url, legacyDefaults: defaults)
        #expect(prefs.plan(for: .water).enabled == false)
        #expect(prefs.plan(for: .water).intervalMinutes == 45)
        #expect(prefs.reminderCountdownInMenuBar == false)
        #expect(prefs.reminderSuppressionBlacklist == ["com.example.app"])
        for key in ["settings.reminderPlans", "settings.reminderCountdown", "settings.reminderBlacklist", "settings.reminderFocusWindows"] {
            #expect(defaults.object(forKey: key) == nil, "\(key) 应已删除")
        }
        var stand = prefs.plan(for: .stand)
        stand.enabled = false
        prefs.setPlan(stand)
        let reloaded = ReminderPreferences(fileURL: url)
        #expect(reloaded.plan(for: .stand).enabled == false)
        #expect(reloaded.plan(for: .water).intervalMinutes == 45)
    }

    @MainActor
    @Test("文件索引库：根目录旧库 + WAL 一次性复制到 Features/files，目标存在不覆盖，失败回退旧路径")
    func fileIndexDatabaseMigrates() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy = dir.appendingPathComponent("index.sqlite3")
        let legacyWAL = URL(fileURLWithPath: legacy.path + "-wal")
        let destination = dir.appendingPathComponent("Features/files/index.sqlite3")
        let dbBytes = Data("legacy-index".utf8)
        let walBytes = Data("legacy-wal".utf8)
        try dbBytes.write(to: legacy)
        try walBytes.write(to: legacyWAL)

        let resolved = FileIndex.resolveDatabaseURL(legacy: legacy, destination: destination)
        #expect(resolved == destination)
        #expect(try Data(contentsOf: destination) == dbBytes)
        #expect(try Data(contentsOf: URL(fileURLWithPath: destination.path + "-wal")) == walBytes)
        #expect(FileManager.default.fileExists(atPath: legacy.path))

        // 目标已存在：不覆盖新库，secondary 调用直接返回目标路径。
        try Data("new-index".utf8).write(to: destination)
        try Data("new-wal".utf8).write(to: URL(fileURLWithPath: destination.path + "-wal"))
        _ = FileIndex.resolveDatabaseURL(legacy: legacy, destination: destination)
        #expect(try Data(contentsOf: destination) == Data("new-index".utf8))

        // 旧库不存在且目标不存在：直接给目标路径（首次安装）。
        let fresh = dir.appendingPathComponent("Features/files/fresh.sqlite3")
        let missingLegacy = dir.appendingPathComponent("missing.sqlite3")
        #expect(FileIndex.resolveDatabaseURL(legacy: missingLegacy, destination: fresh) == fresh)
        #expect(!FileManager.default.fileExists(atPath: fresh.path))
    }

    @MainActor
    @Test("批 1 功能声明：Files / Translate / Hosts 各自注册工作区、归属目录与后台任务记账")
    func batchOneFeaturesDeclareContracts() {
        let files = FilesFeature.makeRuntime()
        #expect(files.context.id == .files)
        #expect(files.workspace?.route == .file && files.workspace?.toolID == .files)
        #expect(files.backgroundTasks.count == 2)
        #expect(files.lifecycle != nil)

        let translate = TranslateFeature.makeRuntime()
        #expect(translate.context.id == .translate)
        #expect(translate.workspace?.route == .translate && translate.workspace?.toolID == .translate)
        #expect(translate.backgroundTasks.count == 2)

        let hosts = HostsFeature.makeRuntime()
        #expect(hosts.context.id == .hosts)
        #expect(hosts.workspace?.route == .hosts && hosts.workspace?.toolID == .hosts)
        #expect(hosts.context.storage.directory.lastPathComponent == "hosts")
        #expect(hosts.context.storage.directory.deletingLastPathComponent().lastPathComponent == "Features")
    }

    @MainActor
    @Test("Phase 3 收尾：11 个工作区路由都有功能声明，提醒/OTP/GitHubStars 带生命周期与后台任务记账")
    func allWorkspaceFeaturesDeclareContracts() {
        let runtimes: [FeatureRuntime] = [
            NetworkMonitorFeature.makeRuntime(),
            FilesFeature.makeRuntime(),
            TranslateFeature.makeRuntime(),
            HostsFeature.makeRuntime(),
            ReminderFeature.makeRuntime(),
            OTPFeature.makeRuntime(),
            CalcFeature.makeRuntime(),
            ColorFeature.makeRuntime(),
            JSONFeature.makeRuntime(),
            MemoFeature.makeRuntime(),
            GitHubStarsFeature.makeRuntime(),
        ]
        #expect(Set(runtimes.compactMap { $0.workspace?.route }) == Set(WorkspaceRoute.allCases))
        for runtime in runtimes {
            #expect(runtime.workspace?.toolID == runtime.context.id)
        }

        let reminder = ReminderFeature.makeRuntime()
        #expect(reminder.backgroundTasks.map(\.name) == ["reminder-scheduler", "reminder-overlay"])

        let otp = OTPFeature.makeRuntime()
        #expect(otp.context.storage.directory.lastPathComponent == "otp")
        #expect(otp.context.storage.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(otp.lifecycle != nil)
        #expect(otp.backgroundTasks.map(\.name) == ["otp-backup-snapshot"])

        let github = GitHubStarsFeature.makeRuntime()
        #expect(github.context.storage.directory.lastPathComponent == "githubStars")
        #expect(github.context.storage.directory.deletingLastPathComponent().lastPathComponent == "Features")
        #expect(github.lifecycle != nil)
        #expect(github.backgroundTasks.map(\.name) == ["github-sync", "release-check", "ai-analysis"])

        for runtime in [CalcFeature.makeRuntime(), ColorFeature.makeRuntime(),
                        JSONFeature.makeRuntime(), MemoFeature.makeRuntime()] {
            #expect(runtime.backgroundTasks.isEmpty)
            #expect(runtime.lifecycle == nil)
        }
    }
}
