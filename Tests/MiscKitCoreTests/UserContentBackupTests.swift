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
    let githubStore: GitHubStarsStore
    let githubTokenStore: GitHubTokenStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-user-content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "misckit-user-content-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        memoStore = MemoStore(fileURL: root.appendingPathComponent("memos.json"))
        snippetStore = SnippetStore(fileURL: root.appendingPathComponent("snippets.json"))
        quicklinkStore = QuicklinkStore(fileURL: root.appendingPathComponent("quicklinks.json"))
        calcStore = CalcStore(
            storage: FeatureStorage(id: .calc, directory: root.appendingPathComponent("calc", isDirectory: true)),
            legacyDefaults: defaults)
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        githubTokenStore = GitHubTokenStore(secrets: secrets)
        _ = githubTokenStore.save("ghp_backup_secret_token")

        let cacheURL = root.appendingPathComponent("github-cache.json")
        let userURL = root.appendingPathComponent("github-user.json")
        let cachedStar = GitHubStar(id: 99, fullName: "octocat/cached-only-repo",
                                    name: "cached-only-repo", owner: "octocat",
                                    summary: "cache should never enter backup",
                                    htmlURL: "https://github.com/octocat/cached-only-repo",
                                    cloneURL: "https://github.com/octocat/cached-only-repo.git",
                                    language: "Swift", topics: [], stargazersCount: 1,
                                    forksCount: 0, archived: false, fork: false,
                                    pushedAt: nil, starredAt: nil,
                                    defaultBranch: "main", license: nil)
        let cache = GitHubStarsCache(accountLogin: "octocat",
                                     lastSyncedAt: Date(timeIntervalSince1970: 1_760_000_000),
                                     stars: [cachedStar])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(cache).write(to: cacheURL, options: .atomic)

        githubStore = GitHubStarsStore(cacheURL: cacheURL, userURL: userURL,
                                       tokenStore: githubTokenStore)
    }

    func sampleGitHubUserData() -> GitHubStarsUserData {
        let tagID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        return GitHubStarsUserData(
            tags: [GitHubStarTag(id: tagID, name: "AI", createdAt: date)],
            metadata: [GitHubStarMetadata(repoID: 42, alias: "Swift 编译器",
                                          note: "关注并发与宏", tagIDs: [tagID],
                                          updatedAt: date)]
        )
    }

    var manager: UserContentBackupManager {
        UserContentBackupManager(memoStore: memoStore, snippetStore: snippetStore,
                                 quicklinkStore: quicklinkStore, calcStore: calcStore,
                                 githubStarsStore: githubStore)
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
        quicklinks: [Quicklink(id: linkID, keyword: "git", title: "GitHub",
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
        #expect(decoded.version == UserContentBackup.currentVersion)
        #expect(decoded.version == 2)
        #expect(decoded.githubStars.isEmpty)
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
        let localLink = Quicklink(keyword: "git", title: "本机网址", template: "https://example.com")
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
        let previewCounts: [Int] = [preview.memos, preview.snippets, preview.quicklinks,
                                    preview.calcSheets, preview.githubStars]
        #expect(previewCounts == [1, 1, 1, 1, 0])
        let report = try fixture.manager.restore(incoming)
        let addedCounts: [Int] = [report.memos.added, report.snippets.added,
                                  report.quicklinks.added, report.calcSheets.added]
        #expect(addedCounts == [1, 1, 1, 1])
        #expect(fixture.memoStore.memo(id: localMemo.id)?.text == "本机备忘")
        #expect(fixture.snippetStore.snippet(keyword: "sig")?.title == "本机片段")
        #expect(fixture.quicklinkStore.link(keyword: "git")?.title == "本机网址")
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

    @Test("恢复备份时跳过与功能入口词冲突的片段和网址，其他内容照常合并")
    func mergeSkipsKeywordConflicts() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        var backup = sampleBackup()
        backup.snippets = [
            Snippet(keyword: "file", title: "抢文件词", content: "x"),
            Snippet(keyword: "sig", title: "正常片段", content: "ok"),
        ]
        backup.quicklinks = [
            Quicklink(keyword: "app", title: "抢应用词", template: "https://example.com"),
            Quicklink(keyword: "docs", title: "正常网址", template: "https://example.com/{q}"),
        ]
        let report = try fixture.manager.restore(backup)
        #expect(report.snippets == UserContentMergeResult(added: 1, skipped: 1))
        #expect(report.quicklinks == UserContentMergeResult(added: 1, skipped: 1))
        #expect(fixture.snippetStore.snippets.map(\.keyword) == ["sig"])
        #expect(fixture.quicklinkStore.links.map(\.keyword) == ["docs"])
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

    @Test("GitHub 标签、别名、笔记进入备份并可合并；Token 与仓库缓存永不进备份")
    func githubUserDataRoundTripAndExclusion() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let githubData = fixture.sampleGitHubUserData()
        _ = try fixture.githubStore.merge(githubData)
        #expect(fixture.githubStore.stars.count == 1)

        let data = try fixture.manager.exportData(appVersion: "1.3.2a")
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("AI"))
        #expect(text.contains("Swift 编译器"))
        #expect(text.contains("关注并发与宏"))
        #expect(!text.contains("ghp_backup_secret_token"))
        #expect(!text.contains("cached-only-repo"))
        #expect(!text.contains("cache.json"))

        let decoded = try UserContentBackupManager.decode(data)
        #expect(decoded.version == 2)
        #expect(decoded.githubStars == githubData)
        #expect(decoded.githubStars.tags.map(\.name) == ["AI"])
        #expect(decoded.githubStars.metadata.first?.alias == "Swift 编译器")

        let target = try UserContentFixture()
        defer { target.cleanup() }
        let report = try target.manager.restore(decoded)
        #expect(report.githubStars.added == 2)
        #expect(target.githubStore.userData == githubData)
        #expect(target.githubStore.metadata(for: 42).note == "关注并发与宏")
        let preview = target.manager.preview(decoded)
        #expect(preview.githubStars == 0)
        #expect(preview.total == 0)
        #expect(try target.manager.restore(decoded).totalAdded == 0)
    }

    @Test("v1 备份仍可读取与恢复；v1 不允许夹带 GitHub 用户数据")
    func v1BackwardCompatibility() throws {
        let fixture = try UserContentFixture()
        defer { fixture.cleanup() }
        let v1Data = try rawBackupData(sampleBackup())
        var object = try #require(try JSONSerialization.jsonObject(with: v1Data) as? [String: Any])
        object["version"] = 1
        object.removeValue(forKey: "githubStars")
        let legacyData = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let decoded = try UserContentBackupManager.decode(legacyData)
        #expect(decoded.version == 1)
        #expect(decoded.githubStars.isEmpty)
        #expect(decoded.memos.count == 1)
        #expect(try fixture.manager.restore(decoded).totalAdded == 4)

        let withGitHub = UserContentBackup(
            createdAt: Date(timeIntervalSince1970: 1_760_000_000),
            appVersion: "1.3.2a",
            memos: [], snippets: [], quicklinks: [], calcSheets: [],
            githubStars: fixture.sampleGitHubUserData()
        )
        var v1WithGitHub = withGitHub
        v1WithGitHub.version = 1
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let badData = try encoder.encode(v1WithGitHub)
        #expect(throws: UserContentBackupError.invalidContent("githubStars")) {
            try UserContentBackupManager.decode(badData)
        }
    }

    @Test("v2 备份中的非法 GitHub 标签/引用会被拒绝")
    func githubBackupValidation() throws {
        var badTags = GitHubStarsUserData(tags: [
            GitHubStarTag(name: "AI"), GitHubStarTag(name: "ai"),
        ])
        var backup = sampleBackup()
        backup.githubStars = badTags
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        #expect(throws: UserContentBackupError.invalidContent("githubStars")) {
            try UserContentBackupManager.decode(try encoder.encode(backup))
        }

        badTags = GitHubStarsUserData(tags: [], metadata: [
            GitHubStarMetadata(repoID: 1, tagIDs: [UUID()]),
        ])
        backup.githubStars = badTags
        #expect(throws: UserContentBackupError.invalidContent("githubStars")) {
            try UserContentBackupManager.decode(try encoder.encode(backup))
        }
    }
}
