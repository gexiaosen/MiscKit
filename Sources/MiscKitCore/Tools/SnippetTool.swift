import Foundation

/// 文本片段工具：敲关键词直接复制展开后的内容；敲 `片段`/`snippet` 列出所有片段。
@MainActor
public struct SnippetTool: Tool {
    private let store: SnippetStore

    public init(store: SnippetStore = .shared) {
        self.store = store
    }

    public let id = ToolID.snippet
    public var title: String { L10n.Tools.Snippet.title }
    public let symbol = "text.quote"
    public let capabilities: Set<Capability> = [.clipboardRead]
    public var entries: [String] { [L10n.Tools.Snippet.entry] }

    public static let keywords: Set<String> = [
        "snippet", "snippets", "snip", "片段", "文本片段", "pianduan",
    ]
    private static var browseQueries: Set<String> { keywords }

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "snippet", title: L10n.Tools.Snippet.label,
                              kind: .keyword(["snippet", "snippets", "snip", "片段", "文本片段", "pianduan"])),
            TriggerDescriptor(code: "snippet-any", title: L10n.Tools.Snippet.label,
                              kind: .text(label: L10n.Tools.Snippet.searchLabel, minLength: 1)),
        ]
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        let raw = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return [] }

        if Self.browseQueries.contains(raw.lowercased()) {
            return store.browse().enumerated().map { offset, snippet in
                let expanded = SnippetExpander.expand(snippet.content)
                return row(snippet, expanded: expanded, score: 95 - offset / 4, highlight: "")
            }
        }

        guard let snippet = store.snippet(keyword: raw) else { return [] }
        let expanded = SnippetExpander.expand(snippet.content)
        return [row(snippet, expanded: expanded, score: 97, highlight: raw)]
    }

    private func row(_ snippet: Snippet, expanded: String, score: Int, highlight: String) -> ToolResult {
        ToolResult(toolID: id,
                   title: snippet.title,
                   subtitle: Self.preview(expanded),
                   symbol: symbol,
                   score: score,
                   action: .copyAndDismiss(expanded),
                   source: title,
                   highlight: snippet.title.localizedCaseInsensitiveContains(highlight) ? highlight : "",
                   sortPriority: 3,
                   key: "snippet:\(snippet.id.uuidString)")
    }

    static func preview(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let limit = 60
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}