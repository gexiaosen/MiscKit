import Foundation

/// JSON 工具入口：敲 `json` 进工作区，或直接粘贴一段 `{...}` / `[...]`。
@MainActor
public struct JSONTool: Tool {
    private let keywordStore: FeatureKeywordStore

    public init(keywordStore: FeatureKeywordStore = .shared) {
        self.keywordStore = keywordStore
    }

    public let id = ToolID.json
    public var title: String { L10n.Tools.JSON.title }
    public let symbol = "curlybraces"
    public let capabilities: Set<Capability> = []
    public var entries: [String] { [L10n.Tools.JSON.rowSubtitle] }

    /// 整段看起来是 JSON 对象/数组：允许首尾空白，正文以 `{` 或 `[` 开头、`}` 或 `]` 结尾。
    public static let payloadPattern = #"^\s*[\{\[][\s\S]*[\}\]]\s*$"#

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "json", title: L10n.Tools.JSON.trigger,
                              kind: .keyword(keywordStore.effectiveKeywords(for: id))),
            TriggerDescriptor(code: "json-payload", title: L10n.Tools.JSON.detected,
                              kind: .regex(pattern: Self.payloadPattern, label: L10n.Tools.JSON.detected)),
        ]
    }

    /// 从启动器输入里取 JSON 正文：`json {...}` → `{...}`；直接粘贴的 JSON 原样返回。
    public static func payload(from query: String, keywordStore: FeatureKeywordStore = .shared) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let rest = ToolQuery.strip(keywordStore.effectiveKeywordSet(for: .json), from: trimmed) {
            return rest
        }
        return trimmed
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        let raw = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return [] }
        let isKeyword = ToolQuery.strip(keywordStore.effectiveKeywordSet(for: id), from: raw) != nil
        if isKeyword {
            return [ToolResult(toolID: id,
                               title: L10n.Tools.JSON.titleRow,
                               subtitle: L10n.Tools.JSON.rowSubtitle,
                               symbol: symbol,
                               score: hit.score,
                               action: .openTool(id),
                               source: title,
                               highlight: "",
                               sortPriority: 6,
                               key: "json:open")]
        }
        guard raw.hasPrefix("{") || raw.hasPrefix("[") else { return [] }
        return [ToolResult(toolID: id,
                           title: L10n.Tools.JSON.titleRow,
                           subtitle: L10n.Tools.JSON.detected,
                           symbol: symbol,
                           score: hit.score + 20,
                           action: .openTool(id),
                           source: title,
                           highlight: "",
                           sortPriority: 6,
                           key: "json:open")]
    }
}