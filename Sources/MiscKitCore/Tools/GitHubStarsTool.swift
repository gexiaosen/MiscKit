import Foundation

/// GitHub 星标仓库管理：
/// - 关键词进入工作区（`github` / `gh` / `星标` / `github stars` 等）；
/// - `owner/repo` 若在本地星标缓存里则直达该仓库；
/// - 关键词后跟查询词时直接给出本地匹配的仓库，零结果时提供带搜索词进入工作区的入口。
/// 联网只在用户操作或开启自动同步时发生；这里只读本地缓存与本地用户数据。
@MainActor
public struct GitHubStarsTool: Tool {
    private let store: GitHubStarsStore
    private let keywordStore: FeatureKeywordStore

    public init(store: GitHubStarsStore = .shared, keywordStore: FeatureKeywordStore = .shared) {
        self.store = store
        self.keywordStore = keywordStore
    }

    public let id = ToolID.githubStars
    public var title: String { L10n.Tools.GitHubStars.title }
    public let symbol = "star"
    public let capabilities: Set<Capability> = [.network, .keychain]
    public static var openQuery: String { L10n.effectiveLanguage == .en ? "github" : "github" }

    public var entries: [String] { [title] }

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "githubStars", title: title,
                              kind: .keyword(keywordStore.effectiveKeywords(for: id))),
            TriggerDescriptor(code: "githubStars.repo", title: L10n.Tools.GitHubStars.directLabel,
                              kind: .regex(pattern: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#,
                                           label: L10n.Tools.GitHubStars.directLabel)),
        ]
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        let raw = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return [] }

        // owner/repo 直达本地已缓存仓库；不在本地缓存里则不占启动器结果位。
        if Self.isRepoSlug(raw) {
            guard let star = store.stars.first(where: {
                $0.fullName.caseInsensitiveCompare(raw) == .orderedSame
            }) else { return [] }
            return [repoRow(star, score: 100, highlight: raw)]
        }

        guard let argument = ToolQuery.strip(keywordStore.effectiveKeywordSet(for: id), from: raw) else {
            return []
        }
        let query = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return [ToolResult(toolID: id,
                               title: L10n.Tools.GitHubStars.titleRow,
                               subtitle: L10n.Tools.GitHubStars.subtitle,
                               symbol: symbol,
                               score: hit.score,
                               action: .openTool(id),
                               source: title,
                               highlight: "",
                               sortPriority: 5,
                               key: "githubStars:open")]
        }

        let matched = localMatches(query)
        if matched.isEmpty {
            return [ToolResult(toolID: id,
                               title: L10n.Tools.GitHubStars.searchAction(query),
                               subtitle: L10n.Tools.GitHubStars.subtitle,
                               symbol: symbol,
                               score: hit.score,
                               action: .openGitHubStars(repoID: nil, search: query),
                               source: title,
                               highlight: "",
                               sortPriority: 5,
                               key: "githubStars:search")]
        }
        var rows = matched.prefix(8).enumerated().map { offset, star in
            repoRow(star, score: max(hit.score - offset, 1), highlight: "")
        }
        rows.append(ToolResult(toolID: id,
                               title: L10n.Tools.GitHubStars.searchViewAll(matched.count),
                               subtitle: L10n.Tools.GitHubStars.subtitle,
                               symbol: symbol,
                               score: max(hit.score - 8, 1),
                               action: .openGitHubStars(repoID: nil, search: query),
                               source: title,
                               highlight: "",
                               sortPriority: 5,
                               key: "githubStars:searchAll"))
        return rows
    }

    private func repoRow(_ star: GitHubStar, score: Int, highlight: String) -> ToolResult {
        let meta = store.metadata(for: star.id)
        let subtitle: String
        if meta.hasNote {
            subtitle = meta.note
        } else if let summary = star.summary, !summary.isEmpty {
            subtitle = summary
        } else {
            let language = star.language ?? ""
            let stars = "★ \(star.stargazersCount)"
            subtitle = language.isEmpty ? stars : "\(language) · \(stars)"
        }
        return ToolResult(toolID: id,
                          title: star.fullName,
                          subtitle: subtitle,
                          symbol: symbol,
                          score: score,
                          action: .openGitHubStars(repoID: star.id, search: nil),
                          source: title,
                          highlight: highlight,
                          sortPriority: 5,
                          key: "githubStars:repo:\(star.id)")
    }

    private func localMatches(_ query: String) -> [GitHubStar] {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }
        let parsed = GitHubStarsSearchQuery.parse(query)
        let hasPrefix = !(parsed.owner.isEmpty && parsed.language.isEmpty && parsed.topic.isEmpty
            && parsed.tag.isEmpty && parsed.note.isEmpty && parsed.alias.isEmpty)
        if hasPrefix {
            return store.filteredStars(search: query,
                                       criteria: GitHubStarsFilterCriteria(),
                                       sort: store.preferences.defaultSort,
                                       ascending: store.preferences.defaultSortAscending)
        }
        return store.stars.filter { star in
            let meta = store.metadata(for: star.id)
            let haystack = [
                star.fullName, star.summary ?? "", star.language ?? "",
                star.topics.joined(separator: " "), meta.alias, meta.note,
                meta.aiSummary, meta.aiTags.joined(separator: " "),
            ].joined(separator: "\n").lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    private static func isRepoSlug(_ raw: String) -> Bool {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        return parts.allSatisfy { part in
            part.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }
}