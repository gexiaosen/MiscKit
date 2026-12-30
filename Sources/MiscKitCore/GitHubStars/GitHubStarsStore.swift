import Foundation
import Observation
import os

public enum GitHubStarsFilter: String, CaseIterable, Sendable {
    case all
    case untagged
    case noted
}

public enum GitHubStarsSortOrder: String, Codable, CaseIterable, Sendable {
    case starredAt
    case stars
    case updated
    case pushed
    case name
}

public struct GitHubStarsMergeResult: Equatable, Sendable {
    public let addedTags: Int
    public let addedMetadata: Int
    public let addedSubscriptions: Int
    public let addedReadStates: Int

    public init(addedTags: Int = 0, addedMetadata: Int = 0,
                addedSubscriptions: Int = 0, addedReadStates: Int = 0) {
        self.addedTags = addedTags
        self.addedMetadata = addedMetadata
        self.addedSubscriptions = addedSubscriptions
        self.addedReadStates = addedReadStates
    }

    public var totalAdded: Int {
        addedTags + addedMetadata + addedSubscriptions + addedReadStates
    }
}

public struct GitHubStarsNavigationRequest: Equatable, Identifiable, Sendable {
    public let id: UUID
    public var repoID: Int64?
    public var search: String?

    public init(repoID: Int64? = nil, search: String? = nil) {
        self.id = UUID()
        self.repoID = repoID
        self.search = search
    }
}

/// GitHub 星标仓库的本地真相：
/// - `cache.json`：远端可重建的仓库快照与同步锚点；
/// - `user.json`：用户手写的标签、别名、笔记、AI 结果、Release 订阅与已读；
/// - `releases.json`：可重建的 Release 更新与翻译缓存；
/// - 偏好存本功能目录 `preferences.json`（旧版存在标准 `UserDefaults` 的 `githubStars.preferences.v1`
///   首次加载时一次性迁入并删除旧键）；GitHub Token 与 AI Key 只在钥匙串，不进入任何文件、备份或错误文案。
@MainActor
@Observable
public final class GitHubStarsStore {
    public static let shared = GitHubStarsStore(
        cacheURL: defaultCacheURL,
        userURL: defaultUserURL,
        tokenStore: .shared,
        legacyDefaults: .standard
    )

    public static var defaultDirectory: URL {
        FeatureStorage.standard(for: .githubStars, legacyDirectoryName: "GitHubStars").directory
    }

    public static var defaultCacheURL: URL {
        defaultDirectory.appendingPathComponent("cache.json")
    }

    public static var defaultUserURL: URL {
        defaultDirectory.appendingPathComponent("user.json")
    }

    private static let preferencesKey = "githubStars.preferences.v1"
    private static let releaseCheckConcurrency = 3
    private static let analysisCooldown: TimeInterval = 60
    private static let releaseCheckSuccessCache: Int = 50

    // MARK: - 可观察状态

    public private(set) var stars: [GitHubStar] = []
    public private(set) var accountLogin: String?
    public private(set) var lastSyncedAt: Date?
    public private(set) var userData: GitHubStarsUserData = .empty
    public private(set) var hasToken = false
    public private(set) var isConnecting = false
    public private(set) var isSyncing = false
    public private(set) var syncProgress = 0
    public var syncError: GitHubStarsError?
    public private(set) var syncState: GitHubStarsSyncState?
    public private(set) var lastSyncSummary: GitHubStarsSyncSummary?

    public var preferences: GitHubStarsPreferences {
        didSet { persistPreferences() }
    }
    public private(set) var hasAIKey = false

    public private(set) var releasesCache: GitHubReleasesCache = .init()
    public private(set) var releasesByRepo: [Int64: [GitHubRelease]] = [:]
    public private(set) var readmeByRepo: [Int64: String] = [:]
    public private(set) var isCheckingReleases = false
    public private(set) var releaseCheckProgress = 0
    public private(set) var releaseCheckTotal = 0
    public private(set) var releaseError: GitHubStarsError?
    public private(set) var releaseCheckFailures: [Int64: String] = [:]
    public private(set) var rateLimit: GitHubRateLimit?

    public private(set) var isAnalyzing = false
    public private(set) var analysisRunningIDs: Set<Int64> = []
    public private(set) var analysisTotal = 0
    public private(set) var analysisDone = 0
    public private(set) var lastAIError: GitHubAIError?
    public private(set) var analysisFailed: [Int64: GitHubAIError] = [:]
    public private(set) var availableModels: [String] = []
    public private(set) var isLoadingModels = false
    public private(set) var translationsInProgress: Set<Int64> = []

    public private(set) var navigationRequest: GitHubStarsNavigationRequest?
    public private(set) var unstarringRepoIDs: Set<Int64> = []

    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let userURL: URL
    @ObservationIgnored private let releasesURL: URL
    @ObservationIgnored private let preferencesBlob: FeatureBlob
    @ObservationIgnored private let tokenStore: GitHubTokenStore
    @ObservationIgnored private let aiKeyStore: GitHubAIKeyStore
    @ObservationIgnored private let client: GitHubStarsClient
    @ObservationIgnored private let aiClient: GitHubAIClient
    @ObservationIgnored private let log = Logger(subsystem: "app.misckit.launcher", category: "github-stars")
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var userDataBlockedByCorruptFile = false
    @ObservationIgnored private var unstarRevision = 0
    @ObservationIgnored private var unstarGuards: [Int64: Date] = [:]
    @ObservationIgnored private var analysisCooldownUntil: [Int64: Date] = [:]
    @ObservationIgnored private var didAutoCheckReleases = false

    public init(cacheURL: URL = GitHubStarsStore.defaultCacheURL,
                userURL: URL = GitHubStarsStore.defaultUserURL,
                tokenStore: GitHubTokenStore,
                client: GitHubStarsClient = GitHubStarsClient(),
                legacyDefaults: UserDefaults? = nil,
                aiKeyStore: GitHubAIKeyStore = .shared,
                aiClient: GitHubAIClient = GitHubAIClient()) {
        self.cacheURL = cacheURL
        self.userURL = userURL
        self.releasesURL = cacheURL.deletingLastPathComponent().appendingPathComponent("releases.json")
        let preferencesBlob = FeatureBlob(
            fileURL: cacheURL.deletingLastPathComponent().appendingPathComponent("preferences.json"))
        if let legacyDefaults {
            preferencesBlob.migrateLegacyData(defaults: legacyDefaults, key: Self.preferencesKey)
        }
        self.preferencesBlob = preferencesBlob
        self.tokenStore = tokenStore
        self.aiKeyStore = aiKeyStore
        self.client = client
        self.aiClient = aiClient
        if let data = preferencesBlob.load(),
           let decoded = try? JSONDecoder().decode(GitHubStarsPreferences.self, from: data) {
            self.preferences = decoded.clamped()
        } else {
            self.preferences = GitHubStarsPreferences()
        }
        self.hasToken = tokenStore.token != nil
        self.hasAIKey = aiKeyStore.key != nil
        loadCache()
        loadUserData()
        loadReleasesCache()
    }

    // MARK: - 读取与持久化

    private func loadCache() {
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return }
        do {
            let data = try Data(contentsOf: cacheURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let cache = try decoder.decode(GitHubStarsCache.self, from: data)
            guard cache.format == GitHubStarsCache.formatIdentifier,
                  cache.version == GitHubStarsCache.currentVersion else {
                throw GitHubStarsError.invalidResponse
            }
            stars = cache.stars
            accountLogin = cache.accountLogin
            lastSyncedAt = cache.lastSyncedAt
            if let state = cache.syncState {
                syncState = state
            } else if let last = cache.lastSyncedAt {
                let sorted = Self.sortedByStarredAtDesc(cache.stars)
                syncState = GitHubStarsSyncState(
                    latestStarredAt: sorted.compactMap(\.starredAt).max(),
                    latestRepoIDs: Array(sorted.prefix(100).map(\.id)),
                    lastFullSyncAt: last, lastSyncAt: last)
            }
        } catch {
            let backup = backupBrokenFile(at: cacheURL)
            log.error("GitHub 星标缓存无法读取，已另存为 \(backup?.lastPathComponent ?? "nil", privacy: .public)")
        }
    }

    private func loadUserData() {
        guard FileManager.default.fileExists(atPath: userURL.path) else { return }
        do {
            let data = try Data(contentsOf: userURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(GitHubStarsUserData.self, from: data)
            userData = try decoded.validated()
        } catch {
            let backup = backupBrokenFile(at: userURL)
            log.error("GitHub 星标用户数据无法读取，已另存为 \(backup?.lastPathComponent ?? "nil", privacy: .public)")
            userDataBlockedByCorruptFile = true
        }
    }

    private func loadReleasesCache() {
        guard FileManager.default.fileExists(atPath: releasesURL.path) else { return }
        do {
            let data = try Data(contentsOf: releasesURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let cache = try decoder.decode(GitHubReleasesCache.self, from: data)
            guard cache.format == GitHubReleasesCache.formatIdentifier,
                  cache.version == GitHubReleasesCache.currentVersion else {
                throw GitHubStarsError.invalidResponse
            }
            var cleaned = cache
            cleaned.cleanup()
            releasesCache = cleaned
        } catch {
            let backup = backupBrokenFile(at: releasesURL)
            log.error("GitHub Release 缓存无法读取，已另存为 \(backup?.lastPathComponent ?? "nil", privacy: .public)")
            releasesCache = .init()
        }
    }

    private func backupBrokenFile(at url: URL) -> URL? {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).broken-\(stamp).\(url.pathExtension)")
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            return backup
        } catch {
            return nil
        }
    }

    private func persistPreferences() {
        if let data = try? JSONEncoder().encode(preferences.clamped()) {
            preferencesBlob.save(data)
        }
    }

    public func updatePreferences(_ transform: (inout GitHubStarsPreferences) -> Void) {
        var copy = preferences
        transform(&copy)
        preferences = copy.clamped()
    }

    private func persistCache(_ cache: GitHubStarsCache) throws {
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(cache)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            throw GitHubStarsError.storage(error.localizedDescription)
        }
    }

    private func persistReleasesCache(_ cache: GitHubReleasesCache) throws {
        do {
            try FileManager.default.createDirectory(at: releasesURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(cache)
            try data.write(to: releasesURL, options: .atomic)
        } catch {
            throw GitHubStarsError.storage(error.localizedDescription)
        }
    }

    // MARK: - 连接与同步

    public var lastFullSyncAt: Date? { syncState?.lastFullSyncAt }

    public func startConnect(with rawToken: String) {
        guard !isConnecting, !isSyncing else { return }
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.connect(with: rawToken)
            self.syncTask = nil
        }
    }

    public func startSync(forceFull: Bool = false) {
        guard !isSyncing, hasToken else { return }
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.sync(forceFull: forceFull)
            self.syncTask = nil
        }
    }

    public func cancelSync() {
        syncTask?.cancel()
    }

    /// 进入工作区时按设置决定是否自动同步；距上次同步不足间隔则跳过。
    public func autoSyncIfNeeded(now: Date = Date()) {
        guard hasToken, !isSyncing, preferences.autoSyncOnOpen else { return }
        if let last = lastSyncedAt {
            let hours = TimeInterval(max(preferences.syncIntervalHours, 1)) * 3600
            guard now.timeIntervalSince(last) >= hours else { return }
        }
        startSync()
    }

    public func plannedSyncMode(forceFull: Bool = false, now: Date = Date()) -> GitHubStarsSyncMode {
        if forceFull || preferences.syncMode == .full { return .full }
        if stars.isEmpty { return .full }
        if preferences.syncMode == .incremental { return .incremental }
        guard let lastFull = syncState?.lastFullSyncAt, syncState?.latestStarredAt != nil else {
            return .full
        }
        let cycle = TimeInterval(max(preferences.fullSyncIntervalDays, 1)) * 24 * 3600
        return now.timeIntervalSince(lastFull) >= cycle ? .full : .incremental
    }

    public func connect(with rawToken: String) async {
        guard !isConnecting, !isSyncing else { return }
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            syncError = .missingToken
            return
        }
        syncError = nil
        isConnecting = true
        defer { isConnecting = false }
        do {
            let login = try await client.validateToken(token)
            guard tokenStore.save(token) else {
                syncError = .keychain
                return
            }
            hasToken = true
            accountLogin = login
            await sync()
        } catch let error as GitHubStarsError {
            syncError = error == .cancelled ? .cancelled : error
        } catch is CancellationError {
            syncError = .cancelled
        } catch {
            syncError = .network(error.localizedDescription)
        }
    }

    /// 按智能/增量/全量模式同步。只有完整成功才原子替换缓存；失败或取消保留旧缓存。
    public func sync(forceFull: Bool = false, now: Date = Date()) async {
        guard !isSyncing else { return }
        guard let token = tokenStore.token else {
            hasToken = false
            syncError = .missingToken
            return
        }
        let mode = plannedSyncMode(forceFull: forceFull, now: now)
        let initialStars = stars
        let initialIDs = Set(initialStars.map(\.id))
        let revision = unstarRevision
        unstarGuards = unstarGuards.filter { $0.value > now }
        let blockedIDs = Set(unstarGuards.keys)
        isSyncing = true
        syncProgress = 0
        syncError = nil
        defer { isSyncing = false }
        do {
            var login = accountLogin
            if login?.isEmpty ?? true {
                login = try await client.validateToken(token)
            }
            let merged: [GitHubStar]
            let nextState: GitHubStarsSyncState
            if mode == .full {
                let fetched = try await client.fetchStarred(token: token) { [weak self] count in
                    await self?.updateProgress(count)
                }
                try Task.checkCancellation()
                if fetched.isEmpty, !initialStars.isEmpty {
                    throw GitHubStarsError.emptyResult
                }
                let sorted = Self.sortedByStarredAtDesc(fetched.filter { !blockedIDs.contains($0.id) })
                merged = sorted
                nextState = GitHubStarsSyncState(
                    latestStarredAt: sorted.compactMap(\.starredAt).max(),
                    latestRepoIDs: Array(sorted.prefix(100).map(\.id)),
                    lastFullSyncAt: now,
                    lastSyncAt: now)
            } else {
                let scan = try await fetchIncrementalStars(token: token,
                                                           existing: initialStars,
                                                           state: syncState)
                var byID: [Int64: GitHubStar]
                if scan.complete {
                    // 翻到了最后一页：这次扫描就是权威快照，服务端已取消的星标同步时一并移除。
                    byID = [:]
                    for item in scan.items where !blockedIDs.contains(item.id) {
                        var star = item
                        if star.starredAt == nil {
                            star.starredAt = initialStars.first(where: { $0.id == star.id })?.starredAt
                        }
                        byID[star.id] = star
                    }
                } else {
                    byID = Dictionary(uniqueKeysWithValues: initialStars.map { ($0.id, $0) })
                    for id in blockedIDs { byID.removeValue(forKey: id) }
                    for item in scan.items where !blockedIDs.contains(item.id) {
                        var star = item
                        if star.starredAt == nil { star.starredAt = byID[star.id]?.starredAt }
                        byID[star.id] = star
                    }
                }
                let sorted = Self.sortedByStarredAtDesc(Array(byID.values))
                merged = sorted
                nextState = GitHubStarsSyncState(
                    latestStarredAt: sorted.compactMap(\.starredAt).max(),
                    latestRepoIDs: Array(sorted.prefix(100).map(\.id)),
                    lastFullSyncAt: syncState?.lastFullSyncAt,
                    lastSyncAt: now)
            }
            let newIDs = Set(merged.map(\.id))
            let added = newIDs.subtracting(initialIDs).count
            let removed = initialIDs.subtracting(newIDs).count
            try Task.checkCancellation()
            guard revision == unstarRevision else { return }
            let cache = GitHubStarsCache(accountLogin: login ?? accountLogin,
                                         lastSyncedAt: now,
                                         stars: merged,
                                         syncState: nextState)
            try persistCache(cache)
            stars = merged
            accountLogin = cache.accountLogin
            lastSyncedAt = now
            syncState = nextState
            lastSyncSummary = GitHubStarsSyncSummary(mode: mode, added: added,
                                                     removed: removed, total: merged.count)
            if mode == .full {
                pruneSubscriptions(validIDs: newIDs)
            }
        } catch is CancellationError {
            syncError = hasToken ? .cancelled : nil
        } catch let error as GitHubStarsError {
            syncError = (error == .cancelled && !hasToken) ? nil : error
        } catch {
            syncError = .network(error.localizedDescription)
        }
    }

    private func fetchIncrementalStars(token: String,
                                       existing: [GitHubStar],
                                       state: GitHubStarsSyncState?) async throws -> (items: [GitHubStar], complete: Bool) {
        let existingIDs = Set(existing.map(\.id))
        let latestKnown = state?.latestStarredAt
        let latestIDs = Set(state?.latestRepoIDs ?? [])
        var scanned: [Int64: GitHubStar] = [:]
        var page = 1
        var complete = false
        while page <= 500 {
            try Task.checkCancellation()
            let result = try await client.fetchStarredPage(token: token, page: page, perPage: 100)
            if result.items.isEmpty {
                if page == 1, !existing.isEmpty {
                    throw GitHubStarsError.emptyResult
                }
                complete = true
                break
            }
            for item in result.items {
                var star = item
                if star.starredAt == nil,
                   let old = existing.first(where: { $0.id == star.id })?.starredAt {
                    star.starredAt = old
                }
                scanned[star.id] = star
            }
            updateProgress(scanned.count)
            let allKnown = result.items.allSatisfy { existingIDs.contains($0.id) }
            let oldest = result.items.compactMap(\.starredAt).min()
            let containsMarker = latestIDs.isEmpty || result.items.contains { latestIDs.contains($0.id) }
            let reachedOld = latestKnown == nil || (oldest.map { $0 <= latestKnown! } ?? false)
            if !result.hasNext || result.items.count < 100 {
                complete = true
                break
            }
            if allKnown && containsMarker && reachedOld {
                break
            }
            page += 1
        }
        return (Array(scanned.values), complete)
    }

    private func pruneSubscriptions(validIDs: Set<Int64>) {
        let kept = userData.subscribedRepoIDs.filter { validIDs.contains($0) }
        guard kept.count != userData.subscribedRepoIDs.count else { return }
        var candidate = userData
        candidate.subscribedRepoIDs = kept
        try? commitUserData(candidate)
    }

    /// 取消星标：先调用 GitHub API，成功后再移除本地记录、Release 订阅与可重建缓存。
    public func unstar(repoID: Int64) async throws {
        guard let token = tokenStore.token else { throw GitHubStarsError.missingToken }
        guard let star = stars.first(where: { $0.id == repoID }) else { return }
        guard !unstarringRepoIDs.contains(repoID) else { return }
        unstarringRepoIDs.insert(repoID)
        defer { unstarringRepoIDs.remove(repoID) }

        do {
            try await client.unstarRepository(token: token, owner: star.owner, repo: star.name)
        } catch GitHubStarsError.forbidden(_) {
            throw GitHubStarsError.forbidden(L10n.GitHubStars.unstarForbidden)
        }

        unstarRevision &+= 1
        unstarGuards[repoID] = Date().addingTimeInterval(120)

        let remaining = stars.filter { $0.id != repoID }
        let nextState = syncState.map { state in
            GitHubStarsSyncState(latestStarredAt: state.latestStarredAt,
                                 latestRepoIDs: state.latestRepoIDs.filter { $0 != repoID },
                                 lastFullSyncAt: state.lastFullSyncAt,
                                 lastSyncAt: state.lastSyncAt)
        }
        let cache = GitHubStarsCache(accountLogin: accountLogin,
                                     lastSyncedAt: lastSyncedAt,
                                     stars: remaining,
                                     syncState: nextState)
        try persistCache(cache)
        stars = remaining
        syncState = nextState

        if userData.subscribedSet.contains(repoID) {
            var candidate = userData
            candidate.subscribedRepoIDs.removeAll { $0 == repoID }
            try commitUserData(candidate)
        }

        let removedReleaseIDs = Set(releasesCache.history.filter { $0.repoID == repoID }.map(\.id))
            .union(releasesCache.latestByRepo.filter { $0.repoID == repoID }.map(\.id))
        var working = releasesCache
        working.history.removeAll { $0.repoID == repoID }
        working.latestByRepo.removeAll { $0.repoID == repoID }
        working.translations.removeAll { removedReleaseIDs.contains($0.releaseID) }
        releasesCache = working
        releasesByRepo.removeValue(forKey: repoID)
        readmeByRepo.removeValue(forKey: repoID)
        releaseCheckFailures.removeValue(forKey: repoID)
        try? persistReleasesCache(working)
    }

    private func updateProgress(_ count: Int) {
        syncProgress = count
    }

    /// 只删除 Token；仓库缓存、用户数据、Release 缓存与 AI Key 都保留。
    @discardableResult
    public func disconnect() -> Bool {
        guard tokenStore.remove() else {
            syncError = .keychain
            return false
        }
        hasToken = false
        accountLogin = nil
        syncError = nil
        syncTask?.cancel()
        syncTask = nil
        releaseTask?.cancel()
        releaseTask = nil
        analysisTask?.cancel()
        analysisTask = nil
        return true
    }

    /// 只删除可重建的仓库缓存；Token、用户标签/笔记/AI 结果与 Release 缓存保留。
    public func clearCache() throws {
        do {
            if FileManager.default.fileExists(atPath: cacheURL.path) {
                try FileManager.default.removeItem(at: cacheURL)
            }
        } catch {
            throw GitHubStarsError.storage(error.localizedDescription)
        }
        stars = []
        accountLogin = nil
        lastSyncedAt = nil
        syncState = nil
        syncError = nil
        lastSyncSummary = nil
        readmeByRepo = [:]
        releasesByRepo = [:]
    }

    /// 清空 Release 更新缓存与翻译缓存；订阅/已读偏好仍在用户数据里。
    public func clearReleaseCache() throws {
        do {
            if FileManager.default.fileExists(atPath: releasesURL.path) {
                try FileManager.default.removeItem(at: releasesURL)
            }
        } catch {
            throw GitHubStarsError.storage(error.localizedDescription)
        }
        releasesCache = .init()
        releasesByRepo = [:]
        releaseError = nil
        releaseCheckFailures = [:]
    }

    // MARK: - 用户数据：标签 / 别名 / 笔记 / 订阅 / 已读 / AI 结果

    public func metadata(for repoID: Int64) -> GitHubStarMetadata {
        userData.metadata(for: repoID)
    }

    public func tags(for repoID: Int64) -> [GitHubStarTag] {
        let ids = Set(metadata(for: repoID).tagIDs)
        return userData.tags.filter { ids.contains($0.id) }
    }

    public func tagUsageCount(_ tagID: UUID) -> Int {
        userData.metadata.reduce(0) { $0 + ($1.tagIDs.contains(tagID) ? 1 : 0) }
    }

    public func updateMetadata(repoID: Int64, alias: String, note: String) throws {
        let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = userData
        var item = candidate.metadata(for: repoID)
        let validTagIDs = Set(candidate.tags.map(\.id))
        item.tagIDs = item.tagIDs.filter { validTagIDs.contains($0) }
        item.alias = trimmedAlias
        item.note = trimmedNote
        item.updatedAt = Date()
        candidate.upsert(item)
        try commitUserData(candidate)
    }

    public func setAIResult(repoID: Int64, summary: String, tags: [String],
                            platforms: [String]) throws {
        var candidate = userData
        var item = candidate.metadata(for: repoID)
        item.aiSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        item.aiTags = Self.uniqueStrings(tags)
        item.aiPlatforms = Self.uniqueStrings(platforms.map { $0.lowercased() })
        item.analyzedAt = Date()
        item.updatedAt = Date()
        candidate.upsert(item)
        try commitUserData(candidate)
    }

    private static func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted { result.append(trimmed) }
        }
        return result
    }

    @discardableResult
    public func addTag(named raw: String, color: String? = nil,
                       symbol: String? = nil) throws -> GitHubStarTag {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw GitHubStarsUserDataError.emptyTagName }
        let folded = Self.foldedTagName(name)
        if userData.tags.contains(where: { Self.foldedTagName($0.name) == folded }) {
            throw GitHubStarsUserDataError.duplicateTagName(name)
        }
        if let color, !GitHubStarTag.allowedColors.contains(color) {
            throw GitHubStarsUserDataError.invalidTagAppearance
        }
        if let symbol, !GitHubStarTag.allowedSymbols.contains(symbol) {
            throw GitHubStarsUserDataError.invalidTagAppearance
        }
        let tag = GitHubStarTag(name: name, color: color, symbol: symbol)
        var candidate = userData
        candidate.tags.append(tag)
        try commitUserData(candidate)
        return tag
    }

    public func renameTag(id: UUID, to raw: String) throws {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw GitHubStarsUserDataError.emptyTagName }
        let folded = Self.foldedTagName(name)
        if userData.tags.contains(where: { $0.id != id && Self.foldedTagName($0.name) == folded }) {
            throw GitHubStarsUserDataError.duplicateTagName(name)
        }
        var candidate = userData
        guard let index = candidate.tags.firstIndex(where: { $0.id == id }) else {
            throw GitHubStarsUserDataError.missingTag(id)
        }
        candidate.tags[index].name = name
        try commitUserData(candidate)
    }

    public func setTagAppearance(id: UUID, color: String?, symbol: String?) throws {
        var candidate = userData
        guard let index = candidate.tags.firstIndex(where: { $0.id == id }) else {
            throw GitHubStarsUserDataError.missingTag(id)
        }
        if let color, !GitHubStarTag.allowedColors.contains(color) {
            throw GitHubStarsUserDataError.invalidTagAppearance
        }
        if let symbol, !GitHubStarTag.allowedSymbols.contains(symbol) {
            throw GitHubStarsUserDataError.invalidTagAppearance
        }
        candidate.tags[index].color = color
        candidate.tags[index].symbol = symbol
        try commitUserData(candidate)
    }

    public func moveTag(id: UUID, to newIndex: Int) throws {
        var candidate = userData
        guard let index = candidate.tags.firstIndex(where: { $0.id == id }) else {
            throw GitHubStarsUserDataError.missingTag(id)
        }
        let tag = candidate.tags.remove(at: index)
        let target = min(max(newIndex, 0), candidate.tags.count)
        candidate.tags.insert(tag, at: target)
        try commitUserData(candidate)
    }

    public func deleteTag(id: UUID) throws {
        var candidate = userData
        guard candidate.tags.contains(where: { $0.id == id }) else {
            throw GitHubStarsUserDataError.missingTag(id)
        }
        candidate.tags.removeAll { $0.id == id }
        for index in candidate.metadata.indices {
            candidate.metadata[index].tagIDs.removeAll { $0 == id }
            candidate.metadata[index].updatedAt = Date()
        }
        candidate.metadata.removeAll { $0.isEmpty }
        try commitUserData(candidate)
    }

    public func setTags(_ tagIDs: [UUID], for repoID: Int64) throws {
        let valid = Set(userData.tags.map(\.id))
        var seen = Set<UUID>()
        let ordered = userData.tags.map(\.id).filter { tagIDs.contains($0) && valid.contains($0) && seen.insert($0).inserted }
        var candidate = userData
        var item = candidate.metadata(for: repoID)
        item.tagIDs = ordered
        item.updatedAt = Date()
        candidate.upsert(item)
        try commitUserData(candidate)
    }

    public func toggleTag(_ tagID: UUID, for repoID: Int64) throws {
        guard userData.tags.contains(where: { $0.id == tagID }) else {
            throw GitHubStarsUserDataError.unknownTag(tagID)
        }
        var current = metadata(for: repoID).tagIDs
        if let index = current.firstIndex(of: tagID) {
            current.remove(at: index)
        } else {
            current.append(tagID)
        }
        try setTags(current, for: repoID)
    }

    public func addTagToRepos(tagID: UUID, repoIDs: Set<Int64>) throws {
        guard userData.tags.contains(where: { $0.id == tagID }) else {
            throw GitHubStarsUserDataError.unknownTag(tagID)
        }
        guard !repoIDs.isEmpty else { return }
        var candidate = userData
        for repoID in repoIDs {
            var item = candidate.metadata(for: repoID)
            guard !item.tagIDs.contains(tagID) else { continue }
            item.tagIDs.append(tagID)
            item.tagIDs = userData.tags.map(\.id).filter { item.tagIDs.contains($0) }
            item.updatedAt = Date()
            candidate.upsert(item)
        }
        try commitUserData(candidate)
    }

    public func removeTagFromRepos(tagID: UUID, repoIDs: Set<Int64>) throws {
        var candidate = userData
        for repoID in repoIDs {
            var item = candidate.metadata(for: repoID)
            guard item.tagIDs.contains(tagID) else { continue }
            item.tagIDs.removeAll { $0 == tagID }
            item.updatedAt = Date()
            candidate.upsert(item)
        }
        try commitUserData(candidate)
    }

    public func removeAllUserData() throws {
        userDataBlockedByCorruptFile = false
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzing = false
        analysisRunningIDs = []
        analysisFailed = [:]
        analysisCooldownUntil = [:]
        lastAIError = nil
        try commitUserData(.empty)
    }

    private func commitUserData(_ candidate: GitHubStarsUserData) throws {
        guard !userDataBlockedByCorruptFile else {
            throw GitHubStarsError.storage(L10n.GitHubStars.corruptUserData)
        }
        let checked = try candidate.validated()
        do {
            try FileManager.default.createDirectory(at: userURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(checked)
            try data.write(to: userURL, options: .atomic)
        } catch {
            throw GitHubStarsError.storage(error.localizedDescription)
        }
        userData = checked
    }

    private static func foldedTagName(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    // MARK: - Release 订阅、已读与更新

    public var subscribedRepoIDs: Set<Int64> { userData.subscribedSet }
    public var activeSubscribedStars: [GitHubStar] {
        let ids = subscribedRepoIDs
        return stars.filter { ids.contains($0.id) }
    }

    public func isSubscribed(_ repoID: Int64) -> Bool {
        subscribedRepoIDs.contains(repoID)
    }

    public func setSubscribed(_ subscribed: Bool, repoID: Int64) throws {
        try setSubscribed(subscribed, repoIDs: [repoID])
    }

    public func setSubscribed(_ subscribed: Bool, repoIDs: Set<Int64>) throws {
        guard !repoIDs.isEmpty else { return }
        var candidate = userData
        if subscribed {
            for id in repoIDs.sorted() where !candidate.subscribedRepoIDs.contains(id) {
                candidate.subscribedRepoIDs.append(id)
            }
        } else {
            candidate.subscribedRepoIDs.removeAll { repoIDs.contains($0) }
        }
        try commitUserData(candidate)
    }

    public func toggleSubscription(repoID: Int64) throws {
        try setSubscribed(!isSubscribed(repoID), repoID: repoID)
    }

    public var releases: [GitHubRelease] { releasesCache.history }

    public func latestRelease(for repoID: Int64) -> GitHubRelease? {
        releasesCache.latestRelease(for: repoID)
    }

    public func isReleaseUnread(_ release: GitHubRelease) -> Bool {
        subscribedRepoIDs.contains(release.repoID) && !userData.readReleaseSet.contains(release.id)
    }

    public var unreadReleases: [GitHubRelease] {
        let subscribed = subscribedRepoIDs
        let read = userData.readReleaseSet
        return releasesCache.history.filter { subscribed.contains($0.repoID) && !read.contains($0.id) }
    }

    public var unreadReleaseCount: Int { unreadReleases.count }

    /// 仓库列表上的 NEW 角标：已订阅且最新 Release 尚未读过。
    public func hasUnreadRelease(repoID: Int64) -> Bool {
        guard isSubscribed(repoID), let latest = latestRelease(for: repoID) else { return false }
        return !userData.readReleaseSet.contains(latest.id)
    }

    public func markReleaseRead(_ releaseID: Int64) throws {
        guard !userData.readReleaseSet.contains(releaseID) else { return }
        var candidate = userData
        candidate.readReleaseIDs.append(releaseID)
        try commitUserData(candidate)
    }

    public func markReleaseUnread(_ releaseID: Int64) throws {
        guard userData.readReleaseSet.contains(releaseID) else { return }
        var candidate = userData
        candidate.readReleaseIDs.removeAll { $0 == releaseID }
        try commitUserData(candidate)
    }

    public func markAllReleasesRead() throws {
        let subscribed = subscribedRepoIDs
        var ids = Set(releasesCache.history.filter { subscribed.contains($0.repoID) }.map(\.id))
        ids.formUnion(releasesCache.latestByRepo.filter { subscribed.contains($0.repoID) }.map(\.id))
        let missing = ids.subtracting(userData.readReleaseSet)
        guard !missing.isEmpty else { return }
        var candidate = userData
        candidate.readReleaseIDs.append(contentsOf: missing.sorted())
        try commitUserData(candidate)
    }

    public func startReleaseCheck() {
        guard !isCheckingReleases, hasToken else { return }
        releaseTask?.cancel()
        releaseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.checkReleaseUpdates()
            self.releaseTask = nil
        }
    }

    public func cancelReleaseCheck() {
        releaseTask?.cancel()
    }

    /// 每次进程只自动检查一次；只有开启自动检查、已有订阅且已连接时才发请求。
    public func autoCheckReleasesIfNeeded() {
        guard !didAutoCheckReleases, hasToken, preferences.autoCheckReleaseUpdates,
              !activeSubscribedStars.isEmpty else { return }
        didAutoCheckReleases = true
        startReleaseCheck()
    }

    public func checkReleaseUpdates(now: Date = Date()) async {
        guard !isCheckingReleases else { return }
        guard let token = tokenStore.token else {
            releaseError = .missingToken
            return
        }
        let repos = activeSubscribedStars
        releaseError = nil
        releaseCheckFailures = [:]
        releaseCheckProgress = 0
        releaseCheckTotal = repos.count
        guard !repos.isEmpty else { return }
        isCheckingReleases = true
        defer { isCheckingReleases = false }
        var working = releasesCache
        var failures: [Int64: String] = [:]
        let githubClient = self.client
        let result = await withTaskGroup(of: (Int64, Result<GitHubRelease?, GitHubStarsError>).self,
                                         returning: (Bool, [Int64: String]).self) { group in
            var iterator = repos.makeIterator()
            let limit = min(Self.releaseCheckConcurrency, max(repos.count, 1))
            for _ in 0..<limit {
                if let repo = iterator.next() {
                    group.addTask { await Self.releaseWorker(star: repo, client: githubClient, token: token) }
                }
            }
            var cancelled = false
            while let outcome = await group.next() {
                if Task.isCancelled {
                    cancelled = true
                    group.cancelAll()
                    break
                }
                releaseCheckProgress += 1
                switch outcome {
                case (let repoID, .success(let release)):
                    if let release {
                        let old = working.latestRelease(for: repoID)
                        working.latestByRepo.removeAll { $0.repoID == repoID }
                        working.latestByRepo.append(release)
                        if old?.id != release.id,
                           !working.history.contains(where: { $0.id == release.id }) {
                            working.history.append(release)
                        }
                    }
                case (let repoID, .failure(let error)):
                    if error != .cancelled {
                        failures[repoID] = L10n.GitHubStars.error(error)
                    }
                }
                if let next = iterator.next() {
                    group.addTask { await Self.releaseWorker(star: next, client: githubClient, token: token) }
                }
            }
            if cancelled { group.cancelAll() }
            return (cancelled, failures)
        }
        if Task.isCancelled || result.0 {
            releaseError = .cancelled
            return
        }
        releaseCheckFailures = result.1
        let validStarIDs = Set(stars.map(\.id))
        working.latestByRepo.removeAll { !validStarIDs.contains($0.repoID) }
        working.cleanup(now: now)
        if !result.1.isEmpty {
            let summary = result.1.keys.sorted().map { "\($0): \(result.1[$0] ?? "")" }.joined(separator: "; ")
            releaseError = .network(summary)
        }
        do {
            try persistReleasesCache(working)
            releasesCache = working
        } catch let error as GitHubStarsError {
            releaseError = error
        } catch {
            releaseError = .storage(error.localizedDescription)
        }
    }

    private nonisolated static func releaseWorker(star: GitHubStar, client: GitHubStarsClient,
                                                  token: String) async -> (Int64, Result<GitHubRelease?, GitHubStarsError>) {
        do {
            try Task.checkCancellation()
            let release = try await client.fetchLatestRelease(
                token: token, owner: star.owner, repo: star.name,
                repoID: star.id, repoFullName: star.fullName)
            try Task.checkCancellation()
            return (star.id, .success(release))
        } catch let error as GitHubStarsError {
            return (star.id, .failure(error))
        } catch is CancellationError {
            return (star.id, .failure(.cancelled))
        } catch {
            let mapped: GitHubStarsError = Task.isCancelled
                ? .cancelled : .network(error.localizedDescription)
            return (star.id, .failure(mapped))
        }
    }

    public func loadReleases(for star: GitHubStar, force: Bool = false) async throws -> [GitHubRelease] {
        if !force, let cached = releasesByRepo[star.id] { return cached }
        guard let token = tokenStore.token else { throw GitHubStarsError.missingToken }
        let items = try await client.fetchReleases(token: token, owner: star.owner, repo: star.name,
                                                   repoID: star.id, repoFullName: star.fullName,
                                                   perPage: 20, page: 1)
        releasesByRepo[star.id] = items
        return items
    }

    public func fetchReadme(for star: GitHubStar, force: Bool = false) async throws -> String? {
        if !force, let cached = readmeByRepo[star.id] {
            return cached.isEmpty ? nil : cached
        }
        guard let token = tokenStore.token else { throw GitHubStarsError.missingToken }
        let text = try await client.fetchReadme(token: token, owner: star.owner, repo: star.name)
        readmeByRepo[star.id] = text ?? ""
        return text
    }

    public func checkRateLimit() async throws -> GitHubRateLimit {
        guard let token = tokenStore.token else { throw GitHubStarsError.missingToken }
        let limit = try await client.fetchRateLimit(token: token)
        rateLimit = limit
        return limit
    }

    public func translateRelease(_ release: GitHubRelease,
                                 language: String? = nil) async throws -> String {
        guard isAIConfigured else { throw GitHubAIError.notConfigured }
        let target = language ?? (L10n.effectiveLanguage == .en ? "en" : "zh")
        if let cached = releasesCache.translation(for: release.id, language: target),
           releasesCache.isTranslationFresh(cached) {
            return cached.text
        }
        guard !translationsInProgress.contains(release.id) else { throw GitHubAIError.cancelled }
        translationsInProgress.insert(release.id)
        defer { translationsInProgress.remove(release.id) }
        let text = try await aiClient.translateRelease(
            baseURL: preferences.aiBaseURL,
            model: preferences.aiModel,
            apiKey: aiKeyStore.key,
            thinking: preferences.aiThinking,
            languageCode: target,
            content: release.body)
        guard !text.isEmpty else { throw GitHubAIError.invalidResponse }
        var cache = releasesCache
        cache.upsertTranslation(GitHubReleaseTranslation(releaseID: release.id, language: target,
                                                         text: text))
        cache.cleanup()
        do {
            try persistReleasesCache(cache)
            releasesCache = cache
        } catch let error as GitHubStarsError {
            lastAIError = .network(L10n.GitHubStars.error(error))
            throw GitHubAIError.network(L10n.GitHubStars.error(error))
        }
        return text
    }

    public func releaseTranslation(for releaseID: Int64, language: String) -> String? {
        guard let cached = releasesCache.translation(for: releaseID, language: language),
              releasesCache.isTranslationFresh(cached) else { return nil }
        return cached.text
    }

    // MARK: - AI Key / 模型 / 分析

    public var isAIConfigured: Bool {
        let baseURL = preferences.aiBaseURL
        let model = preferences.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, GitHubAIClient.isValidBaseURL(baseURL) else { return false }
        if hasAIKey { return true }
        guard let host = URL(string: baseURL)?.host else { return false }
        return GitHubAIClient.isLocalHost(host)
    }

    public var pendingAnalysisRepoIDs: [Int64] {
        stars.filter { !metadata(for: $0.id).isAnalyzed }.map(\.id)
    }

    @discardableResult
    public func saveAIKey(_ raw: String) -> Bool {
        guard aiKeyStore.save(raw) else { return false }
        hasAIKey = true
        return true
    }

    @discardableResult
    public func removeAIKey() -> Bool {
        guard aiKeyStore.remove() else { return false }
        hasAIKey = false
        return true
    }

    public func loadAIModels() async throws {
        guard GitHubAIClient.isValidBaseURL(preferences.aiBaseURL) else {
            throw GitHubAIError.invalidEndpoint
        }
        isLoadingModels = true
        defer { isLoadingModels = false }
        let models = try await aiClient.listModels(baseURL: preferences.aiBaseURL,
                                                   apiKey: aiKeyStore.key)
        availableModels = models
    }

    public func analysisCooldownRemaining(for repoID: Int64, now: Date = Date()) -> TimeInterval? {
        guard let until = analysisCooldownUntil[repoID], until > now else { return nil }
        return until.timeIntervalSince(now)
    }

    /// 单仓库分析（详情页按钮）。成功写入 AI 结果并清除失败标记；失败进入 60 秒冷却。
    public func analyze(repoID: Int64) async throws {
        guard isAIConfigured else {
            lastAIError = .notConfigured
            throw GitHubAIError.notConfigured
        }
        guard tokenStore.token != nil else {
            lastAIError = .missingToken
            throw GitHubAIError.missingToken
        }
        guard let star = stars.first(where: { $0.id == repoID }) else {
            throw GitHubAIError.invalidResponse
        }
        if let remaining = analysisCooldownRemaining(for: repoID) {
            let error = analysisFailed[repoID] ?? GitHubAIError.cooldown(Int(ceil(remaining)))
            throw error
        }
        guard !analysisRunningIDs.contains(repoID) else { throw GitHubAIError.cancelled }
        analysisRunningIDs.insert(repoID)
        defer { analysisRunningIDs.remove(repoID) }
        do {
            let outcome = await Self.analysisWorker(
                star: star, token: tokenStore.token ?? "", preferences: preferences,
                key: aiKeyStore.key, aiClient: aiClient, client: client,
                language: L10n.effectiveLanguage == .en ? "en" : "zh")
            switch outcome.result {
            case .success(let analysis):
                try setAIResult(repoID: repoID, summary: analysis.summary,
                                tags: analysis.tags, platforms: analysis.platforms)
                analysisFailed[repoID] = nil
                analysisCooldownUntil[repoID] = nil
                lastAIError = nil
            case .failure(let error):
                recordAnalysisFailure(repoID: repoID, error: error)
                throw error
            }
        } catch let error as GitHubAIError {
            if error != .cancelled { recordAnalysisFailure(repoID: repoID, error: error) }
            throw error
        } catch let error as GitHubStarsError {
            let mapped = GitHubAIError.network(L10n.GitHubStars.error(error))
            recordAnalysisFailure(repoID: repoID, error: mapped)
            throw mapped
        } catch {
            let mapped = GitHubAIError.network(error.localizedDescription)
            recordAnalysisFailure(repoID: repoID, error: mapped)
            throw mapped
        }
    }

    private func recordAnalysisFailure(repoID: Int64, error: GitHubAIError) {
        guard error != .cancelled else { return }
        analysisFailed[repoID] = error
        lastAIError = error
        analysisCooldownUntil[repoID] = Date().addingTimeInterval(Self.analysisCooldown)
    }

    /// 批量分析未分析的仓库（跳过冷却中的失败项）。
    public func startAnalyzePending() {
        let now = Date()
        let ids = pendingAnalysisRepoIDs.filter { id in
            analysisCooldownUntil[id].map { $0 <= now } ?? true
        }
        startAnalyze(repoIDs: ids)
    }

    /// 批量分析指定仓库（详情页可传单个或多个；按首选项并发 1-5）。
    public func startAnalyze(repoIDs: [Int64]) {
        guard !isAnalyzing else { return }
        guard isAIConfigured else {
            lastAIError = .notConfigured
            return
        }
        guard tokenStore.token != nil else {
            lastAIError = .missingToken
            return
        }
        let wanted = Set(repoIDs)
        let repos = stars.filter { wanted.contains($0.id) }
        guard !repos.isEmpty else { return }
        let prefs = self.preferences
        let token = tokenStore.token ?? ""
        let key = aiKeyStore.key
        let language = L10n.effectiveLanguage == .en ? "en" : "zh"
        analysisTotal = repos.count
        analysisDone = 0
        isAnalyzing = true
        lastAIError = nil
        analysisTask?.cancel()
        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runBatchAnalysis(repos, token: token, preferences: prefs,
                                        key: key, language: language)
            self.analysisTask = nil
        }
    }

    public func cancelAnalysis() {
        analysisTask?.cancel()
    }

    /// 关闭功能 / 退出时统一收口：取消同步、Release 检查与 AI 分析三路后台任务。
    /// 各任务体内的 defer 会复位 isSyncing / isCheckingReleases / isAnalyzing 等状态。
    public func cancelAllBackgroundWork() {
        syncTask?.cancel()
        syncTask = nil
        releaseTask?.cancel()
        releaseTask = nil
        analysisTask?.cancel()
        analysisTask = nil
    }

    private func runBatchAnalysis(_ repos: [GitHubStar], token: String,
                                  preferences: GitHubStarsPreferences, key: String?,
                                  language: String) async {
        let limit = min(max(preferences.aiConcurrency, 1), 5)
        let aiClient = self.aiClient
        let githubClient = self.client
        var cancelled = false
        await withTaskGroup(of: (Int64, Result<GitHubAIAnalysis, GitHubAIError>).self) { group in
            var iterator = repos.makeIterator()
            for _ in 0..<min(limit, max(repos.count, 1)) {
                if let repo = iterator.next() {
                    analysisRunningIDs.insert(repo.id)
                    group.addTask {
                        await Self.analysisWorker(star: repo, token: token, preferences: preferences,
                                                  key: key, aiClient: aiClient,
                                                  client: githubClient, language: language)
                    }
                }
            }
            while let outcome = await group.next() {
                if Task.isCancelled {
                    cancelled = true
                    group.cancelAll()
                    break
                }
                let (repoID, result) = outcome
                analysisRunningIDs.remove(repoID)
                analysisDone += 1
                switch result {
                case .success(let analysis):
                    try? setAIResult(repoID: repoID, summary: analysis.summary,
                                     tags: analysis.tags, platforms: analysis.platforms)
                    analysisFailed[repoID] = nil
                    analysisCooldownUntil[repoID] = nil
                case .failure(let error):
                    if error == .cancelled {
                        cancelled = true
                        group.cancelAll()
                    } else {
                        recordAnalysisFailure(repoID: repoID, error: error)
                    }
                }
                if cancelled { break }
                if let next = iterator.next() {
                    analysisRunningIDs.insert(next.id)
                    group.addTask {
                        await Self.analysisWorker(star: next, token: token, preferences: preferences,
                                                  key: key, aiClient: aiClient,
                                                  client: githubClient, language: language)
                    }
                }
            }
            if cancelled { group.cancelAll() }
        }
        if cancelled { lastAIError = lastAIError == .cancelled ? nil : lastAIError }
        analysisRunningIDs = []
        isAnalyzing = false
    }

    private nonisolated static func analysisWorker(
        star: GitHubStar, token: String, preferences: GitHubStarsPreferences, key: String?,
        aiClient: GitHubAIClient, client: GitHubStarsClient, language: String
    ) async -> (repoID: Int64, result: Result<GitHubAIAnalysis, GitHubAIError>) {
        do {
            try Task.checkCancellation()
            var readme: String?
            if !token.isEmpty {
                readme = try? await client.fetchReadme(token: token, owner: star.owner, repo: star.name)
            }
            try Task.checkCancellation()
            let analysis = try await aiClient.analyze(
                baseURL: preferences.aiBaseURL,
                model: preferences.aiModel,
                apiKey: key,
                customPrompt: preferences.aiCustomPromptEnabled ? preferences.aiCustomPrompt : nil,
                thinking: preferences.aiThinking,
                languageCode: language,
                repoFullName: star.fullName,
                description: star.summary,
                topics: star.topics,
                languageName: star.language,
                readme: readme)
            return (star.id, .success(analysis))
        } catch let error as GitHubAIError {
            return (star.id, .failure(error))
        } catch is CancellationError {
            return (star.id, .failure(.cancelled))
        } catch {
            let mapped: GitHubAIError = Task.isCancelled
                ? .cancelled : .network(error.localizedDescription)
            return (star.id, .failure(mapped))
        }
    }

    // MARK: - 导航请求

    public func requestOpen(repoID: Int64? = nil, search: String? = nil) {
        navigationRequest = GitHubStarsNavigationRequest(repoID: repoID, search: search)
    }

    public func consumeNavigationRequest() -> GitHubStarsNavigationRequest? {
        let request = navigationRequest
        navigationRequest = nil
        return request
    }

    // MARK: - 搜索 / 筛选 / 排序

    public func filteredStars(search: String,
                              filter: GitHubStarsFilter,
                              tagID: UUID?,
                              sort: GitHubStarsSortOrder) -> [GitHubStar] {
        var criteria = GitHubStarsFilterCriteria()
        switch filter {
        case .all: criteria.smartView = .all
        case .noted: criteria.smartView = .noted
        case .untagged: criteria.smartView = .all
        }
        let metadataByRepo = Dictionary(userData.metadata.map { ($0.repoID, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let tagNamesByID = Dictionary(uniqueKeysWithValues: userData.tags.map { ($0.id, $0.name) })
        let query = GitHubStarsSearchQuery.parse(search)
        let matched = stars.filter { star in
            let meta = metadataByRepo[star.id]
            let assigned = meta?.tagIDs.filter { tagNamesByID[$0] != nil } ?? []
            if filter == .untagged, !assigned.isEmpty { return false }
            if let tagID, !assigned.contains(tagID) { return false }
            if !matchesSmartView(star, meta: meta, view: criteria.smartView) { return false }
            return matchesPrefixQuery(star, meta: meta, assignedTags: assigned.compactMap { tagNamesByID[$0] }, query: query)
        }
        // 旧签名保持既有语义：除名称升序外，其余字段默认降序。
        return sortStars(matched, sort: sort, ascending: sort == .name)
    }

    /// 高级筛选：智能视图 + 多选语言/Topic/AI 标签/平台 + 有发布/有笔记/有别名 + 反向筛选 + 搜索前缀。
    public func filteredStars(search: String,
                              criteria: GitHubStarsFilterCriteria,
                              sort: GitHubStarsSortOrder,
                              ascending: Bool = false) -> [GitHubStar] {
        let metadataByRepo = Dictionary(userData.metadata.map { ($0.repoID, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let tagNamesByID = Dictionary(uniqueKeysWithValues: userData.tags.map { ($0.id, $0.name) })
        let query = GitHubStarsSearchQuery.parse(search)
        let subscribed = subscribedRepoIDs
        let knownReleaseIDs = Set(releasesCache.latestByRepo.map(\.repoID))
        let matched = stars.filter { star in
            let meta = metadataByRepo[star.id]
            let assigned = meta?.tagIDs.filter { tagNamesByID[$0] != nil } ?? []
            let assignedNames = assigned.compactMap { tagNamesByID[$0] }
            guard matchesSmartView(star, meta: meta, view: criteria.smartView,
                                   subscribed: subscribed) else { return false }
            guard matchesPrefixQuery(star, meta: meta, assignedTags: assignedNames, query: query) else {
                return false
            }
            var facet = true
            if !criteria.languages.isEmpty {
                let lang = star.language?.lowercased() ?? ""
                facet = facet && criteria.languages.contains { $0.lowercased() == lang }
            }
            if facet, !criteria.topics.isEmpty {
                let topics = Set(star.topics.map { $0.lowercased() })
                let wanted = Set(criteria.topics.map { $0.lowercased() })
                facet = !topics.isDisjoint(with: wanted)
            }
            if facet, !criteria.aiTags.isEmpty {
                let ai = Set((meta?.aiTags ?? []).map { $0.lowercased() })
                let wanted = Set(criteria.aiTags.map { $0.lowercased() })
                facet = !ai.isDisjoint(with: wanted)
            }
            if facet, !criteria.platforms.isEmpty {
                let aiPlatforms = Set((meta?.aiPlatforms ?? []).map { $0.lowercased() })
                let hasAny = criteria.platforms.contains { aiPlatforms.contains($0.rawValue) }
                facet = hasAny
            }
            if facet, let customTagID = criteria.customTagID {
                facet = assigned.contains(customTagID)
            }
            if facet, criteria.hasReleases {
                facet = knownReleaseIDs.contains(star.id)
            }
            if facet, criteria.hasNotes {
                facet = meta?.hasNote == true
            }
            if facet, criteria.hasAlias {
                facet = meta?.hasAlias == true
            }
            if criteria.invert, criteria.hasAnyFilter {
                return !facet
            }
            return facet
        }
        return sortStars(matched, sort: sort, ascending: ascending)
    }

    private func matchesSmartView(_ star: GitHubStar, meta: GitHubStarMetadata?,
                                  view: GitHubStarsSmartView,
                                  subscribed: Set<Int64>? = nil) -> Bool {
        switch view {
        case .all:
            return true
        case .tagged:
            return !(meta?.tagIDs.isEmpty ?? true)
        case .noted:
            return meta?.hasNote == true
        case .subscribed:
            return (subscribed ?? subscribedRepoIDs).contains(star.id)
        case .recent:
            // 参考插件口径：近 30 天；有 Star 时间用 Star 时间，否则退回更新时间。
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            let hasAnyStarredAt = stars.contains { $0.starredAt != nil }
            let timestamp = hasAnyStarredAt ? star.starredAt : (star.updatedAt ?? star.pushedAt)
            guard let timestamp else { return false }
            return timestamp >= cutoff
        }
    }

    private func matchesPrefixQuery(_ star: GitHubStar, meta: GitHubStarMetadata?,
                                    assignedTags: [String],
                                    query: GitHubStarsSearchQuery) -> Bool {
        let owner = star.owner.lowercased()
        if !query.owner.allSatisfy({ owner.contains($0) }) { return false }
        let lang = star.language?.lowercased() ?? ""
        if !query.language.allSatisfy({ lang.contains($0) }) { return false }
        let topics = star.topics.map { $0.lowercased() }
        if !query.topic.allSatisfy({ token in topics.contains { $0.contains(token) } }) { return false }
        let tagNames = assignedTags.map { $0.lowercased() }
        if !query.tag.allSatisfy({ token in tagNames.contains { $0.contains(token) } }) { return false }
        let note = (meta?.note ?? "").lowercased()
        if !query.note.allSatisfy({ note.contains($0) }) { return false }
        let alias = (meta?.alias ?? "").lowercased()
        if !query.alias.allSatisfy({ alias.contains($0) }) { return false }
        guard !query.free.isEmpty else { return true }
        let haystack = [
            star.fullName, star.name, star.owner, star.summary ?? "",
            star.homepage ?? "", star.language ?? "", star.license ?? "",
            star.topics.joined(separator: " "), meta?.alias ?? "", meta?.note ?? "",
            meta?.aiSummary ?? "", (meta?.aiTags ?? []).joined(separator: " "),
            (meta?.aiPlatforms ?? []).joined(separator: " "),
            assignedTags.joined(separator: " "), star.cloneURL,
        ].joined(separator: "\n").lowercased()
        return query.free.allSatisfy { haystack.contains($0) }
    }

    private func sortStars(_ input: [GitHubStar], sort: GitHubStarsSortOrder,
                           ascending: Bool) -> [GitHubStar] {
        input.sorted { lhs, rhs in
            switch sort {
            case .starredAt:
                return Self.compareOptionalDate(lhs.starredAt, rhs.starredAt, ascending: ascending)
                    ?? tieBreak(lhs, rhs)
            case .stars:
                if lhs.stargazersCount != rhs.stargazersCount {
                    return ascending ? lhs.stargazersCount < rhs.stargazersCount
                        : lhs.stargazersCount > rhs.stargazersCount
                }
                return tieBreak(lhs, rhs)
            case .updated:
                let l = lhs.updatedAt ?? lhs.pushedAt
                let r = rhs.updatedAt ?? rhs.pushedAt
                return Self.compareOptionalDate(l, r, ascending: ascending) ?? tieBreak(lhs, rhs)
            case .pushed:
                return Self.compareOptionalDate(lhs.pushedAt, rhs.pushedAt, ascending: ascending)
                    ?? tieBreak(lhs, rhs)
            case .name:
                let result = lhs.fullName.localizedCaseInsensitiveCompare(rhs.fullName)
                if result != .orderedSame {
                    return ascending ? result == .orderedAscending : result == .orderedDescending
                }
                return lhs.id < rhs.id
            }
        }
    }

    /// 返回 nil 表示两者都为空（走 tie-break）；空日期永远排在最后。
    private static func compareOptionalDate(_ lhs: Date?, _ rhs: Date?,
                                            ascending: Bool) -> Bool? {
        switch (lhs, rhs) {
        case let (l?, r?):
            if l == r { return nil }
            return ascending ? l < r : l > r
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return nil
        }
    }

    private static func sortedByStarredAtDesc(_ input: [GitHubStar]) -> [GitHubStar] {
        input.sorted { lhs, rhs in
            switch (lhs.starredAt, rhs.starredAt) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                return lhs.fullName.localizedCaseInsensitiveCompare(rhs.fullName) == .orderedAscending
            }
        }
    }

    private func tieBreak(_ lhs: GitHubStar, _ rhs: GitHubStar) -> Bool {
        lhs.fullName.localizedCaseInsensitiveCompare(rhs.fullName) == .orderedAscending
    }

    // MARK: - 备份合并（只增不改本地已有内容）

    public func previewMerge(_ incoming: GitHubStarsUserData) throws -> GitHubStarsMergeResult {
        try planMerge(incoming).result
    }

    @discardableResult
    public func merge(_ incoming: GitHubStarsUserData) throws -> GitHubStarsMergeResult {
        let plan = try planMerge(incoming)
        if !plan.isEmpty {
            try commitUserData(plan.candidate)
        }
        return plan.result
    }

    private func planMerge(_ incoming: GitHubStarsUserData) throws
        -> (candidate: GitHubStarsUserData, result: GitHubStarsMergeResult, isEmpty: Bool) {
        let checked = try incoming.validated()
        var candidate = userData
        var knownTagIDs = Set(candidate.tags.map(\.id))
        var knownNames = Set(candidate.tags.map { Self.foldedTagName($0.name) })
        var addedTags = 0
        for tag in checked.tags {
            guard !knownTagIDs.contains(tag.id) else { continue }
            let folded = Self.foldedTagName(tag.name)
            guard !knownNames.contains(folded) else { continue }
            candidate.tags.append(tag)
            knownTagIDs.insert(tag.id)
            knownNames.insert(folded)
            addedTags += 1
        }
        var knownRepoIDs = Set(candidate.metadata.map(\.repoID))
        var addedMetadata = 0
        for item in checked.metadata {
            guard !knownRepoIDs.contains(item.repoID) else { continue }
            let validTagIDs = item.tagIDs.filter { knownTagIDs.contains($0) }
            let merged = GitHubStarMetadata(repoID: item.repoID,
                                            alias: item.alias,
                                            note: item.note,
                                            tagIDs: validTagIDs,
                                            updatedAt: item.updatedAt,
                                            aiSummary: item.aiSummary,
                                            aiTags: item.aiTags,
                                            aiPlatforms: item.aiPlatforms,
                                            analyzedAt: item.analyzedAt)
            guard !merged.isEmpty else { continue }
            candidate.metadata.append(merged)
            knownRepoIDs.insert(item.repoID)
            addedMetadata += 1
        }
        var addedSubscriptions = 0
        var subscribed = Set(candidate.subscribedRepoIDs)
        for repoID in checked.subscribedRepoIDs where subscribed.insert(repoID).inserted {
            candidate.subscribedRepoIDs.append(repoID)
            addedSubscriptions += 1
        }
        var addedReadStates = 0
        var readIDs = Set(candidate.readReleaseIDs)
        for releaseID in checked.readReleaseIDs where readIDs.insert(releaseID).inserted {
            candidate.readReleaseIDs.append(releaseID)
            addedReadStates += 1
        }
        let result = GitHubStarsMergeResult(addedTags: addedTags,
                                            addedMetadata: addedMetadata,
                                            addedSubscriptions: addedSubscriptions,
                                            addedReadStates: addedReadStates)
        return (candidate, result, result.totalAdded == 0)
    }
}