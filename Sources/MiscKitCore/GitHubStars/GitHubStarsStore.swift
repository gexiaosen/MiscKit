import Foundation
import Observation
import os

public enum GitHubStarsFilter: String, CaseIterable, Sendable {
    case all
    case untagged
    case noted
}

public enum GitHubStarsSortOrder: String, CaseIterable, Sendable {
    case starredAt
    case stars
    case pushed
    case name
}

public struct GitHubStarsMergeResult: Equatable, Sendable {
    public let addedTags: Int
    public let addedMetadata: Int

    public init(addedTags: Int = 0, addedMetadata: Int = 0) {
        self.addedTags = addedTags
        self.addedMetadata = addedMetadata
    }

    public var totalAdded: Int { addedTags + addedMetadata }
}

/// GitHub 星标仓库的本地真相：
/// - `cache.json`：远端可重建的仓库快照；
/// - `user.json`：用户手写的标签、别名、笔记，独立落盘、独立备份；
/// - Token 只在钥匙串，不在这两个文件里，也不会出现在任何错误文案。
@MainActor
@Observable
public final class GitHubStarsStore {
    public static let shared = GitHubStarsStore(
        cacheURL: defaultCacheURL,
        userURL: defaultUserURL,
        tokenStore: .shared
    )

    public static var defaultDirectory: URL {
        AppStoragePaths.subdirectory("GitHubStars")
    }

    public static var defaultCacheURL: URL {
        defaultDirectory.appendingPathComponent("cache.json")
    }

    public static var defaultUserURL: URL {
        defaultDirectory.appendingPathComponent("user.json")
    }

    public private(set) var stars: [GitHubStar] = []
    public private(set) var accountLogin: String?
    public private(set) var lastSyncedAt: Date?
    public private(set) var userData: GitHubStarsUserData = .empty
    public private(set) var hasToken = false
    public private(set) var isConnecting = false
    public private(set) var isSyncing = false
    public private(set) var syncProgress = 0
    public var syncError: GitHubStarsError?

    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let userURL: URL
    @ObservationIgnored private let tokenStore: GitHubTokenStore
    @ObservationIgnored private let client: GitHubStarsClient
    @ObservationIgnored private let log = Logger(subsystem: "app.misckit.launcher", category: "github-stars")
    @ObservationIgnored private var syncTask: Task<Void, Never>?

    public init(cacheURL: URL = GitHubStarsStore.defaultCacheURL,
                userURL: URL = GitHubStarsStore.defaultUserURL,
                tokenStore: GitHubTokenStore,
                client: GitHubStarsClient = GitHubStarsClient()) {
        self.cacheURL = cacheURL
        self.userURL = userURL
        self.tokenStore = tokenStore
        self.client = client
        self.hasToken = tokenStore.token != nil
        loadCache()
        loadUserData()
    }

    // MARK: - 读取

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
            // 不能把读不出来的文件当成空数据继续覆盖：下次保存应该报错让用户先处理备份。
            userDataBlockedByCorruptFile = true
        }
    }

    @ObservationIgnored private var userDataBlockedByCorruptFile = false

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

    // MARK: - 连接与同步

    /// UI 发起连接；任务由 store 持有，面板收起后仍能完成同步。
    public func startConnect(with rawToken: String) {
        guard !isConnecting, !isSyncing else { return }
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.connect(with: rawToken)
            self.syncTask = nil
        }
    }

    /// UI 发起同步；`sync()` 本身仍可直接 await（单测用）。
    public func startSync() {
        guard !isSyncing, hasToken else { return }
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.sync()
            self.syncTask = nil
        }
    }

    public func cancelSync() {
        syncTask?.cancel()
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

    /// 只有完整成功才原子替换缓存；失败或取消保留旧缓存。
    public func sync() async {
        guard !isSyncing else { return }
        guard let token = tokenStore.token else {
            hasToken = false
            syncError = .missingToken
            return
        }
        isSyncing = true
        syncProgress = 0
        syncError = nil
        defer { isSyncing = false }
        do {
            var login = accountLogin
            if login?.isEmpty ?? true {
                login = try await client.validateToken(token)
            }
            let fetched = try await client.fetchStarred(token: token) { [weak self] count in
                await self?.updateProgress(count)
            }
            try Task.checkCancellation()
            let cache = GitHubStarsCache(accountLogin: login ?? accountLogin,
                                         lastSyncedAt: Date(),
                                         stars: fetched)
            try persistCache(cache)
            stars = fetched
            accountLogin = cache.accountLogin
            lastSyncedAt = cache.lastSyncedAt
        } catch is CancellationError {
            syncError = hasToken ? .cancelled : nil
        } catch let error as GitHubStarsError {
            syncError = (error == .cancelled && !hasToken) ? nil : error
        } catch {
            syncError = .network(error.localizedDescription)
        }
    }

    private func updateProgress(_ count: Int) {
        syncProgress = count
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

    /// 只删除 Token；仓库缓存、标签、别名和笔记都保留。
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
        return true
    }

    /// 只删除可重建的仓库缓存；Token 和用户标签/笔记保留。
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
        syncError = nil
    }

    // MARK: - 用户数据：标签 / 别名 / 笔记

    public func metadata(for repoID: Int64) -> GitHubStarMetadata {
        userData.metadata(for: repoID)
    }

    public func tags(for repoID: Int64) -> [GitHubStarTag] {
        let ids = Set(metadata(for: repoID).tagIDs)
        return userData.tags.filter { ids.contains($0.id) }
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

    @discardableResult
    public func addTag(named raw: String) throws -> GitHubStarTag {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw GitHubStarsUserDataError.emptyTagName }
        let folded = Self.foldedTagName(name)
        if userData.tags.contains(where: { Self.foldedTagName($0.name) == folded }) {
            throw GitHubStarsUserDataError.duplicateTagName(name)
        }
        let tag = GitHubStarTag(name: name)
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

    public func removeAllUserData() throws {
        userDataBlockedByCorruptFile = false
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

    // MARK: - 搜索 / 筛选 / 排序

    public func filteredStars(search: String,
                              filter: GitHubStarsFilter,
                              tagID: UUID?,
                              sort: GitHubStarsSortOrder) -> [GitHubStar] {
        let tokens = search.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        let metadataByRepo = Dictionary(userData.metadata.map { ($0.repoID, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let tagNamesByID = Dictionary(uniqueKeysWithValues: userData.tags.map { ($0.id, $0.name) })

        let matched = stars.filter { star in
            let meta = metadataByRepo[star.id]
            let assigned = meta?.tagIDs.filter { tagNamesByID[$0] != nil } ?? []
            switch filter {
            case .all: break
            case .untagged:
                if !assigned.isEmpty { return false }
            case .noted:
                guard let note = meta?.note,
                      !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            }
            if let tagID, !assigned.contains(tagID) { return false }
            guard !tokens.isEmpty else { return true }
            var haystack = [
                star.fullName, star.name, star.owner, star.summary ?? "",
                star.language ?? "", star.license ?? "", star.topics.joined(separator: " "),
                meta?.alias ?? "", meta?.note ?? "",
                assigned.compactMap { tagNamesByID[$0] }.joined(separator: " "),
            ].joined(separator: "\n").lowercased()
            haystack += "\n" + star.cloneURL.lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }

        return matched.sorted { lhs, rhs in
            switch sort {
            case .starredAt:
                switch (lhs.starredAt, rhs.starredAt) {
                case let (l?, r?):
                    if l != r { return l > r }
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
                return tieBreak(lhs, rhs)
            case .stars:
                if lhs.stargazersCount != rhs.stargazersCount {
                    return lhs.stargazersCount > rhs.stargazersCount
                }
                return tieBreak(lhs, rhs)
            case .pushed:
                switch (lhs.pushedAt, rhs.pushedAt) {
                case let (l?, r?):
                    if l != r { return l > r }
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
                return tieBreak(lhs, rhs)
            case .name:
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

    private func planMerge(_ incoming: GitHubStarsUserData) throws -> (candidate: GitHubStarsUserData, result: GitHubStarsMergeResult, isEmpty: Bool) {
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
                                            updatedAt: item.updatedAt)
            guard !merged.isEmpty else { continue }
            candidate.metadata.append(merged)
            knownRepoIDs.insert(item.repoID)
            addedMetadata += 1
        }
        let result = GitHubStarsMergeResult(addedTags: addedTags, addedMetadata: addedMetadata)
        return (candidate, result, result.totalAdded == 0)
    }
}