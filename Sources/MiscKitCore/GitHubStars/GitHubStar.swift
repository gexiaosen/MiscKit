import Foundation

/// 一个 GitHub 星标仓库的本地快照。字段只取第一版会展示/筛选/排序的部分。
public struct GitHubStar: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public var fullName: String
    public var name: String
    public var owner: String
    public var summary: String?
    public var htmlURL: String
    public var cloneURL: String
    public var language: String?
    public var topics: [String]
    public var stargazersCount: Int
    public var forksCount: Int
    public var archived: Bool
    public var fork: Bool
    public var pushedAt: Date?
    public var starredAt: Date?
    public var defaultBranch: String?
    public var license: String?

    public init(id: Int64, fullName: String, name: String, owner: String, summary: String?,
                htmlURL: String, cloneURL: String, language: String?, topics: [String],
                stargazersCount: Int, forksCount: Int, archived: Bool, fork: Bool,
                pushedAt: Date?, starredAt: Date?, defaultBranch: String?, license: String?) {
        self.id = id
        self.fullName = fullName
        self.name = name
        self.owner = owner
        self.summary = summary
        self.htmlURL = htmlURL
        self.cloneURL = cloneURL
        self.language = language
        self.topics = topics
        self.stargazersCount = stargazersCount
        self.forksCount = forksCount
        self.archived = archived
        self.fork = fork
        self.pushedAt = pushedAt
        self.starredAt = starredAt
        self.defaultBranch = defaultBranch
        self.license = license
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

public struct GitHubStarTag: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// 用户自己的内容：别名、笔记、标签。GitHub 同步永远不会覆盖它。
public struct GitHubStarMetadata: Codable, Equatable, Sendable {
    public var repoID: Int64
    public var alias: String
    public var note: String
    public var tagIDs: [UUID]
    public var updatedAt: Date

    public init(repoID: Int64, alias: String = "", note: String = "",
                tagIDs: [UUID] = [], updatedAt: Date = Date()) {
        self.repoID = repoID
        self.alias = alias
        self.note = note
        self.tagIDs = tagIDs
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && tagIDs.isEmpty
    }
}

public struct GitHubStarsUserData: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.github-stars.user"
    public static let currentVersion = 1
    public static let empty = GitHubStarsUserData()

    public var format: String
    public var version: Int
    public var tags: [GitHubStarTag]
    public var metadata: [GitHubStarMetadata]

    public init(format: String = GitHubStarsUserData.formatIdentifier,
                version: Int = GitHubStarsUserData.currentVersion,
                tags: [GitHubStarTag] = [],
                metadata: [GitHubStarMetadata] = []) {
        self.format = format
        self.version = version
        self.tags = tags
        self.metadata = metadata
    }

    public var isEmpty: Bool { tags.isEmpty && metadata.isEmpty }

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

/// 远端可重建缓存；不包含用户手写内容，也不包含 Token。
public struct GitHubStarsCache: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.github-stars.cache"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var accountLogin: String?
    public var lastSyncedAt: Date?
    public var stars: [GitHubStar]

    public init(format: String = GitHubStarsCache.formatIdentifier,
                version: Int = GitHubStarsCache.currentVersion,
                accountLogin: String? = nil,
                lastSyncedAt: Date? = nil,
                stars: [GitHubStar] = []) {
        self.format = format
        self.version = version
        self.accountLogin = accountLogin
        self.lastSyncedAt = lastSyncedAt
        self.stars = stars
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
    case missingTag(UUID)
    case unknownTag(UUID)
}

public extension GitHubStarsUserData {
    /// 备份导入、落盘读取前的统一校验；标签引用必须自洽。
    func validated() throws -> GitHubStarsUserData {
        guard format == Self.formatIdentifier else { throw GitHubStarsUserDataError.invalidFormat }
        guard version == Self.currentVersion else {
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
        return self
    }
}