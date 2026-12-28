import Foundation
import Testing

@testable import MiscKitCore

@Suite("文本片段")
struct SnippetTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-snippet-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("snippets.json")
    }

    private func snippet(keyword: String = "sig", title: String = "签名",
                         content: String = "MiscKit") -> Snippet {
        Snippet(keyword: keyword, title: title, content: content)
    }

    // MARK: 展开

    @Test("占位符展开：时间、UUID、剪贴板")
    func expandPlaceholders() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = Date(timeIntervalSince1970: 0)
        let output = SnippetExpander.expand(
            "{date} {time} {datetime}\nid={uuid}\nclip={clipboard}",
            now: now, calendar: calendar,
            clipboard: { "剪贴板内容" },
            uuid: { "UUID-1" }
        )
        // 1970-01-01 08:00 UTC+8
        #expect(output == "1970-01-01 08:00 1970-01-01 08:00\nid=UUID-1\nclip=剪贴板内容")
    }

    @Test("占位符可重复出现，未知花括号原样保留")
    func repeatedAndUnknown() {
        let output = SnippetExpander.expand(
            "{date}/{date}/{unknown}",
            now: Date(timeIntervalSince1970: 0),
            calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }(),
            clipboard: { "never" },
            uuid: { "never" }
        )
        #expect(output == "1970-01-01/1970-01-01/{unknown}")
    }

    @Test("没有占位符时不读取剪贴板与 UUID")
    func noPlaceholderDoesNotReadClipboard() {
        var clipboardCalled = false
        let output = SnippetExpander.expand("纯文本", clipboard: {
            clipboardCalled = true
            return "x"
        }, uuid: {
            Issue.record("不该生成 UUID")
            return "x"
        })
        #expect(output == "纯文本")
        #expect(clipboardCalled == false)
    }

    @Test("剪贴板内容里的占位符不被二次展开")
    func clipboardNotReexpanded() {
        let output = SnippetExpander.expand(
            "a={clipboard} u={uuid}",
            now: Date(timeIntervalSince1970: 0),
            clipboard: { "{uuid}" },
            uuid: { "U1" }
        )
        #expect(output == "a={uuid} u=U1")
    }

    // MARK: 校验与存储

    @Test("校验：空关键词、空格、保留词、重复、空名称、空内容")
    @MainActor
    func validation() throws {
        let store = SnippetStore(fileURL: tempFile())
        try store.add(snippet(keyword: "sig"))
        #expect(throws: SnippetValidationError.emptyKeyword) {
            try store.add(snippet(keyword: "   "))
        }
        #expect(throws: SnippetValidationError.keywordHasWhitespace) {
            try store.add(snippet(keyword: "a b"))
        }
        #expect(throws: SnippetValidationError.reservedKeyword("Snip")) {
            try store.add(snippet(keyword: "Snip"))
        }
        #expect(throws: SnippetValidationError.duplicateKeyword("sig")) {
            try store.add(snippet(keyword: "SIG"))
        }
        #expect(throws: SnippetValidationError.emptyTitle) {
            try store.add(snippet(keyword: "t2", title: " "))
        }
        #expect(throws: SnippetValidationError.emptyContent) {
            try store.add(snippet(keyword: "t3", content: "\n "))
        }
    }

    @Test("关键词不能抢占功能默认词、自定义功能词或快捷网址关键词；旧数据改内容不拦")
    @MainActor
    func keywordConflicts() throws {
        let store = SnippetStore(fileURL: tempFile())
        #expect(throws: SnippetValidationError.conflictingKeyword(
            "file", owner: FeatureKeywordCatalog.displayName(for: .files))) {
            try store.add(snippet(keyword: "file"))
        }
        #expect(throws: SnippetValidationError.conflictingKeyword(
            "ql", owner: FeatureKeywordCatalog.displayName(for: .quicklink))) {
            try store.add(snippet(keyword: "ql"))
        }

        let customStore = SnippetStore(
            fileURL: tempFile(),
            quicklinkOwner: { key in
                key == "git" ? L10n.Features.Keywords.quicklinkOwner("GitHub") : nil
            },
            featureCustomKeywords: { [ToolID.calc.rawValue: ["kwcalc"]] }
        )
        #expect(throws: SnippetValidationError.conflictingKeyword(
            "kwcalc", owner: FeatureKeywordCatalog.displayName(for: .calc))) {
            try customStore.add(snippet(keyword: "kwcalc"))
        }
        #expect(throws: SnippetValidationError.conflictingKeyword(
            "git", owner: L10n.Features.Keywords.quicklinkOwner("GitHub"))) {
            try customStore.add(snippet(keyword: "git"))
        }

        // 兼容旧数据：关键词没改时允许改标题；改词必须解决冲突
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let legacy = snippet(keyword: "file", title: "旧片段")
        try JSONEncoder().encode([legacy]).write(to: file, options: .atomic)
        let legacyStore = SnippetStore(fileURL: file)
        var edited = legacy
        edited.title = "改名"
        try legacyStore.update(edited)
        #expect(legacyStore.snippets.first?.title == "改名")
        edited.keyword = "app"
        #expect(throws: SnippetValidationError.conflictingKeyword(
            "app", owner: FeatureKeywordCatalog.displayName(for: .apps))) {
            try legacyStore.update(edited)
        }
    }

    @Test("编辑自己不算重复，持久化往返，坏 JSON 备份")
    @MainActor
    func persistenceAndBackup() throws {
        let file = tempFile()
        let first = SnippetStore(fileURL: file)
        let original = snippet(keyword: "sig", title: "签名")
        try first.add(original)
        var edited = original
        edited.title = "邮件签名"
        try first.update(edited)
        #expect(first.snippet(keyword: "SIG")?.title == "邮件签名")

        let second = SnippetStore(fileURL: file)
        #expect(second.snippets == first.snippets)
        try second.remove(id: original.id)
        #expect(SnippetStore(fileURL: file).snippets.isEmpty)

        let bad = tempFile()
        try FileManager.default.createDirectory(at: bad.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("oops".utf8).write(to: bad)
        #expect(SnippetStore(fileURL: bad).snippets.isEmpty)
        let backup = bad.deletingPathExtension().appendingPathExtension("broken.json")
        #expect(try String(contentsOf: backup, encoding: .utf8) == "oops")
    }

    @Test("写盘失败会抛出，新增、编辑、删除都不改内存")
    @MainActor
    func writeFailureDoesNotMutateState() throws {
        let file = tempFile()
        let store = SnippetStore(fileURL: file)
        let original = snippet()
        try store.add(original)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

        var renamed = original
        renamed.title = "不应生效"
        #expect(throws: (any Error).self) { try store.add(snippet(keyword: "new")) }
        #expect(throws: (any Error).self) { try store.update(renamed) }
        #expect(throws: (any Error).self) { try store.remove(id: original.id) }
        #expect(store.snippets == [original])
    }

    @Test("搜索：关键词/名称前缀排在内容命中前")
    @MainActor
    func searchRanking() throws {
        let store = SnippetStore(fileURL: tempFile())
        try store.add(snippet(keyword: "xab", title: "包含", content: "zzz"))
        try store.add(snippet(keyword: "abc", title: "前缀", content: "zzz"))
        try store.add(snippet(keyword: "q", title: "内容", content: "里面有 ab"))
        #expect(store.search("ab").map(\.title) == ["前缀", "包含", "内容"])
        #expect(store.search("").count == 3)
    }

    // MARK: 工具

    @Test("SnippetTool：列全部、精确关键词复制展开文本、大小写不敏感")
    @MainActor
    func toolResults() throws {
        let store = SnippetStore(fileURL: tempFile())
        try store.add(snippet(keyword: "sig", title: "签名", content: "—— {date}"))
        try store.add(snippet(keyword: "mail", title: "邮箱", content: "a@example.com"))
        let tool = SnippetTool(store: store)

        let browse = try #require(tool.triggers[0].match(MatchInput(text: "片段")))
        let rows = tool.results(for: MatchInput(text: "片段"), hit: browse)
        #expect(rows.count == 2)
        #expect(rows.map(\.title) == ["签名", "邮箱"])

        let hit = try #require(tool.triggers[1].match(MatchInput(text: "SIG")))
        let matched = tool.results(for: MatchInput(text: "SIG"), hit: hit)
        #expect(matched.count == 1)
        if case .copySnippet(let template) = matched[0].action {
            #expect(matched[0].action.dismissesPanel)
            #expect(template == "—— {date}", "结果行携带原始模板，执行时才展开")
        } else {
            Issue.record("应携带待执行的文本片段")
        }

        let miss = try #require(tool.triggers[1].match(MatchInput(text: "unknown")))
        #expect(tool.results(for: MatchInput(text: "unknown"), hit: miss).isEmpty)
    }

    @Test("搜索结果不展开剪贴板，真正复制时才读取一次")
    @MainActor
    func clipboardIsDeferredUntilExecution() throws {
        let store = SnippetStore(fileURL: tempFile())
        try store.add(snippet(content: "clip={clipboard} id={uuid}"))
        let tool = SnippetTool(store: store)
        let hit = try #require(tool.triggers[1].match(MatchInput(text: "sig")))
        let row = try #require(tool.results(for: MatchInput(text: "sig"), hit: hit).first)

        #expect(row.subtitle.contains(L10n.Snippet.clipboardDeferred))
        #expect(!row.subtitle.contains("{clipboard}"))
        guard case .copySnippet(let template) = row.action else {
            Issue.record("文本片段应使用延迟展开动作")
            return
        }

        var reads = 0
        let expanded = SnippetExpander.expand(template, clipboard: {
            reads += 1
            return "私密内容"
        }, uuid: { "UUID-1" })
        #expect(reads == 1)
        #expect(expanded == "clip=私密内容 id=UUID-1")
    }

    @Test("FeatureCatalog：每个内建工具都归入且只归入一个分组")
    @MainActor
    func everyToolIsGrouped() {
        let tools = BuiltinTools.ordered
        #expect(tools.count == 16)
        for tool in tools {
            #expect(!FeatureCatalog.summary(for: tool.id).isEmpty, "\(tool.id) 缺少功能说明")
        }
        let ids = Set(tools.map(\.id))
        let customizable = Set(tools.map(\.id).filter { FeatureKeywordCatalog.supportsCustomization(for: $0) })
        let itemBound = Set(FeatureKeywordCatalog.itemBoundTools)
        #expect(customizable.count == 14, "14 个功能支持追加功能入口词 / 锚点词")
        #expect(itemBound == Set<ToolID>([.snippet, .quicklink]), "文本片段与快捷网址的关键词绑定在条目上")
        #expect(customizable.union(itemBound) == ids, "所有内建功能都必须在关键词目录里有归属")
        let grouped = Set(tools.map { FeatureCatalog.group(for: $0.id) })
        for group in FeatureGroup.allCases {
            let members = tools.filter { FeatureCatalog.group(for: $0.id) == group }
            for tool in members {
                #expect(FeatureGroup.allCases.contains(FeatureCatalog.group(for: tool.id)))
            }
            if group == .tools {
                #expect(members.contains { $0.id == .json } || !ids.contains(.json))
            }
        }
        #expect(grouped.count >= 4)
    }
}