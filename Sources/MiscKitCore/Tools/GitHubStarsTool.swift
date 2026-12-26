import Foundation

/// GitHub 星标仓库管理：关键词进入独立工作区；联网只在用户点击同步时发生。
@MainActor
public struct GitHubStarsTool: Tool {
    public init() {}

    public let id = ToolID.githubStars
    public var title: String { L10n.Tools.GitHubStars.title }
    public let symbol = "star"
    public let capabilities: Set<Capability> = [.network, .keychain]
    public static var openQuery: String { L10n.effectiveLanguage == .en ? "github" : "github" }

    public static let keywords: Set<String> = ["github", "star", "stars", "星标", "星标仓库", "xingbiao"]

    public var entries: [String] { [title] }

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "githubStars", title: title,
                              kind: .keyword(["github", "star", "stars", "星标", "星标仓库", "xingbiao"])),
        ]
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        [ToolResult(toolID: id,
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
}