import Foundation

/// 备忘工具：`备忘` 打开/列出，`备忘 关键词` 查找并给「新建备忘」入口；任意两个字的输入也能搜到已有备忘。
@MainActor
public struct MemoTool: Tool {
    private let store: MemoStore
    private let keywordStore: FeatureKeywordStore

    public init(store: MemoStore = .shared, keywordStore: FeatureKeywordStore = .shared) {
        self.store = store
        self.keywordStore = keywordStore
    }

    public let id = ToolID.memo
    public var title: String { L10n.Tools.Memo.title }
    public let symbol = "note.text"
    public let capabilities: Set<Capability> = []
    public var entries: [String] { [L10n.Tools.Memo.entry] }

    public static var openQuery: String { L10n.effectiveLanguage == .en ? "memo" : "备忘" }

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "memo", title: L10n.Tools.Memo.title,
                              kind: .keyword(keywordStore.effectiveKeywords(for: id))),
            TriggerDescriptor(code: "memo-search", title: L10n.Tools.Memo.searchLabel,
                              kind: .text(label: L10n.Tools.Memo.searchLabel, minLength: 2)),
        ]
    }

    /// 进入工作区时带进编辑框的种子文字：`备忘 买牛奶` → `买牛奶`。
    public static func seed(from query: String, keywordStore: FeatureKeywordStore = .shared) -> String {
        let rest = ToolQuery.strip(keywordStore.effectiveKeywordSet(for: .memo), from: query)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return rest
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        let raw = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return [] }

        if let term = ToolQuery.strip(keywordStore.effectiveKeywordSet(for: id), from: raw) {
            let trimmedTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
            var rows: [ToolResult] = []
            if trimmedTerm.isEmpty {
                rows = store.memos.prefix(5).enumerated().map { offset, memo in
                    row(memo, score: 95 - offset / 4, highlight: "")
                }
                let subtitle = store.memos.isEmpty ? L10n.Tools.Memo.emptySubtitle
                    : L10n.Memo.count(store.memos.count)
                rows.append(ToolResult(toolID: id,
                                       title: L10n.Tools.Memo.openWorkspace,
                                       subtitle: subtitle,
                                       symbol: symbol,
                                       score: hit.score >= 60 ? hit.score : 90,
                                       action: .openTool(id),
                                       source: title,
                                       highlight: "",
                                       sortPriority: 5,
                                       key: "memo:open"))
            } else {
                rows = store.search(trimmedTerm).prefix(5).enumerated().map { offset, memo in
                    row(memo, score: 95 - offset / 4, highlight: trimmedTerm)
                }
                rows.append(ToolResult(toolID: id,
                                       title: L10n.Tools.Memo.newWith(trimmedTerm),
                                       symbol: symbol,
                                       score: 90,
                                       action: .openTool(id),
                                       source: title,
                                       highlight: "",
                                       sortPriority: 5,
                                       key: "memo:new"))
            }
            return rows
        }

        // 非关键词的弱文本入口：只给已有备忘的命中，不打扰普通查询。
        guard raw.count >= 2 else { return [] }
        let matches = store.search(raw)
        guard !matches.isEmpty else { return [] }
        return matches.prefix(5).enumerated().map { offset, memo in
            row(memo, score: hit.score + 45 - offset, highlight: raw)
        }
    }

    private func row(_ memo: Memo, score: Int, highlight: String) -> ToolResult {
        ToolResult(toolID: id,
                   title: memo.title,
                   subtitle: memo.preview,
                   symbol: symbol,
                   score: score,
                   action: .copyAndDismiss(memo.text),
                   source: title,
                   highlight: memo.title.localizedCaseInsensitiveContains(highlight) ? highlight : "",
                   sortPriority: 5,
                   key: "memo:\(memo.id.uuidString)")
    }
}