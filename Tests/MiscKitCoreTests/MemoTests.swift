import Foundation
import Testing

@testable import MiscKitCore

@Suite("备忘")
struct MemoTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-memo-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("memos.json")
    }

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    private func copies(_ action: ToolAction?, _ text: String) -> Bool {
        guard case .copyAndDismiss(let copied) = action else { return false }
        #expect(action?.dismissesPanel == true)
        return copied == text
    }

    @Test("标题取第一条非空行，预览折叠空白")
    func derivedTitleAndPreview() {
        let memo = Memo(text: "\n  第一条标题  \n正文内容", createdAt: date(1))
        #expect(memo.title == "第一条标题")
        #expect(memo.preview == "第一条标题 正文内容")
        let long = Memo(text: String(repeating: "a", count: 120), createdAt: date(1))
        #expect(long.preview.count == 81)
        #expect(long.preview.hasSuffix("…"))
    }

    @Test("新增、编辑、删除并持久化往返")
    @MainActor
    func crudAndPersistence() throws {
        let file = tempFile()
        let store = MemoStore(fileURL: file)
        #expect(store.add(text: "   \n ") == nil)
        let first = try #require(store.add(text: "第一条", now: date(10)))
        let second = try #require(store.add(text: "第二条", now: date(20)))
        #expect(store.memos.map(\.id) == [second.id, first.id])
        #expect(store.update(id: first.id, text: "第一条改", now: date(30)))
        #expect(store.update(id: first.id, text: "   ") == false)
        #expect(store.memos.first(where: { $0.id == first.id })?.text == "第一条改")
        // 编辑不挪动列表位置
        #expect(store.memos.map(\.id) == [second.id, first.id])

        let reopened = MemoStore(fileURL: file)
        #expect(reopened.memos.map(\.text) == ["第二条", "第一条改"])

        reopened.remove(id: second.id)
        #expect(MemoStore(fileURL: file).memos.map(\.id) == [first.id])
    }

    @Test("相同内容不重复写盘、更新时间不变")
    @MainActor
    func unchangedUpdateIsNoop() throws {
        let store = MemoStore(fileURL: tempFile())
        let memo = try #require(store.add(text: "abc", now: date(10)))
        #expect(store.update(id: memo.id, text: "abc", now: date(99)))
        #expect(store.memo(id: memo.id)?.updatedAt == date(10))
    }

    @Test("坏 JSON 先备份 .broken 再当空列表")
    @MainActor
    func brokenJsonBackedUp() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: file)
        let store = MemoStore(fileURL: file)
        #expect(store.memos.isEmpty)
        let backup = file.deletingPathExtension().appendingPathExtension("broken.json")
        #expect(try String(contentsOf: backup, encoding: .utf8) == "broken")
    }

    @Test("搜索：标题命中优先，正文命中其次")
    @MainActor
    func searchRanking() throws {
        let store = MemoStore(fileURL: tempFile())
        let bodyHit = try #require(store.add(text: "无关标题\n里面提到苹果", now: date(10)))
        let titleHit = try #require(store.add(text: "苹果清单", now: date(20)))
        #expect(store.search("苹果").map(\.id) == [titleHit.id, bodyHit.id])
        #expect(store.search("").count == 2)
    }

    @Test("MemoTool：关键词入口、带词新建、弱搜索复制")
    @MainActor
    func toolResults() throws {
        let store = MemoStore(fileURL: tempFile())
        let memo = try #require(store.add(text: "买牛奶\n顺便买面包", now: date(10)))
        let tool = MemoTool(store: store)

        let bare = try #require(tool.triggers[0].match(MatchInput(text: "备忘")))
        let rows = tool.results(for: MatchInput(text: "备忘"), hit: bare)
        #expect(rows.contains { copies($0.action, memo.text) })
        #expect(rows.last?.title == L10n.Tools.Memo.openWorkspace)
        if case .openTool(let id) = rows.last?.action { #expect(id == .memo) } else { Issue.record("末尾应有打开备忘入口") }

        let withTerm = try #require(tool.triggers[0].match(MatchInput(text: "备忘 牛奶")))
        let newRows = tool.results(for: MatchInput(text: "备忘 牛奶"), hit: withTerm)
        #expect(copies(newRows.first?.action, memo.text))
        #expect(newRows.last?.title == L10n.Tools.Memo.newWith("牛奶"))
        #expect(MemoTool.seed(from: "备忘 新内容") == "新内容")
        #expect(MemoTool.seed(from: "备忘") == "")

        let weakHit = try #require(tool.triggers[1].match(MatchInput(text: "牛奶")))
        let weakRows = tool.results(for: MatchInput(text: "牛奶"), hit: weakHit)
        #expect(weakRows.contains { copies($0.action, memo.text) })

        let noneHit = try #require(tool.triggers[1].match(MatchInput(text: "不存在的内容")))
        #expect(tool.results(for: MatchInput(text: "不存在的内容"), hit: noneHit).isEmpty)
    }
}