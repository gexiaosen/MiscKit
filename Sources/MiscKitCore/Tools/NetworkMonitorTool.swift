import Foundation

@MainActor
public struct NetworkMonitorTool: Tool {
    private let keywordStore: FeatureKeywordStore

    public init(keywordStore: FeatureKeywordStore = .shared) {
        self.keywordStore = keywordStore
    }

    public let id = ToolID.networkMonitor
    public var title: String { L10n.Tools.NetworkMonitor.title }
    public let symbol = "arrow.up.arrow.down"
    /// 只读本机网卡计数与系统连接表，不发起任何网络请求。
    public let capabilities: Set<Capability> = []

    public var triggers: [TriggerDescriptor] {
        [
            TriggerDescriptor(code: "networkMonitor", title: title,
                              kind: .keyword(keywordStore.effectiveKeywords(for: id))),
        ]
    }

    /// 状态项点击 / 调试入口带着这个输入进入工作区（工作区要求输入条非空，否则会被 Esc 阶梯退回）。
    public static var openQuery: String {
        L10n.effectiveLanguage == .en ? "net" : "流量"
    }

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        [ToolResult(toolID: id,
                    title: L10n.Tools.NetworkMonitor.titleRow,
                    subtitle: NetworkMonitorRuntime.shared.summarySubtitle,
                    symbol: symbol,
                    score: hit.score,
                    action: .openTool(id),
                    source: title,
                    highlight: "",
                    sortPriority: 9,
                    key: "networkMonitor:open")]
    }
}