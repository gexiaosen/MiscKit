import Foundation

@MainActor
public struct TranslateTool: Tool {
    private let keywordStore: FeatureKeywordStore

    public init(keywordStore: FeatureKeywordStore = .shared) {
        self.keywordStore = keywordStore
    }

    public let id = ToolID.translate
    public var title: String { L10n.Tools.Translate.title }
    public let symbol = "character.bubble"
    /// 首次翻译某种语言时，系统会联网下载语言包；App 自身不发任何第三方请求。
    public let capabilities: Set<Capability> = [.network]
    public var isAvailable: Bool { TranslationPlatform.isAvailable }
    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "translate", title: title,
                              kind: .keyword(keywordStore.effectiveKeywords(for: id))),
        ]
    }

    public static var openQuery: String {
        L10n.effectiveLanguage == .en ? "translate" : "翻译"
    }

    /// 从当前输入里剥出要带进翻译页的原文；只打了关键词时返回空串。
    public func seed(from raw: String) -> String? {
        ToolQuery.strip(keywordStore.effectiveKeywordSet(for: id), from: raw)
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        guard isAvailable else { return [] }
        let raw = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return [] }
        guard let term = seed(from: raw) else { return [] }

        guard !term.isEmpty else {
            return [ToolResult(toolID: id,
                               title: L10n.Tools.Translate.title,
                               subtitle: L10n.Tools.Translate.entrySubtitle,
                               symbol: symbol,
                               score: hit.score,
                               action: .openTool(id),
                               source: title,
                               highlight: "",
                               sortPriority: 9,
                               key: "translate:open")]
        }

        let preview = TranslationTextGate.preview(term)
        return [ToolResult(toolID: id,
                           title: L10n.Tools.Translate.openWith(preview),
                           subtitle: L10n.Tools.Translate.entrySubtitle,
                           symbol: symbol,
                           score: hit.score,
                           action: .openTranslate(source: term, target: nil),
                           source: title,
                           highlight: "",
                           sortPriority: 9,
                           key: "translate:seed:\(TranslationTextGate.stableKey(term))")]
    }
}