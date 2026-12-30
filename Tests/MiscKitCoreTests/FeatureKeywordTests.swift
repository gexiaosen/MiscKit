import Foundation
import Testing

@testable import MiscKitCore

@Suite("功能关键词目录、存储与真实匹配")
struct FeatureKeywordTests {
    @MainActor
    private func makeStore(fileURL: URL? = nil) -> FeatureKeywordStore {
        let url = fileURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("FeatureKeywordTests-\(UUID().uuidString).json")
        return FeatureKeywordStore(blob: FeatureBlob(fileURL: url), externalOwner: { _ in nil })
    }

    @Test("18 个内建功能都有默认词，默认词原样保留且无大小写重复")
    @MainActor
    func catalogDefaults() {
        let expected: [ToolID: [String]] = [
            .apps: ["app", "apps", "应用", "yingyong"],
            .files: ["file", "文件", "wenjian"],
            .meeting: MeetingCodeRecognizer.anchors,
            .otp: ["otp", "验证码", "yanzhengma", "totp"],
            .calc: ["calc", "js", "算", "稿纸", "gaozhi"],
            .color: ["colors", "color", "colour", "色典", "色彩", "颜色", "颜色助手", "secai", "sedian", "yanse"],
            .json: ["json"],
            .memo: ["memo", "memos", "备忘", "便签", "beiwang"],
            .reminder: ["remind", "提醒", "tixing", "喝水", "站立", "heshui"],
            .hosts: ["hosts", "host"],
            .system: ["系统", "sys", "xitong"],
            .settings: ["设置", "settings", "shezhi", "sz"],
            .dictionary: ["dict", "词典", "字典", "cidian", "cd"],
            .githubStars: [
                "github", "gh", "ghs", "star", "stars", "github stars", "gh stars",
                "星标", "星标仓库", "星标管理", "github星标", "github收藏", "xingbiao",
            ],
            .snippet: ["snippet", "snippets", "snip", "片段", "文本片段", "pianduan"],
            .quicklink: ["quicklink", "ql", "网址", "wangzhi"],
            .translate: ["翻译", "translate", "fanyi", "fy"],
            .networkMonitor: ["net", "netmon", "流量", "traffic", "网络", "liuliang"],
        ]
        let allIDs = Set(BuiltinTools.ordered.map(\.id))
        #expect(Set(expected.keys) == allIDs)
        #expect(FeatureKeywordCatalog.customizableTools.count == 16)
        #expect(Set(FeatureKeywordCatalog.itemBoundTools) == Set<ToolID>([.snippet, .quicklink]))
        for id in allIDs {
            let words = FeatureKeywordCatalog.defaultKeywords(for: id)
            #expect(words == expected[id], "\(id) 默认词不得丢失或顺序变化")
            #expect(!words.isEmpty)
            // 会议沿用既有锚点词表，其中「会议 ID / 会议 id」大小写归一后相同，由有效词表去重。
            if id != .meeting {
                #expect(Set(words.map { $0.lowercased() }).count == words.count, "\(id) 默认词存在重复")
            }
            let effective = makeStore().effectiveKeywords(for: id)
            #expect(effective.first == words.first)
            #expect(Set(effective.map { $0.lowercased() }).count == effective.count, "\(id) 有效词表必须去重")
            #expect(!FeatureKeywordCatalog.supportsCustomization(for: id)
                    || FeatureKeywordCatalog.customizableTools.contains(id))
        }
        for id in FeatureKeywordCatalog.customizableTools {
            #expect(FeatureKeywordCatalog.supportsCustomization(for: id))
        }
        for id in FeatureKeywordCatalog.itemBoundTools {
            #expect(!FeatureKeywordCatalog.supportsCustomization(for: id))
        }
    }

    @Test("18 个内建功能都有固定功能说明模板与明确匹配方式")
    @MainActor
    func catalogGuideAndMatchMode() {
        let expected: [ToolID: FeatureMatchMode] = [
            .apps: .autoPrimary,
            .files: .autoPrimary,
            .calc: .autoWithKeywords,
            .color: .autoWithKeywords,
            .json: .autoWithKeywords,
            .memo: .autoWithKeywords,
            .otp: .autoWithKeywords,
            .settings: .autoWithKeywords,
            .system: .autoWithKeywords,
            .githubStars: .autoWithKeywords,
            .reminder: .keywordsOnly,
            .hosts: .keywordsOnly,
            .dictionary: .keywordsOnly,
            .snippet: .itemBound,
            .quicklink: .itemBound,
            .meeting: .anchor,
            .translate: .keywordsOnly,
            .networkMonitor: .keywordsOnly,
        ]
        let allIDs = Set(BuiltinTools.ordered.map(\.id))
        #expect(Set(expected.keys) == allIDs)

        for id in allIDs {
            #expect(FeatureCatalog.matchMode(for: id) == expected[id], "\(id) 匹配方式归属错误")
            let zhGuide = L10n.withLanguage(.zhHans) { FeatureCatalog.guide(for: id) }
            let enGuide = L10n.withLanguage(.en) { FeatureCatalog.guide(for: id) }
            let zh = zhGuide
            let en = enGuide
            #expect(zh != nil, "\(id) 缺少中文功能说明")
            #expect(en != nil, "\(id) 缺少英文功能说明")
            guard let zh, let en else { continue }
            #expect(zh.points.count == 2, "\(id) 固定为两条功能要点")
            #expect(en.points.count == 2, "\(id) 英文说明固定为两条功能要点")
            for point in zh.points {
                #expect(!point.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!point.contains("\n"), "\(id) 要点不手工换行")
                #expect(point.count <= 32, "\(id) 要点过长：\(point.count) 字")
            }
            for point in en.points {
                #expect(!point.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!point.contains("\n"))
            }
            #expect(!zh.example.input.isEmpty && !zh.example.result.isEmpty, "\(id) 示例的输入与结果都不能为空")
            #expect(!en.example.input.isEmpty && !en.example.result.isEmpty)
            #expect(zh != en, "\(id) 中英文功能说明意外相同")
            #expect(zh.points != en.points, "\(id) 中英文要点意外相同")
            #expect(zh.points.allSatisfy { $0 != FeatureCatalog.summary(for: id) }, "功能说明不照抄头部副标题")
        }

        let itemBound = Set(expected.keys.filter { expected[$0] == .itemBound })
        #expect(itemBound == Set(FeatureKeywordCatalog.itemBoundTools), "条目绑定型不在功能级展示关键词卡片")
        let autoPrimary = Set(expected.keys.filter { expected[$0] == .autoPrimary })
        #expect(autoPrimary == Set<ToolID>([.apps, .files]))
        let autoWithKeywords = Set(expected.keys.filter { expected[$0] == .autoWithKeywords })
        #expect(autoWithKeywords.count == 8)
        let keywordsOnly = Set(expected.keys.filter { expected[$0] == .keywordsOnly })
        #expect(keywordsOnly == Set<ToolID>([.reminder, .hosts, .dictionary, .translate, .networkMonitor]))
        #expect(expected[.meeting] == .anchor)
    }

    @Test("自定义词增删与清空会持久化，默认词始终保留")
    @MainActor
    func addRemoveClearPersists() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeatureKeywordTests.persist.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("feature-keywords.json")
        let store = makeStore(fileURL: file)

        #expect(try store.add("  KwCalc  ", to: .calc) == "KwCalc")
        #expect(store.customKeywords(for: .calc) == ["KwCalc"])
        #expect(store.hasCustomKeywords(for: .calc))
        #expect(store.effectiveKeywords(for: .calc).first == "calc")
        #expect(store.effectiveKeywords(for: .calc).last == "KwCalc")
        #expect(store.effectiveKeywordSet(for: .calc).contains("kwcalc"))

        let reloaded = makeStore(fileURL: file)
        #expect(reloaded.customKeywords(for: .calc) == ["KwCalc"])

        reloaded.remove("kwcalc", from: .calc)
        #expect(reloaded.customKeywords(for: .calc).isEmpty)
        #expect(reloaded.effectiveKeywords(for: .calc) == FeatureKeywordCatalog.defaultKeywords(for: .calc))
        let reloadedAfterRemove = makeStore(fileURL: file)
        #expect(reloadedAfterRemove.customKeywords(for: .calc).isEmpty)

        try reloaded.add("kwmemo", to: .memo)
        try reloaded.add("kwcalc2", to: .calc)
        reloaded.clearCustom(for: .calc)
        #expect(reloaded.customKeywords(for: .calc).isEmpty)
        #expect(reloaded.customKeywords(for: .memo) == ["kwmemo"])
        let reloadedAfterClear = makeStore(fileURL: file)
        #expect(reloadedAfterClear.customKeywords(for: .calc).isEmpty)
        #expect(reloadedAfterClear.customKeywords(for: .memo) == ["kwmemo"])
    }

    @Test("校验与查重：空、空格、长度、默认词、自定义词与跨功能冲突")
    @MainActor
    func validationAndConflicts() throws {
        let store = makeStore()
        #expect(throws: FeatureKeywordError.unsupported) {
            try store.add("kwx", to: .snippet)
        }
        #expect(throws: FeatureKeywordError.unsupported) {
            try store.add("kwx", to: .quicklink)
        }
        #expect(throws: FeatureKeywordError.empty) {
            try store.add("   ", to: .calc)
        }
        #expect(throws: FeatureKeywordError.containsWhitespace) {
            try store.add("foo bar", to: .calc)
        }
        #expect(throws: FeatureKeywordError.tooLong) {
            try store.add(String(repeating: "a", count: 21), to: .calc)
        }
        #expect(try store.add(String(repeating: "b", count: 20), to: .calc).count == 20)
        #expect(throws: FeatureKeywordError.duplicateDefault) {
            try store.add("CALC", to: .calc)
        }
        #expect(throws: FeatureKeywordError.conflict(owner: FeatureKeywordCatalog.displayName(for: .apps))) {
            try store.add("app", to: .calc)
        }
        #expect(throws: FeatureKeywordError.conflict(owner: FeatureKeywordCatalog.displayName(for: .snippet))) {
            try store.add("snippet", to: .calc)
        }
        #expect(throws: FeatureKeywordError.conflict(owner: FeatureKeywordCatalog.displayName(for: .quicklink))) {
            try store.add("ql", to: .calc)
        }

        #expect(try store.add("KwShared", to: .calc) == "KwShared")
        #expect(throws: FeatureKeywordError.duplicateCustom) {
            try store.add("kwshared", to: .calc)
        }
        #expect(throws: FeatureKeywordError.conflict(owner: FeatureKeywordCatalog.displayName(for: .calc))) {
            try store.add("KWSHARED", to: .memo)
        }

        let externalStore = FeatureKeywordStore(
            blob: FeatureBlob(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("FeatureKeywordTests.external.\(UUID().uuidString).json")),
            externalOwner: { key in key == "extkw" ? "片段：测试" : nil }
        )
        #expect(throws: FeatureKeywordError.conflict(owner: "片段：测试")) {
            try externalStore.add("extkw", to: .calc)
        }
    }

    @Test("自定义词驱动所有可自定义工具的入口词；会议追加锚点词可识别会议号")
    @MainActor
    func customKeywordsReachTools() throws {
        let builders: [(ToolID, (FeatureKeywordStore) -> [TriggerDescriptor])] = [
            (.apps, { AppsTool(keywordStore: $0).triggers }),
            (.files, { FilesTool(keywordStore: $0).triggers }),
            (.otp, { OTPTool(keywordStore: $0).triggers }),
            (.calc, { CalcTool(keywordStore: $0).triggers }),
            (.color, { ColorTool(keywordStore: $0).triggers }),
            (.json, { JSONTool(keywordStore: $0).triggers }),
            (.memo, { MemoTool(keywordStore: $0).triggers }),
            (.reminder, { ReminderTool(keywordStore: $0).triggers }),
            (.hosts, { HostsTool(keywordStore: $0).triggers }),
            (.system, { SystemTool(keywordStore: $0).triggers }),
            (.settings, { SettingsTool(keywordStore: $0).triggers }),
            (.dictionary, { DictionaryTool(keywordStore: $0).triggers }),
            (.githubStars, { GitHubStarsTool(keywordStore: $0).triggers }),
            (.translate, { TranslateTool(keywordStore: $0).triggers }),
        ]
        #expect(builders.count == 14)

        for (id, triggers) in builders {
            let store = makeStore()
            let word = "kw" + id.rawValue.lowercased()
            try store.add(word, to: id)
            let keywords = triggers(store)
                .compactMap { trigger -> [String]? in
                    if case .keyword(let words) = trigger.kind { return words }
                    return nil
                }
                .flatMap { $0 }
                .map { $0.lowercased() }
            #expect(keywords.contains(word), "\(id) 的 triggers 必须包含自定义词")
        }

        let meetingStore = makeStore()
        try meetingStore.add("kwmeeting", to: .meeting)
        let candidate = MeetingCodeRecognizer.recognize(
            "kwmeeting 123-456-789",
            anchors: meetingStore.effectiveKeywords(for: .meeting)
        )
        #expect(candidate?.code == "123456789")
        #expect(candidate?.anchor == .keyword("kwmeeting"))
    }

    @Test("自定义词进入真实结果路径：稿纸、JSON、备忘、会议")
    @MainActor
    func customKeywordResultPaths() throws {
        let registry = ToolRegistry()
        registry.enabledCheck = { _ in true }

        let calcStore = makeStore()
        try calcStore.add("kwcalc", to: .calc)
        registry.register(CalcTool(keywordStore: calcStore))
        #expect(registry.rankedResults(for: MatchInput(text: "kwcalc")).contains { row in
            guard row.toolID == .calc, case .openTool(let id) = row.action else { return false }
            return id == .calc
        })
        #expect(registry.rankedResults(for: MatchInput(text: "1+2")).contains { row in
            guard row.toolID == .calc, case .openCalc(let expression) = row.action else { return false }
            return expression == "1+2"
        })

        let jsonStore = makeStore()
        try jsonStore.add("kwjson", to: .json)
        #expect(JSONTool.payload(from: "kwjson {\"a\":1}", keywordStore: jsonStore) == "{\"a\":1}")

        let memoStore = makeStore()
        try memoStore.add("kwmemo", to: .memo)
        #expect(MemoTool.seed(from: "kwmemo 买牛奶", keywordStore: memoStore) == "买牛奶")

        let meetingStore = makeStore()
        try meetingStore.add("kwmeeting", to: .meeting)
        registry.register(MeetingTool(keywordStore: meetingStore))
        #expect(registry.rankedResults(for: MatchInput(text: "kwmeeting 123-456-789")).contains {
            $0.toolID == .meeting
        })
    }

    @Test("多词默认关键词按完整短语剥离，不被单字前缀截胡")
    @MainActor
    func multiWordKeywordStripping() throws {
        let words: Set<String> = ["github", "gh", "github stars", "gh stars"]
        #expect(ToolQuery.strip(words, from: "github stars") == "")
        #expect(ToolQuery.strip(words, from: "github stars swift") == "swift")
        #expect(ToolQuery.strip(words, from: "GH   STARS swift") == "swift")
        #expect(ToolQuery.strip(words, from: "github swift") == "swift")
        #expect(ToolQuery.strip(words, from: "github-stars") == nil)
        #expect(ToolQuery.strip(words, from: "star") == nil)
        // 剩余内容保持原样，不能把 JSON 里的空白压掉。
        #expect(ToolQuery.strip(["json"], from: "json {\n  \"a\": 1\n}") == "{\n  \"a\": 1\n}")

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeatureKeywordTests.gh.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        let store = GitHubStarsStore(cacheURL: root.appendingPathComponent("cache.json"),
                                     userURL: root.appendingPathComponent("user.json"),
                                     tokenStore: GitHubTokenStore(secrets: secrets))
        let registry = ToolRegistry()
        registry.enabledCheck = { _ in true }
        registry.register(GitHubStarsTool(store: store, keywordStore: makeStore()))
        let rows = registry.rankedResults(for: MatchInput(text: "github stars"))
        #expect(rows.contains { row in
            guard row.toolID == .githubStars, case .openTool(let id) = row.action else { return false }
            return id == .githubStars
        })
        #expect(!rows.contains { row in
            if case .openGitHubStars(let repoID, let search) = row.action { return repoID == nil && search != nil }
            return false
        })
    }
}
