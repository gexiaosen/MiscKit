import Foundation
import Testing

@testable import MiscKitCore

/// 跨工具排序金样本：只使用临时数据文件，不读真实备忘、片段、别名或应用索引。
@MainActor
struct RankingGoldenTests {
    private func withRegistry(_ body: (ToolRegistry) -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-ranking-golden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let memoStore = MemoStore(fileURL: root.appendingPathComponent("memos.json"))
        _ = try memoStore.add(text: "发布检查清单\n先跑完整回归，再构建开发包。")
        let snippetStore = SnippetStore(fileURL: root.appendingPathComponent("snippets.json"))
        try snippetStore.add(Snippet(keyword: "sig", title: "签名", content: "Eason"))
        let quicklinkStore = QuicklinkStore(fileURL: root.appendingPathComponent("quicklinks.json"))
        try quicklinkStore.add(Quicklink(keyword: "git", title: "GitHub 搜索",
                                         template: "https://github.com/search?q={q}"))

        let registry = ToolRegistry()
        registry.enabledCheck = { _ in true }
        let tools: [any Tool] = [
            FilesTool(), MeetingTool(), CalcTool(), ColorTool(), JSONTool(),
            MemoTool(store: memoStore), SnippetTool(store: snippetStore),
            ReminderTool(), HostsTool(), SystemTool(),
            QuicklinkTool(store: quicklinkStore),
        ]
        for tool in tools { registry.register(tool) }
        body(registry)
    }

    @Test("20 条跨工具金样本保持第一结果与低噪声边界")
    func goldenFirstResults() throws {
        let cases: [(query: String, first: ToolID)] = [
            ("json", .json),
            ("{\"a\":1}", .json),
            ("json {\"a\":1}", .json),
            ("{\"nested\":[1,true,null]}", .json),
            ("#FF8C42", .color),
            ("FF8C42", .color),
            ("rgb(20,30,40)", .color),
            ("hsl(210,60%,40%)", .color),
            ("颜色", .color),
            ("123-456-789", .meeting),
            ("calc", .calc),
            ("memo", .memo),
            ("备忘 买牛奶", .memo),
            ("发布检查", .memo),
            ("sig", .snippet),
            ("片段", .snippet),
            ("git misckit", .quicklink),
            ("quicklink", .quicklink),
            ("提醒", .reminder),
            ("hosts", .hosts),
        ]
        try withRegistry { registry in
            L10n.withLanguage(.zhHans) {
                for item in cases {
                    let rows = registry.rankedResults(for: MatchInput(text: item.query))
                    #expect(rows.first?.toolID == item.first,
                            "查询 \(item.query)：期望 \(item.first.rawValue)，实际 \(rows.first?.toolID.rawValue ?? "空")")
                }
            }
        }
    }

    @Test("弱关键词不伪造用户内容；空输入只展示功能入口")
    func quietFallbacks() throws {
        try withRegistry { registry in
            L10n.withLanguage(.zhHans) {
                for query in ["a", "买牛奶", "完全无关的查询", "中国电信〔2018〕232号"] {
                    let rows = registry.rankedResults(for: MatchInput(text: query))
                    #expect(rows.first?.toolID == .files, "查询 \(query) 应保留文件动作")
                    #expect(!rows.contains { [.memo, .snippet, .quicklink].contains($0.toolID) },
                            "查询 \(query) 不应伪造用户内容命中")
                }
                for query in ["", "   "] {
                    let rows = registry.rankedResults(for: MatchInput(text: query))
                    #expect(rows.count == 11)
                    #expect(rows.allSatisfy { $0.score == 10 })
                    #expect(rows.allSatisfy {
                        if case .none = $0.action { true } else { false }
                    })
                }
            }
        }
    }
}

@Test("工作区映射可逆、无重复，非工作区工具不误路由")
func workspaceRouteRoundTrip() {
    #expect(WorkspaceRoute.file.toolID == .files)
    #expect(WorkspaceRoute(toolID: .files) == .file)
    let pairs: [(ToolID, WorkspaceRoute)] = [
        (.files, .file), (.hosts, .hosts), (.reminder, .reminder), (.otp, .otp),
        (.calc, .calc), (.color, .color), (.json, .json), (.memo, .memo),
        (.githubStars, .githubStars),
    ]
    for (toolID, route) in pairs {
        #expect(WorkspaceRoute(toolID: toolID) == route)
        #expect(route.toolID == toolID)
    }
    #expect(Set(WorkspaceRoute.allCases.map(\.toolID)).count == WorkspaceRoute.allCases.count)
    for route in WorkspaceRoute.allCases {
        #expect(WorkspaceRoute(toolID: route.toolID) == route)
    }
    #expect(WorkspaceRoute(toolID: .snippet) == nil)
}
