import Foundation

/// 一个 GitHub 星标仓库的本地快照。字段只取展示/筛选/排序会用到的部分。
public struct GitHubStar: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public var fullName: String
    public var name: String
    public var owner: String
    public var summary: String?
    public var homepage: String?
    public var htmlURL: String
    public var cloneURL: String
    public var language: String?
    public var topics: [String]
    public var stargazersCount: Int
    public var forksCount: Int
    public var archived: Bool
    public var fork: Bool
    public var createdAt: Date?
    public var updatedAt: Date?
    public var pushedAt: Date?
    public var starredAt: Date?
    public var defaultBranch: String?
    public var license: String?
    public var ownerAvatarURL: String?

    public init(id: Int64, fullName: String, name: String, owner: String, summary: String?,
                homepage: String? = nil, htmlURL: String, cloneURL: String, language: String?,
                topics: [String], stargazersCount: Int, forksCount: Int, archived: Bool,
                fork: Bool, createdAt: Date? = nil, updatedAt: Date? = nil,
                pushedAt: Date?, starredAt: Date?, defaultBranch: String?, license: String?,
                ownerAvatarURL: String? = nil) {
        self.id = id
        self.fullName = fullName
        self.name = name
        self.owner = owner
        self.summary = summary
        self.homepage = homepage
        self.htmlURL = htmlURL
        self.cloneURL = cloneURL
        self.language = language
        self.topics = topics
        self.stargazersCount = stargazersCount
        self.forksCount = forksCount
        self.archived = archived
        self.fork = fork
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pushedAt = pushedAt
        self.starredAt = starredAt
        self.defaultBranch = defaultBranch
        self.license = license
        self.ownerAvatarURL = ownerAvatarURL
    }

    public var releasesURL: String {
        htmlURL.hasSuffix("/") ? htmlURL + "releases" : htmlURL + "/releases"
    }

    public var releasesPageURL: URL? {
        URL(string: releasesURL)
    }

    public var repositoryPageURL: URL? {
        URL(string: htmlURL)
    }
}

/// 自定义标签。颜色与图标都用受控枚举的 rawValue 保存，避免任意字符串落盘后 UI 失效。
public struct GitHubStarTag: Codable, Equatable, Identifiable, Sendable {
    /// 受控外观枚举：与界面色板/图标表保持一致。
    public static let allowedColors: Set<String> = [
        "graphite", "blue", "indigo", "teal", "cyan", "green", "amber", "violet", "pink",
    ]
    public static let allowedSymbols: Set<String> = [
        "star", "bookmark", "tag", "folder", "bolt", "flag", "heart", "book",
        "wrench", "terminal", "cloud", "box", "sparkles", "cube", "tray",
    ]

    public var hasValidAppearance: Bool {
        (color == nil || Self.allowedColors.contains(color ?? ""))
            && (symbol == nil || Self.allowedSymbols.contains(symbol ?? ""))
    }

    public let id: UUID
    public var name: String
    public var color: String?
    public var symbol: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, color: String? = nil,
                symbol: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.color = color
        self.symbol = symbol
        self.createdAt = createdAt
    }
}

/// 用户自己的内容：别名、笔记、自定义标签、AI 分析结果。GitHub 同步永远不会覆盖它。
public struct GitHubStarMetadata: Codable, Equatable, Sendable {
    public var repoID: Int64
    public var alias: String
    public var note: String
    public var tagIDs: [UUID]
    public var updatedAt: Date
    public var aiSummary: String
    public var aiTags: [String]
    public var aiPlatforms: [String]
    public var analyzedAt: Date?

    public init(repoID: Int64, alias: String = "", note: String = "",
                tagIDs: [UUID] = [], updatedAt: Date = Date(),
                aiSummary: String = "", aiTags: [String] = [],
                aiPlatforms: [String] = [], analyzedAt: Date? = nil) {
        self.repoID = repoID
        self.alias = alias
        self.note = note
        self.tagIDs = tagIDs
        self.updatedAt = updatedAt
        self.aiSummary = aiSummary
        self.aiTags = aiTags
        self.aiPlatforms = aiPlatforms
        self.analyzedAt = analyzedAt
    }

    private enum CodingKeys: String, CodingKey {
        case repoID, alias, note, tagIDs, updatedAt
        case aiSummary, aiTags, aiPlatforms, analyzedAt
    }

    /// 兼容 v1：旧 user.json 没有 AI 字段，缺省为空。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        repoID = try container.decode(Int64.self, forKey: .repoID)
        alias = try container.decodeIfPresent(String.self, forKey: .alias) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        tagIDs = try container.decodeIfPresent([UUID].self, forKey: .tagIDs) ?? []
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        aiSummary = try container.decodeIfPresent(String.self, forKey: .aiSummary) ?? ""
        aiTags = try container.decodeIfPresent([String].self, forKey: .aiTags) ?? []
        aiPlatforms = try container.decodeIfPresent([String].self, forKey: .aiPlatforms) ?? []
        analyzedAt = try container.decodeIfPresent(Date.self, forKey: .analyzedAt)
    }

    public var isEmpty: Bool {
        alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && tagIDs.isEmpty
            && aiSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && aiTags.isEmpty && aiPlatforms.isEmpty && analyzedAt == nil
    }

    public var hasNote: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAlias: Bool {
        !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isAnalyzed: Bool {
        analyzedAt != nil && !aiSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct GitHubStarsUserData: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.github-stars.user"
    public static let currentVersion = 2
    public static let empty = GitHubStarsUserData()

    public var format: String
    public var version: Int
    public var tags: [GitHubStarTag]
    public var metadata: [GitHubStarMetadata]
    /// 订阅 Release 更新的仓库 ID。
    public var subscribedRepoIDs: [Int64]
    /// 已读 Release ID；未读 = 订阅仓库的更新里不在此集合的条目。
    public var readReleaseIDs: [Int64]

    public init(format: String = GitHubStarsUserData.formatIdentifier,
                version: Int = GitHubStarsUserData.currentVersion,
                tags: [GitHubStarTag] = [],
                metadata: [GitHubStarMetadata] = [],
                subscribedRepoIDs: [Int64] = [],
                readReleaseIDs: [Int64] = []) {
        self.format = format
        self.version = version
        self.tags = tags
        self.metadata = metadata
        self.subscribedRepoIDs = subscribedRepoIDs
        self.readReleaseIDs = readReleaseIDs
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, tags, metadata, subscribedRepoIDs, readReleaseIDs
    }

    /// 兼容 v1：旧备份/user.json 没有订阅与已读字段，缺省为空。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        tags = try container.decodeIfPresent([GitHubStarTag].self, forKey: .tags) ?? []
        metadata = try container.decodeIfPresent([GitHubStarMetadata].self, forKey: .metadata) ?? []
        subscribedRepoIDs = try container.decodeIfPresent([Int64].self, forKey: .subscribedRepoIDs) ?? []
        readReleaseIDs = try container.decodeIfPresent([Int64].self, forKey: .readReleaseIDs) ?? []
    }

    public var isEmpty: Bool {
        tags.isEmpty && metadata.isEmpty && subscribedRepoIDs.isEmpty && readReleaseIDs.isEmpty
    }

    public var subscribedSet: Set<Int64> { Set(subscribedRepoIDs) }
    public var readReleaseSet: Set<Int64> { Set(readReleaseIDs) }

    public func metadata(for repoID: Int64) -> GitHubStarMetadata {
        metadata.first { $0.repoID == repoID } ?? GitHubStarMetadata(repoID: repoID)
    }

    public mutating func upsert(_ value: GitHubStarMetadata) {
        if let index = metadata.firstIndex(where: { $0.repoID == value.repoID }) {
            if value.isEmpty {
                metadata.remove(at: index)
            } else {
                metadata[index] = value
            }
        } else if !value.isEmpty {
            metadata.append(value)
        }
    }
}

/// 增量同步的锚点：最近一次 Star 的时间、首批最新仓库 ID 与上次全量时间。
public struct GitHubStarsSyncState: Codable, Equatable, Sendable {
    public var latestStarredAt: Date?
    public var latestRepoIDs: [Int64]
    public var lastFullSyncAt: Date?
    public var lastSyncAt: Date?

    public init(latestStarredAt: Date? = nil, latestRepoIDs: [Int64] = [],
                lastFullSyncAt: Date? = nil, lastSyncAt: Date? = nil) {
        self.latestStarredAt = latestStarredAt
        self.latestRepoIDs = latestRepoIDs
        self.lastFullSyncAt = lastFullSyncAt
        self.lastSyncAt = lastSyncAt
    }
}

/// 远端可重建缓存；不包含用户手写内容，也不包含 Token。
public struct GitHubStarsCache: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.github-stars.cache"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var accountLogin: String?
    public var lastSyncedAt: Date?
    public var stars: [GitHubStar]
    public var syncState: GitHubStarsSyncState?

    public init(format: String = GitHubStarsCache.formatIdentifier,
                version: Int = GitHubStarsCache.currentVersion,
                accountLogin: String? = nil,
                lastSyncedAt: Date? = nil,
                stars: [GitHubStar] = [],
                syncState: GitHubStarsSyncState? = nil) {
        self.format = format
        self.version = version
        self.accountLogin = accountLogin
        self.lastSyncedAt = lastSyncedAt
        self.stars = stars
        self.syncState = syncState
    }
}

/// 用户数据不符合约束时抛出的错误（备份校验与编辑都会用）。
public enum GitHubStarsUserDataError: Error, Equatable, Sendable {
    case invalidFormat
    case unsupportedVersion(Int)
    case emptyTagName
    case duplicateTagName(String)
    case duplicateTagID
    case duplicateRepoMetadata(Int64)
    case duplicateSubscription(Int64)
    case duplicateReadRelease(Int64)
    case missingTag(UUID)
    case unknownTag(UUID)
    case invalidTagAppearance
}

public extension GitHubStarsUserData {
    /// 备份导入、落盘读取前的统一校验；标签、订阅与已读 ID 必须自洽。
    /// 接受 v1/v2 输入并统一升级到当前版本，保证旧 user.json 与旧备份继续可用。
    func validated() throws -> GitHubStarsUserData {
        guard format == Self.formatIdentifier else { throw GitHubStarsUserDataError.invalidFormat }
        guard (1...Self.currentVersion).contains(version) else {
            throw GitHubStarsUserDataError.unsupportedVersion(version)
        }
        var ids = Set<UUID>()
        var names = Set<String>()
        for tag in tags {
            let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw GitHubStarsUserDataError.emptyTagName }
            guard ids.insert(tag.id).inserted else { throw GitHubStarsUserDataError.duplicateTagID }
            let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard names.insert(folded).inserted else {
                throw GitHubStarsUserDataError.duplicateTagName(name)
            }
            guard tag.hasValidAppearance else {
                throw GitHubStarsUserDataError.invalidTagAppearance
            }
        }
        var repoIDs = Set<Int64>()
        for item in metadata {
            guard repoIDs.insert(item.repoID).inserted else {
                throw GitHubStarsUserDataError.duplicateRepoMetadata(item.repoID)
            }
            for tagID in item.tagIDs where !ids.contains(tagID) {
                throw GitHubStarsUserDataError.unknownTag(tagID)
            }
        }
        var subscribed = Set<Int64>()
        for repoID in subscribedRepoIDs {
            guard subscribed.insert(repoID).inserted else {
                throw GitHubStarsUserDataError.duplicateSubscription(repoID)
            }
        }
        var readIDs = Set<Int64>()
        for releaseID in readReleaseIDs {
            guard readIDs.insert(releaseID).inserted else {
                throw GitHubStarsUserDataError.duplicateReadRelease(releaseID)
            }
        }
        var normalized = self
        normalized.version = Self.currentVersion
        return normalized
    }
}