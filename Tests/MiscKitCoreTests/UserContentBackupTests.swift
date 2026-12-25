import Foundation
import Testing

@testable import MiscKitCore

@MainActor
private struct UserContentFixture {
    let root: URL
    let defaults: UserDefaults
    let suite: String
    let memoStore: MemoStore
    let snippetStore: SnippetStore
    let quicklinkStore: QuicklinkStore
    let calcStore: CalcStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-user-content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "misckit-user-content-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        memoStore = MemoStore(fileURL: root.appendingPathComponent("memos.json"))
        snippetStore = SnippetStore(fileURL: root.appendingPathComponent("snippets.json"))
        quicklinkStore = QuicklinkStore(fileURL: root.appendingPathComponent("quicklinks.json"))
        calcStore = CalcStore(defaults: defaults)
    }

    var manager: UserContentBackupManager {
        UserContentBackupManager(memoStore: memoStore, snippetStore: snippetStore,
                                 quicklinkStore: quicklinkStore, calcStore: calcStore)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

private func sampleBackup() -> UserContentBackup {
    let memoID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    let snippetID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
    let linkID = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
    let sheetID = UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
    let date = Date(timeIntervalSince1970: 1_760_000_000)
    return UserContentBackup(
        createdAt: date,
        appVersion: "1.3.0a",
        memos: [Memo(id: memoID, text: "发布清单", createdAt: date, updatedAt: date)],
        snippets: [Snippet(id: snippetID, keyword: "sig", title: "签名", content: "Eason")],
        quicklinks: [Quicklink(id: linkID, keyword: "gh", title: "GitHub",
                               template: "https://github.com/search?q={q}")],
        calcSheets: [CalcSheet(id: sheetID, name: "报价", createdAt: date,
                               rows: [CalcRow(expression: "12*3")], archived: true)]
    )
}

private func rawBackupData(_ backup: UserContentBackup) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(backup)
}

@MainActor
@Suite("普通用户内容备份")
struct UserContentBackupTests {
    @Test("导出再解码保留四类内容与稳定 ID，文件不含 OTP 字段")
    func exportRoundTrip() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let backup = sampleBackup()
        let report = try fixture.manager.restore(backup)
        #expect(report.totalAdded == 4)

        let data = try fixture.manager.exportData(appVersion: "1.3.0a", now: backup.createdAt)
        let decoded = try UserContentBackupManager.decode(data)
        #expect(decoded.format == UserContentBackup.formatIdentifier)
        #expect(decoded.version == 1)
        #expect(decoded.memos.map(\.id) == backup.memos.map(\.id))
        #expect(decoded.snippets.map(\.id) == backup.snippets.map(\.id))
        #expect(decoded.quicklinks.map(\.id) == backup.quicklinks.map(\.id))
        #expect(decoded.calcSheets.map(\.id) == backup.calcSheets.map(\.id))
        #expect(decoded.calcSheets.first?.archived == true)
        #expect(!String(decoding: data, as: UTF8.self).lowercased().contains("otp"))
    }

    @Test("冲突保留本机，新增项合并；第二次恢复不再新增")
    func mergeConflictsAndIdempotence() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        var incoming = sampleBackup()
        let localMemo = Memo(id: incoming.memos[0].id, text: "本机备忘")
        let localSnippet = Snippet(keyword: "sig", title: "本机片段", content: "保留")
        let localLink = Quicklink(keyword: "gh", title: "本机网址", template: "https://example.com")
        let localSheet = CalcSheet(id: incoming.calcSheets[0].id, name: "本机稿纸")
        _ = try fixture.memoStore.merge([localMemo])
        _ = try fixture.snippetStore.merge([localSnippet])
        _ = try fixture.quicklinkStore.merge([localLink])
        _ = try fixture.calcStore.merge([localSheet])

        incoming.memos.append(Memo(text: "新增备忘"))
        incoming.snippets.append(Snippet(keyword: "mail", title: "邮件", content: "hello"))
        incoming.quicklinks.append(Quicklink(keyword: "docs", title: "文档", template: "https://example.com/{q}"))
        incoming.calcSheets.append(CalcSheet(name: "新增稿纸"))

        let preview = fixture.manager.preview(incoming)
        let previewCounts: [Int] = [preview.memos, preview.snippets, preview.quicklinks, preview.calcSheets]
        #expect(previewCounts == [1, 1, 1, 1])
        let report = try fixture.manager.restore(incoming)
        let addedCounts: [Int] = [report.memos.added, report.snippets.added,
                                  report.quicklinks.added, report.calcSheets.added]
        #expect(addedCounts == [1, 1, 1, 1])
        #expect(fixture.memoStore.memo(id: localMemo.id)?.text == "本机备忘")
        #expect(fixture.snippetStore.snippet(keyword: "sig")?.title == "本机片段")
        #expect(fixture.quicklinkStore.link(keyword: "gh")?.title == "本机网址")
        #expect(fixture.calcStore.sheets.first { $0.id == localSheet.id }?.name == "本机稿纸")

        let second = try fixture.manager.restore(incoming)
        #expect(second.totalAdded == 0)
        #expect(fixture.memoStore.memos.count == 2)
        #expect(fixture.snippetStore.snippets.count == 2)
        #expect(fixture.quicklinkStore.links.count == 2)
        #expect(fixture.calcStore.sheets.count == 2)
    }

    @Test("格式错误、未来版本和空备份都有明确错误")
    func formatValidation() throws {
        var future = sampleBackup()
        future.version = 99
        #expect(throws: UserContentBackupError.unsupportedVersion(99)) {
            try UserContentBackupManager.decode(try rawBackupData(future))
        }
        var wrong = sampleBackup()
        wrong.format = "other.backup"
        #expect(throws: UserContentBackupError.invalidFormat) {
            try UserContentBackupManager.decode(try rawBackupData(wrong))
        }
        #expect(throws: UserContentBackupError.invalidFormat) {
            try UserContentBackupManager.decode(Data("not-json".utf8))
        }

        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let empty = UserContentBackup(memos: [], snippets: [], quicklinks: [], calcSheets: [])
        #expect(throws: UserContentBackupError.emptyBackup) { try fixture.manager.restore(empty) }
    }

    @Test("非法网址与重复关键词在写入前拒绝，已有内容不变")
    func contentValidationPreflightsEverything() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        _ = try fixture.manager.restore(sampleBackup())
        let before = fixture.memoStore.memos

        var unsafe = sampleBackup()
        unsafe.memos.append(Memo(text: "不能提前写入"))
        unsafe.quicklinks = [Quicklink(keyword: "bad", title: "坏网址", template: "javascript:alert(1)")]
        #expect(throws: (any Error).self) { try fixture.manager.restore(unsafe) }
        #expect(fixture.memoStore.memos == before)

        var duplicate = sampleBackup()
        duplicate.memos.append(Memo(text: "同样不能提前写入"))
        duplicate.snippets.append(Snippet(keyword: "SIG", title: "重复", content: "x"))
        #expect(throws: SnippetValidationError.duplicateKeyword("sig")) {
            try fixture.manager.restore(duplicate)
        }
        #expect(fixture.memoStore.memos == before)
    }

    @Test("超过 64 MiB 的文件在读取正文前拒绝")
    func oversizedFile() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let url = fixture.root.appendingPathComponent("large.json")
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(UserContentBackupManager.maxFileBytes + 1))
        try handle.close()
        #expect(throws: UserContentBackupError.fileTooLarge) { try fixture.manager.load(from: url) }
    }

    @Test("三类 JSON 合并写盘失败时不改内存")
    func mergeWriteFailuresDoNotCommitMemory() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let backup = sampleBackup()
        for name in ["memo-target", "snippet-target", "link-target"] {
            try FileManager.default.createDirectory(at: fixture.root.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        let memos = MemoStore(fileURL: fixture.root.appendingPathComponent("memo-target"))
        let snippets = SnippetStore(fileURL: fixture.root.appendingPathComponent("snippet-target"))
        let links = QuicklinkStore(fileURL: fixture.root.appendingPathComponent("link-target"))
        #expect(throws: (any Error).self) { try memos.merge(backup.memos) }
        #expect(throws: (any Error).self) { try snippets.merge(backup.snippets) }
        #expect(throws: (any Error).self) { try links.merge(backup.quicklinks) }
        #expect(memos.memos.isEmpty)
        #expect(snippets.snippets.isEmpty)
        #expect(links.links.isEmpty)
    }
}
