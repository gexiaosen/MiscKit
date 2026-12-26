import Foundation

public enum GitHubStarsSyncMode: String, Codable, CaseIterable, Sendable {
    case smart
    case incremental
    case full
}

public enum GitHubStarsViewMode: String, Codable, CaseIterable, Sendable {
    case list
    case card
}

public enum GitHubStarsSortField: String, Codable, CaseIterable, Sendable {
    case starredAt
    case stars
    case updated
    case pushed
    case name
}

/// 与参考插件对齐的可配置项。存 UserDefaults（非秘密），Token / AI Key 仍在钥匙串。
public struct GitHubStarsPreferences: Codable, Equatable, Sendable {
    public var syncMode: GitHubStarsSyncMode = .smart
    public var fullSyncIntervalDays: Int = 7
    public var autoSyncOnOpen: Bool = true
    public var syncIntervalHours: Int = 1
    public var autoCheckReleaseUpdates: Bool = true
    public var autoAnalyze: Bool = false
    /// 0 表示全部，不分页。
    public var itemsPerPage: Int = 20
    public var defaultViewMode: GitHubStarsViewMode = .list
    public var defaultSort: GitHubStarsSortOrder = .starredAt
    public var defaultSortAscending: Bool = false
    public var aiBaseURL: String = "https://api.openai.com/v1"
    public var aiModel: String = ""
    public var aiCustomPromptEnabled: Bool = false
    public var aiCustomPrompt: String = ""
    public var aiConcurrency: Int = 3
    public var aiThinking: Bool = false
    public var debugLogging: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case syncMode, fullSyncIntervalDays, autoSyncOnOpen, syncIntervalHours
        case autoCheckReleaseUpdates, autoAnalyze, itemsPerPage
        case defaultViewMode, defaultSort, defaultSortAscending
        case aiBaseURL, aiModel, aiCustomPromptEnabled, aiCustomPrompt
        case aiConcurrency, aiThinking, debugLogging
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        syncMode = try c.decodeIfPresent(GitHubStarsSyncMode.self, forKey: .syncMode) ?? .smart
        fullSyncIntervalDays = try c.decodeIfPresent(Int.self, forKey: .fullSyncIntervalDays) ?? 7
        autoSyncOnOpen = try c.decodeIfPresent(Bool.self, forKey: .autoSyncOnOpen) ?? true
        syncIntervalHours = try c.decodeIfPresent(Int.self, forKey: .syncIntervalHours) ?? 1
        autoCheckReleaseUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckReleaseUpdates) ?? true
        autoAnalyze = try c.decodeIfPresent(Bool.self, forKey: .autoAnalyze) ?? false
        itemsPerPage = try c.decodeIfPresent(Int.self, forKey: .itemsPerPage) ?? 20
        defaultViewMode = try c.decodeIfPresent(GitHubStarsViewMode.self, forKey: .defaultViewMode) ?? .list
        defaultSort = try c.decodeIfPresent(GitHubStarsSortOrder.self, forKey: .defaultSort) ?? .starredAt
        defaultSortAscending = try c.decodeIfPresent(Bool.self, forKey: .defaultSortAscending) ?? false
        aiBaseURL = try c.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? "https://api.openai.com/v1"
        aiModel = try c.decodeIfPresent(String.self, forKey: .aiModel) ?? ""
        aiCustomPromptEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiCustomPromptEnabled) ?? false
        aiCustomPrompt = try c.decodeIfPresent(String.self, forKey: .aiCustomPrompt) ?? ""
        aiConcurrency = try c.decodeIfPresent(Int.self, forKey: .aiConcurrency) ?? 3
        aiThinking = try c.decodeIfPresent(Bool.self, forKey: .aiThinking) ?? false
        debugLogging = try c.decodeIfPresent(Bool.self, forKey: .debugLogging) ?? false
    }

    public func clamped() -> GitHubStarsPreferences {
        var copy = self
        copy.fullSyncIntervalDays = min(max(copy.fullSyncIntervalDays, 1), 365)
        copy.syncIntervalHours = min(max(copy.syncIntervalHours, 1), 24 * 30)
        copy.itemsPerPage = [0, 20, 50, 100].contains(copy.itemsPerPage) ? copy.itemsPerPage : 20
        copy.aiConcurrency = min(max(copy.aiConcurrency, 1), 5)
        copy.aiBaseURL = copy.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.aiModel = copy.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.aiCustomPrompt = String(copy.aiCustomPrompt.prefix(4000))
        return copy
    }
}

/// 搜索筛选条件（与参考插件的智能视图 + 语言/Topic/AI 标签/平台/有笔记/有别名/有发布/反向筛选对齐）。
public struct GitHubStarsFilterCriteria: Equatable, Sendable {
    public var smartView: GitHubStarsSmartView = .all
    public var languages: Set<String> = []
    public var topics: Set<String> = []
    public var aiTags: Set<String> = []
    public var platforms: Set<GitHubReleasePlatform> = []
    public var customTagID: UUID?
    public var hasReleases: Bool = false
    public var hasNotes: Bool = false
    public var hasAlias: Bool = false
    public var invert: Bool = false

    public init() {}

    public var activeCount: Int {
        languages.count + topics.count + aiTags.count + platforms.count
            + (customTagID == nil ? 0 : 1) + (hasReleases ? 1 : 0)
            + (hasNotes ? 1 : 0) + (hasAlias ? 1 : 0)
    }

    public var hasAnyFilter: Bool { activeCount > 0 }
}

public enum GitHubStarsSmartView: String, CaseIterable, Sendable {
    case all
    case tagged
    case noted
    case subscribed
    case recent
}

/// 参考插件的搜索前缀：`owner:` `lang:` `topic:` `tag:` `note:` `alias:`，其余词按全文 AND。
public struct GitHubStarsSearchQuery: Equatable, Sendable {
    public var owner: [String] = []
    public var language: [String] = []
    public var topic: [String] = []
    public var tag: [String] = []
    public var note: [String] = []
    public var alias: [String] = []
    public var free: [String] = []

    public var isEmpty: Bool {
        owner.isEmpty && language.isEmpty && topic.isEmpty && tag.isEmpty
            && note.isEmpty && alias.isEmpty && free.isEmpty
    }

    public static func parse(_ raw: String) -> GitHubStarsSearchQuery {
        var query = GitHubStarsSearchQuery()
        let tokens = raw.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        for token in tokens {
            guard let colon = token.firstIndex(of: ":") else {
                query.free.append(token)
                continue
            }
            let key = String(token[..<colon])
            let value = String(token[token.index(after: colon)...])
            guard !value.isEmpty else {
                query.free.append(token)
                continue
            }
            switch key {
            case "owner": query.owner.append(value)
            case "lang", "language": query.language.append(value)
            case "topic": query.topic.append(value)
            case "tag": query.tag.append(value)
            case "note": query.note.append(value)
            case "alias": query.alias.append(value)
            default: query.free.append(token)
            }
        }
        return query
    }
}