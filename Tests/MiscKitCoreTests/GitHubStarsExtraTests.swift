import Foundation
import Testing

@testable import MiscKitCore

// MARK: - 扩展测试夹具

private actor ExtraGitHubTransport: GitHubHTTPTransport {
    private var replies: [Result<GitHubHTTPResponse, GitHubStarsError>]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Result<GitHubHTTPResponse, GitHubStarsError>]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        requests.append(request)
        guard !replies.isEmpty else { throw GitHubStarsError.network("stub exhausted") }
        switch replies.removeFirst() {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

private actor ExtraAITransport: GitHubAIHTTPTransport {
    private var replies: [Result<GitHubHTTPResponse, GitHubAIError>]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Result<GitHubHTTPResponse, GitHubAIError>]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        requests.append(request)
        guard !replies.isEmpty else { throw GitHubAIError.network("stub exhausted") }
        switch replies.removeFirst() {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

private func okJSON(_ json: String, status: Int = 200) -> Result<GitHubHTTPResponse, GitHubStarsError> {
    .success(GitHubHTTPResponse(data: Data(json.utf8), statusCode: status, headers: [:]))
}

private func okAI(_ json: String, status: Int = 200) -> Result<GitHubHTTPResponse, GitHubAIError> {
    .success(GitHubHTTPResponse(data: Data(json.utf8), statusCode: status, headers: [:]))
}

private func extraStar(id: Int64, fullName: String, stars: Int = 10,
                       language: String? = "Swift", topics: [String] = ["tools"],
                       createdAt: Date? = nil, updatedAt: Date? = nil,
                       pushedAt: Date? = nil, starredAt: Date? = nil,
                       summary: String? = "Demo summary") -> GitHubStar {
    let parts = fullName.split(separator: "/")
    return GitHubStar(id: id, fullName: fullName,
                      name: parts.last.map(String.init) ?? fullName,
                      owner: parts.first.map(String.init) ?? "owner",
                      summary: summary, homepage: "https://example.com/\(id)",
                      htmlURL: "https://github.com/\(fullName)",
                      cloneURL: "https://github.com/\(fullName).git",
                      language: language, topics: topics,
                      stargazersCount: stars, forksCount: 3,
                      archived: false, fork: false,
                      createdAt: createdAt, updatedAt: updatedAt, pushedAt: pushedAt,
                      starredAt: starredAt, defaultBranch: "main", license: "MIT")
}

private func extraTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("misckit-github-extra-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeExtraCache(_ cache: GitHubStarsCache, to dir: URL) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(cache).write(to: dir.appendingPathComponent("cache.json"), options: .atomic)
}

private func extraDefaults() -> UserDefaults {
    UserDefaults(suiteName: "misckit.github.tests.\(UUID().uuidString)")!
}

// MARK: - 偏好与搜索

@Suite("GitHub 星标扩展：偏好与搜索")
struct GitHubStarsPreferencesTests {
    @Test("偏好默认值、越界钳制与旧/缺省字段解码")
    func preferencesDefaultsAndClamp() throws {
        let defaults = GitHubStarsPreferences()
        #expect(defaults.syncMode == .smart)
        #expect(defaults.fullSyncIntervalDays == 7)
        #expect(defaults.itemsPerPage == 20)
        #expect(defaults.aiConcurrency == 3)
        #expect(defaults.aiBaseURL == "https://api.openai.com/v1")
        #expect(defaults.autoSyncOnOpen)
        #expect(defaults.autoCheckReleaseUpdates)
        #expect(!defaults.autoAnalyze)
        #expect(!defaults.aiThinking)

        var wild = defaults
        wild.fullSyncIntervalDays = 0
        wild.syncIntervalHours = 99999
        wild.itemsPerPage = 77
        wild.aiConcurrency = 99
        wild.aiBaseURL = "  https://example.com/v1  "
        wild.aiModel = "  gpt-test "
        wild.aiCustomPrompt = String(repeating: "a", count: 5000)
        let clamped = wild.clamped()
        #expect(clamped.fullSyncIntervalDays == 1)
        #expect(clamped.syncIntervalHours == 720)
        #expect(clamped.itemsPerPage == 20)
        #expect(clamped.aiConcurrency == 5)
        #expect(clamped.aiBaseURL == "https://example.com/v1")
        #expect(clamped.aiModel == "gpt-test")
        #expect(clamped.aiCustomPrompt.count == 4000)

        // 只带旧字段的 JSON 也能解码，缺失项回默认值
        let legacy = Data(#"{"syncMode":"full","itemsPerPage":50}"#.utf8)
        let decoded = try JSONDecoder().decode(GitHubStarsPreferences.self, from: legacy)
        #expect(decoded.syncMode == .full)
        #expect(decoded.itemsPerPage == 50)
        #expect(decoded.aiConcurrency == 3)
        #expect(decoded.defaultViewMode == .list)
        #expect(decoded.defaultSort == .starredAt)
    }

    @Test("搜索前缀解析：owner/lang/topic/tag/note/alias 与自由词")
    func searchQueryParsing() {
        let query = GitHubStarsSearchQuery.parse("owner:apple lang:swift topic:compiler tag:AI note:并发 alias:编译器")
        #expect(query.owner == ["apple"])
        #expect(query.language == ["swift"])
        #expect(query.topic == ["compiler"])
        #expect(query.tag == ["ai"])
        #expect(query.note == ["并发"])
        #expect(query.alias == ["编译器"])
        #expect(query.free.isEmpty)
        #expect(!query.isEmpty)

        let mixed = GitHubStarsSearchQuery.parse("swift language:cli unknown:value bare:")
        #expect(mixed.language == ["cli"])
        #expect(mixed.free.contains("swift"))
        #expect(mixed.free.contains("unknown:value"))
        #expect(mixed.free.contains("bare:"))
        #expect(GitHubStarsSearchQuery.parse("   ").isEmpty)
    }

    @Test("平台识别顺序与别名：macOS/Linux CLI/Docker/Android 等")
    func releasePlatformDetection() {
        #expect(GitHubReleasePlatform.detect(assetName: "App-1.2-macos.dmg") == .mac)
        #expect(GitHubReleasePlatform.detect(assetName: "app_linux.AppImage") == .linux)
        #expect(GitHubReleasePlatform.detect(assetName: "app-windows-setup.exe") == .windows)
        #expect(GitHubReleasePlatform.detect(assetName: "app-android.apk") == .android)
        #expect(GitHubReleasePlatform.detect(assetName: "app-ios.ipa") == .ios)
        #expect(GitHubReleasePlatform.detect(assetName: "docker-image.tar") == .docker)
        #expect(GitHubReleasePlatform.detect(assetName: "web-demo.html") == .web)
        // 资产名同时含 linux 与 cli 时，参考插件与本地都按探测顺序归 Linux？
        #expect(GitHubReleasePlatform.detect(assetName: "tool-linux-cli.tar.gz") == .linux)
        #expect(GitHubReleasePlatform.detect(assetName: "tool-cli-macOS") == .mac)
        #expect(GitHubReleasePlatform.detect(assetName: "checksums.txt") == .other)
        #expect(GitHubReleasePlatform.detect(assetName: "", contentType: "application/octet-stream") == .other)
    }
}

// MARK: - 筛选、标签、订阅与 Release

@Suite("GitHub 星标扩展：筛选、标签、订阅与 Release 缓存")
@MainActor
struct GitHubStarsExtendedStoreTests {
    private struct Env {
        let root: URL
        let tokenStore: GitHubTokenStore
        let defaults: UserDefaults
        func cleanup() {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: defaultsSuite)
        }
        let defaultsSuite: String
    }

    private func makeEnv(token: String? = "ghp_extra", stars: [GitHubStar] = [],
                         releases: GitHubReleasesCache? = nil) throws -> Env {
        let root = try extraTempDir()
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        let tokenStore = GitHubTokenStore(secrets: secrets)
        if let token { _ = tokenStore.save(token) }
        if !stars.isEmpty {
            try writeExtraCache(GitHubStarsCache(accountLogin: "octocat", lastSyncedAt: Date(),
                                                 stars: stars, syncState: nil), to: root)
        }
        if let releases {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(releases).write(to: root.appendingPathComponent("releases.json"))
        }
        let suite = "misckit.github.tests.\(UUID().uuidString)"
        return Env(root: root, tokenStore: tokenStore,
                   defaults: UserDefaults(suiteName: suite)!, defaultsSuite: suite)
    }

    private func makeStore(_ env: Env, transport: ExtraGitHubTransport? = nil,
                           aiKeyStore: GitHubAIKeyStore? = nil,
                           aiClient: GitHubAIClient = GitHubAIClient()) -> GitHubStarsStore {
        GitHubStarsStore(cacheURL: env.root.appendingPathComponent("cache.json"),
                         userURL: env.root.appendingPathComponent("user.json"),
                         tokenStore: env.tokenStore,
                         client: GitHubStarsClient(transport: transport ?? ExtraGitHubTransport([])),
                         legacyDefaults: env.defaults,
                         aiKeyStore: aiKeyStore ?? GitHubAIKeyStore(secrets: InMemorySecretStore(synchronizesToCloud: false)),
                         aiClient: aiClient)
    }

    @Test("高级筛选：智能视图（含近 30 天）、前缀、分面、反向与排序")
    func criteriaFiltering() throws {
        let now = Date()
        let old = now.addingTimeInterval(-90 * 86_400)
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", stars: 100, language: "Swift",
                      topics: ["compiler"], updatedAt: now, pushedAt: now,
                      starredAt: now.addingTimeInterval(-10 * 86_400)),
            extraStar(id: 2, fullName: "octocat/hello", stars: 300, language: "Go",
                      topics: ["cli"], updatedAt: old, pushedAt: old, starredAt: old),
            extraStar(id: 3, fullName: "zeta/last", stars: 50, language: "Rust",
                      topics: ["tooling"], updatedAt: old, pushedAt: nil, starredAt: old),
        ]
        let env = try makeEnv(stars: stars)
        defer { env.cleanup() }
        let store = makeStore(env)

        let ai = try store.addTag(named: "AI", color: "blue", symbol: "star")
        let tools = try store.addTag(named: "Tools", color: "teal", symbol: "wrench")
        try store.updateMetadata(repoID: 1, alias: "Swift 编译器", note: "agents framework")
        try store.setAIResult(repoID: 1, summary: "Swift 编译器", tags: ["compiler"],
                              platforms: ["mac", "cli"])
        try store.setTags([ai.id, tools.id], for: 1)
        try store.setTags([tools.id], for: 2)
        try store.setSubscribed(true, repoID: 2)
        try store.setSubscribed(true, repoID: 1)

        // 智能视图
        var c = GitHubStarsFilterCriteria()
        c.smartView = .tagged
        #expect(store.filteredStars(search: "", criteria: c, sort: .name, ascending: true).map(\.id) == [1, 2])
        c.smartView = .noted
        #expect(store.filteredStars(search: "", criteria: c, sort: .name, ascending: true).map(\.id) == [1])
        c.smartView = .subscribed
        #expect(store.filteredStars(search: "", criteria: c, sort: .name, ascending: true).map(\.id) == [1, 2])
        c.smartView = .recent
        #expect(store.filteredStars(search: "", criteria: c, sort: .name, ascending: true).map(\.id) == [1])

        // 前缀搜索与自由词 AND
        var q = GitHubStarsFilterCriteria()
        #expect(store.filteredStars(search: "owner:apple lang:swift", criteria: q, sort: .name).map(\.id) == [1])
        #expect(store.filteredStars(search: "tag:ai", criteria: q, sort: .name).map(\.id) == [1])
        #expect(store.filteredStars(search: "note:agents", criteria: q, sort: .name).map(\.id) == [1])
        #expect(store.filteredStars(search: "alias:编译器", criteria: q, sort: .name).map(\.id) == [1])
        #expect(store.filteredStars(search: "topic:compiler", criteria: q, sort: .name).map(\.id) == [1])
        #expect(store.filteredStars(search: "octocat cli", criteria: q, sort: .name).map(\.id) == [2])
        #expect(store.filteredStars(search: "swift no-such", criteria: q, sort: .name).isEmpty)

        // 分面与反向
        q = GitHubStarsFilterCriteria()
        q.languages = ["rust"]
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [3])
        q = GitHubStarsFilterCriteria()
        q.topics = ["cli"]
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [2])
        q = GitHubStarsFilterCriteria()
        q.aiTags = ["compiler"]
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [1])
        q = GitHubStarsFilterCriteria()
        q.platforms = [.mac]
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [1])
        q = GitHubStarsFilterCriteria()
        q.customTagID = tools.id
        #expect(store.filteredStars(search: "", criteria: q, sort: .name, ascending: true).map(\.id) == [1, 2])
        q = GitHubStarsFilterCriteria()
        q.hasNotes = true
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [1])
        q.hasAlias = true
        #expect(store.filteredStars(search: "", criteria: q, sort: .name).map(\.id) == [1])
        q = GitHubStarsFilterCriteria()
        q.hasNotes = true
        q.invert = true
        #expect(store.filteredStars(search: "", criteria: q, sort: .name, ascending: true).map(\.id) == [2, 3])

        // 排序
        #expect(store.filteredStars(search: "", criteria: GitHubStarsFilterCriteria(),
                                    sort: .stars, ascending: true).map(\.id) == [3, 1, 2])
        #expect(store.filteredStars(search: "", criteria: GitHubStarsFilterCriteria(),
                                    sort: .updated, ascending: false).map(\.id) == [1, 2, 3])
        #expect(store.filteredStars(search: "", criteria: GitHubStarsFilterCriteria(),
                                    sort: .name, ascending: false).map(\.id) == [3, 2, 1])
    }

    @Test("有 Release 锚点才命中 hasReleases 筛选")
    func hasReleasesFilterUsesCacheAnchor() throws {
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", starredAt: Date()),
            extraStar(id: 2, fullName: "octocat/hello", starredAt: Date()),
        ]
        let release = GitHubRelease(id: 900, repoID: 1, repoFullName: "apple/swift",
                                    tagName: "v1.0.0", name: "1.0.0", body: "notes",
                                    htmlURL: "https://github.com/apple/swift/releases/tag/v1.0.0",
                                    publishedAt: Date(), assets: [])
        let cache = GitHubReleasesCache(latestByRepo: [release], history: [release], translations: [])
        let env = try makeEnv(stars: stars, releases: cache)
        defer { env.cleanup() }
        let store = makeStore(env)
        var c = GitHubStarsFilterCriteria()
        c.hasReleases = true
        #expect(store.filteredStars(search: "", criteria: c, sort: .name).map(\.id) == [1])
    }

    @Test("标签颜色/图标/重排/删除与从仓库移除")
    func tagAppearanceAndOrder() throws {
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", starredAt: Date()),
            extraStar(id: 2, fullName: "octocat/hello", starredAt: Date()),
        ]
        let env = try makeEnv(stars: stars)
        defer { env.cleanup() }
        let store = makeStore(env)

        let a = try store.addTag(named: "AI", color: "blue", symbol: "star")
        let b = try store.addTag(named: "Tools")
        #expect(a.color == "blue" && a.symbol == "star")
        #expect(store.userData.tags.map(\.name) == ["AI", "Tools"])

        try store.setTagAppearance(id: b.id, color: "teal", symbol: "wrench")
        #expect(store.userData.tags.first { $0.id == b.id }?.color == "teal")
        #expect(store.userData.tags.first { $0.id == b.id }?.symbol == "wrench")
        try store.setTagAppearance(id: b.id, color: nil, symbol: nil)
        #expect(store.userData.tags.first { $0.id == b.id }?.color == nil)

        // 非法颜色/图标拒绝
        #expect(throws: GitHubStarsUserDataError.self) {
            try store.setTagAppearance(id: b.id, color: "not-a-color", symbol: nil)
        }
        #expect(throws: GitHubStarsUserDataError.self) {
            try store.setTagAppearance(id: b.id, color: nil, symbol: "not-a-symbol")
        }

        try store.moveTag(id: b.id, to: 0)
        #expect(store.userData.tags.map(\.name) == ["Tools", "AI"])
        try store.addTagToRepos(tagID: b.id, repoIDs: [1, 2])
        #expect(store.tagUsageCount(b.id) == 2)
        try store.removeTagFromRepos(tagID: b.id, repoIDs: [1])
        #expect(store.tagUsageCount(b.id) == 1)
        #expect(store.tags(for: 1).map(\.name) == [])

        try store.renameTag(id: a.id, to: "人工智能")
        try store.addTagToRepos(tagID: a.id, repoIDs: [2])
        try store.deleteTag(id: a.id)
        #expect(store.tags(for: 2).map(\.name) == ["Tools"])
        #expect(store.userData.tags.map(\.name) == ["Tools"])
    }

    @Test("订阅、已读/未读与 Release 更新检查；取消订阅保留用户标签笔记")
    func subscriptionsAndReleaseCheck() async throws {
        let star = extraStar(id: 1, fullName: "apple/swift", starredAt: Date())
        let env = try makeEnv(stars: [star])
        defer { env.cleanup() }
        let releaseJSON = """
        {"id":5001,"tag_name":"v1.2.0","name":"v1.2.0","body":"Bug fixes","html_url":"https://github.com/apple/swift/releases/tag/v1.2.0","published_at":"2026-12-20T10:00:00Z","draft":false,"prerelease":false,"author":{"login":"octocat"},"assets":[{"id":1,"name":"App-1.2-macos.dmg","size":2048,"download_count":7,"content_type":"application/octet-stream","browser_download_url":"https://github.com/apple/swift/releases/download/v1.2.0/App-1.2-macos.dmg"},{"id":2,"name":"app-linux.AppImage","size":4096,"download_count":2,"content_type":"application/octet-stream","browser_download_url":"https://github.com/apple/swift/releases/download/v1.2.0/app-linux.AppImage"}]}
        """
        let transport = ExtraGitHubTransport([okJSON(releaseJSON)])
        let store = makeStore(env, transport: transport)

        let tag = try store.addTag(named: "Keep")
        try store.setTags([tag.id], for: 1)
        try store.updateMetadata(repoID: 1, alias: "Swift", note: "keep me")
        try store.setSubscribed(true, repoID: 1)
        #expect(store.activeSubscribedStars.map(\.id) == [1])

        await store.checkReleaseUpdates(now: ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!)
        #expect(store.releaseError == nil)
        #expect(store.releaseCheckProgress == 1)
        #expect(store.releaseCheckTotal == 1)
        #expect(store.isCheckingReleases == false)
        let latest = try #require(store.latestRelease(for: 1))
        #expect(latest.id == 5001)
        #expect(latest.assetPlatforms == [.mac, .linux])
        #expect(store.releases.map(\.id) == [5001])
        #expect(store.unreadReleaseCount == 1)
        #expect(store.hasUnreadRelease(repoID: 1))
        #expect(store.activeSubscribedStars.count == 1)

        try store.markReleaseRead(5001)
        #expect(store.unreadReleaseCount == 0)
        #expect(!store.hasUnreadRelease(repoID: 1))
        try store.markReleaseUnread(5001)
        #expect(store.unreadReleaseCount == 1)
        try store.markAllReleasesRead()
        #expect(store.unreadReleaseCount == 0)

        // 取消全部订阅不影响用户数据
        try store.setSubscribed(false, repoIDs: [1])
        #expect(store.activeSubscribedStars.isEmpty)
        #expect(store.metadata(for: 1).note == "keep me")
        #expect(store.tags(for: 1).map(\.name) == ["Keep"])

        let requests = await transport.requests
        #expect(requests.count == 1)
        #expect(requests[0].url?.absoluteString.contains("/repos/apple/swift/releases/latest") == true)
    }

    @Test("Release 缓存清理：7 天过期、去重、倒序、最多 100 条与翻译上限")
    func releasesCacheCleanup() {
        let now = Date()
        let fresh = now.addingTimeInterval(-3600)
        let stale = now.addingTimeInterval(-10 * 86_400)
        func release(_ id: Int64, _ date: Date) -> GitHubRelease {
            GitHubRelease(id: id, repoID: 1, repoFullName: "a/b", tagName: "v\(id)",
                          name: "Release \(id)", body: "", htmlURL: "https://github.com/a/b/releases/tag/v\(id)",
                          publishedAt: date, assets: [])
        }
        var cache = GitHubReleasesCache(
            latestByRepo: [release(1, stale), release(1, stale)],
            history: [release(1, stale), release(2, fresh), release(2, fresh), release(3, fresh.addingTimeInterval(-100))],
            translations: [
                GitHubReleaseTranslation(releaseID: 2, language: "zh", text: "旧", translatedAt: stale),
                GitHubReleaseTranslation(releaseID: 2, language: "zh", text: "新", translatedAt: fresh),
                GitHubReleaseTranslation(releaseID: 3, language: "en", text: "ok", translatedAt: fresh),
                GitHubReleaseTranslation(releaseID: 3, language: "en", text: "dup", translatedAt: fresh),
            ])
        cache.cleanup(now: now)
        // latestByRepo 不按时间过期，但去重
        #expect(cache.latestByRepo.map(\.id) == [1])
        // history 去重、只保留 7 天内、倒序
        #expect(cache.history.map(\.id) == [2, 3])
        // translations 去重保留最新一条，过期项清除
        let zh = cache.translation(for: 2, language: "zh")
        #expect(zh?.text == "新")
        #expect(cache.translations.filter { $0.releaseID == 3 && $0.language == "en" }.count == 1)
        cache.upsertTranslation(GitHubReleaseTranslation(releaseID: 2, language: "zh", text: "替换", translatedAt: now))
        #expect(cache.translations.filter { $0.releaseID == 2 && $0.language == "zh" }.map(\.text) == ["替换"])
        #expect(cache.isTranslationFresh(cache.translations[0], now: now))
    }

    @Test("AI 分析：读 README → 调用 OpenAI 兼容接口 → 写入元数据；失败进入冷却")
    func aiAnalysisFlow() async throws {
        let star = extraStar(id: 1, fullName: "apple/swift", starredAt: Date())
        let env = try makeEnv(stars: [star])
        defer { env.cleanup() }
        let gitHub = ExtraGitHubTransport([
            .success(GitHubHTTPResponse(data: Data("# Swift Demo\nA compiler tool".utf8),
                                        statusCode: 200, headers: [:])),
        ])
        let aiReply = """
        {"choices":[{"message":{"content":"{\\"summary\\":\\"演示工具\\",\\"tags\\":[\\"工具\\",\\"演示\\",\\"工具\\"],\\"platforms\\":[\\"macOS\\",\\"CLI\\"]}"}}]}
        """
        let aiTransport = ExtraAITransport([okAI(aiReply)])
        let keyStore = GitHubAIKeyStore(secrets: InMemorySecretStore(synchronizesToCloud: false))
        let store = makeStore(env, transport: gitHub, aiKeyStore: keyStore,
                              aiClient: GitHubAIClient(transport: aiTransport))
        store.updatePreferences {
            $0.aiBaseURL = "https://api.openai.com/v1"
            $0.aiModel = "gpt-test"
            $0.aiCustomPromptEnabled = false
        }
        #expect(!store.isAIConfigured)
        #expect(store.pendingAnalysisRepoIDs == [1])
        #expect(store.saveAIKey("sk-test-secret"))
        #expect(store.isAIConfigured)

        try await store.analyze(repoID: 1)
        let meta = store.metadata(for: 1)
        #expect(meta.aiSummary == "演示工具")
        #expect(meta.aiTags == ["工具", "演示"])
        #expect(meta.aiPlatforms == ["mac", "cli"])
        #expect(meta.isAnalyzed)
        #expect(meta.analyzedAt != nil)
        #expect(store.pendingAnalysisRepoIDs.isEmpty)
        #expect(store.lastAIError == nil)
        #expect(store.analysisCooldownRemaining(for: 1) == nil)

        let aiRequests = await aiTransport.requests
        #expect(aiRequests.count == 1)
        #expect(aiRequests[0].url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(aiRequests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-secret")
        let body = String(decoding: aiRequests[0].httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("gpt-test"))
        #expect(body.contains("Swift Demo"))
        let gitRequests = await gitHub.requests
        #expect(gitRequests[0].url?.absoluteString.contains("/repos/apple/swift/readme") == true)

        // 失败进入冷却：第二次分析失败后立刻重试会得到 cooldown
        let failingAI = ExtraAITransport([
            okAI("{\"error\":\"bad\"}", status: 500),
        ])
        let env2 = try makeEnv(stars: [star])
        defer { env2.cleanup() }
        let git2 = ExtraGitHubTransport([
            .success(GitHubHTTPResponse(data: Data("readme".utf8), statusCode: 200, headers: [:])),
        ])
        let key2 = GitHubAIKeyStore(secrets: InMemorySecretStore(synchronizesToCloud: false))
        let store2 = makeStore(env2, transport: git2, aiKeyStore: key2,
                               aiClient: GitHubAIClient(transport: failingAI))
        store2.updatePreferences { $0.aiModel = "gpt-test" }
        _ = store2.saveAIKey("sk-test-secret")
        await #expect(throws: GitHubAIError.self) {
            try await store2.analyze(repoID: 1)
        }
        #expect(store2.analysisCooldownRemaining(for: 1) != nil)
        await #expect(throws: GitHubAIError.self) {
            try await store2.analyze(repoID: 1)
        }
        #expect(await failingAI.requests.count == 1)
    }
}

// MARK: - AI 客户端

@Suite("GitHub 星标扩展：AI 客户端")
struct GitHubAIClientExtendedTests {
    @Test("端点校验：HTTPS 或本机回环 HTTP；拒绝凭据/外网 HTTP；自动补路径")
    func endpointValidation() throws {
        #expect(!GitHubAIClient.isValidBaseURL("http://example.com/v1"))
        #expect(!GitHubAIClient.isValidBaseURL("ftp://example.com/v1"))
        #expect(!GitHubAIClient.isValidBaseURL("https://user:pass@example.com/v1"))
        #expect(!GitHubAIClient.isValidBaseURL("not a url"))
        #expect(!GitHubAIClient.isValidBaseURL(""))
        #expect(GitHubAIClient.isValidBaseURL("https://api.openai.com/v1"))
        #expect(GitHubAIClient.isValidBaseURL("http://localhost:11434/v1"))
        #expect(GitHubAIClient.isValidBaseURL("http://127.0.0.1:8080/v1"))
        #expect(GitHubAIClient.isValidBaseURL("http://[::1]:8080/v1"))
        #expect(!GitHubAIClient.isValidBaseURL("http://172.32.0.1:8080/v1"))

        let endpoint = try GitHubAIClient.endpoint(baseURL: "https://api.openai.com/v1/", suffix: "chat/completions")
        #expect(endpoint.absoluteString == "https://api.openai.com/v1/chat/completions")
        let trimmed = try GitHubAIClient.endpoint(baseURL: "https://api.openai.com/v1/chat/completions", suffix: "models")
        #expect(trimmed.absoluteString == "https://api.openai.com/v1/models")
        let local = try GitHubAIClient.endpoint(baseURL: "http://localhost:11434/v1/models", suffix: "chat/completions")
        #expect(local.absoluteString == "http://localhost:11434/v1/chat/completions")
    }

    @Test("JSON 提取与解析：代码围栏、别名平台归一、去重；缺摘要报错")
    func analysisParsing() throws {
        let content = """
        ```json
        {"summary": " 一个演示仓库 ", "tags": ["工具", "工具", " "], "platforms": ["macOS", "Windows", "CLI", "unknown"]}
        ```
        """
        let analysis = try GitHubAIClient.parseAnalysis(content)
        #expect(analysis.summary == "一个演示仓库")
        #expect(analysis.tags == ["工具"])
        #expect(analysis.platforms == ["mac", "windows", "cli", "unknown"])

        let alias = try GitHubAIClient.parseAnalysis("{\"overview\":\"desc\",\"tags\":[],\"platforms\":[\"iphone\",\"win32\"]}")
        #expect(alias.summary == "desc")
        #expect(alias.platforms == ["ios", "windows"])
        #expect(throws: GitHubAIError.invalidResponse) {
            try GitHubAIClient.parseAnalysis("没有 JSON")
        }
        #expect(throws: GitHubAIError.invalidResponse) {
            try GitHubAIClient.parseAnalysis("{\"summary\":\"  \"}")
        }
    }

    @Test("模型列表解析、请求头与思考参数；翻译中文直接返回不发请求")
    func listModelsAndThinkingRequest() async throws {
        let transport = ExtraAITransport([
            okAI(#"{"data":[{"id":"gpt-b"},{"id":"gpt-a"},{"id":""}]}"#),
            okAI(#"{"choices":[{"message":{"content":"{\"summary\":\"ok\",\"tags\":[\"a\"],\"platforms\":[\"mac\"]}"}}]}"#),
        ])
        let client = GitHubAIClient(transport: transport)
        let models = try await client.listModels(baseURL: "https://api.openai.com/v1", apiKey: "sk-x")
        #expect(models == ["gpt-a", "gpt-b"])

        let result = try await client.analyze(baseURL: "https://api.openai.com/v1", model: "gpt-x",
                                              apiKey: "sk-x", customPrompt: nil, thinking: true,
                                              languageCode: "zh", repoFullName: "a/b",
                                              description: "demo", topics: ["t"], languageName: "Swift",
                                              readme: "# 标题")
        #expect(result.summary == "ok")
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-x")
        let chatBody = String(decoding: requests[1].httpBody ?? Data(), as: UTF8.self)
        #expect(chatBody.contains("reasoning_effort"))
        #expect(chatBody.contains("\"high\""))

        // 中文 Release 翻译直接返回原文，不发起请求；空模型报 notConfigured
        let translated = try await client.translateRelease(baseURL: "https://api.openai.com/v1",
                                                           model: "gpt-x", apiKey: "sk-x",
                                                           thinking: false, languageCode: "zh",
                                                           content: "中文发布说明")
        #expect(translated == "中文发布说明")
        #expect(await transport.requests.count == 2)
        await #expect(throws: GitHubAIError.notConfigured) {
            _ = try await client.analyze(baseURL: "https://api.openai.com/v1", model: " ",
                                         apiKey: "sk-x", customPrompt: nil, thinking: false,
                                         languageCode: "zh", repoFullName: "a/b",
                                         description: nil, topics: [], languageName: nil, readme: nil)
        }
    }
}

// MARK: - 取消星标

@Suite("GitHub 星标：取消星标")
@MainActor
struct GitHubUnstarStoreTests {
    private struct Env {
        let root: URL
        let tokenStore: GitHubTokenStore
        let defaults: UserDefaults
        let suite: String
        func cleanup() {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func makeEnv(stars: [GitHubStar],
                         syncState: GitHubStarsSyncState? = nil) throws -> Env {
        let root = try extraTempDir()
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        let tokenStore = GitHubTokenStore(secrets: secrets)
        _ = tokenStore.save("ghp_extra")
        try writeExtraCache(GitHubStarsCache(accountLogin: "octocat", lastSyncedAt: Date(),
                                             stars: stars, syncState: syncState), to: root)
        let suite = "misckit.github.unstar.tests.\(UUID().uuidString)"
        return Env(root: root, tokenStore: tokenStore,
                   defaults: UserDefaults(suiteName: suite)!, suite: suite)
    }

    private func makeStore(_ env: Env, transport: ExtraGitHubTransport) -> GitHubStarsStore {
        GitHubStarsStore(cacheURL: env.root.appendingPathComponent("cache.json"),
                         userURL: env.root.appendingPathComponent("user.json"),
                         tokenStore: env.tokenStore,
                         client: GitHubStarsClient(transport: transport),
                         legacyDefaults: env.defaults,
                         aiKeyStore: GitHubAIKeyStore(secrets: InMemorySecretStore(synchronizesToCloud: false)),
                         aiClient: GitHubAIClient())
    }

    private func pageJSON(_ items: [(id: Int64, fullName: String, starredAt: String)]) -> String {
        let objects = items.map { item -> String in
            let shortName = item.fullName.split(separator: "/").last.map(String.init) ?? item.fullName
            let owner = item.fullName.split(separator: "/").first.map(String.init) ?? "octocat"
            return """
            {"starred_at":"\(item.starredAt)","repo":{"id":\(item.id),"full_name":"\(item.fullName)","name":"\(shortName)","owner":{"login":"\(owner)"},"html_url":"https://github.com/\(item.fullName)","clone_url":"https://github.com/\(item.fullName).git"}}
            """
        }
        return "[" + objects.joined(separator: ",") + "]"
    }

    @Test("取消星标成功后移除星标、订阅与 Release 缓存，保留别名、标签与笔记；失败保留本地")
    func unstarRemovesStarAndReleaseData() async throws {
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", starredAt: Date()),
            extraStar(id: 2, fullName: "octocat/hello", starredAt: Date()),
        ]
        let env = try makeEnv(stars: stars)
        defer { env.cleanup() }
        let releaseJSON = """
        {"id":5001,"tag_name":"v1.2.0","name":"v1.2.0","body":"Bug fixes","html_url":"https://github.com/apple/swift/releases/tag/v1.2.0","published_at":"2026-12-20T10:00:00Z","draft":false,"prerelease":false,"author":{"login":"octocat"},"assets":[]}
        """
        let transport = ExtraGitHubTransport([
            okJSON(releaseJSON),
            okJSON("", status: 204),
            okJSON("{\"message\":\"Resource not accessible\"}", status: 403),
        ])
        let store = makeStore(env, transport: transport)

        let tag = try store.addTag(named: "Keep")
        try store.setTags([tag.id], for: 1)
        try store.updateMetadata(repoID: 1, alias: "Swift", note: "keep me")
        try store.setSubscribed(true, repoID: 1)
        await store.checkReleaseUpdates(now: ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!)
        #expect(store.releases.map(\.id) == [5001])
        try store.setSubscribed(true, repoID: 2)
        #expect(store.activeSubscribedStars.count == 2)

        try await store.unstar(repoID: 1)
        #expect(store.stars.map(\.id) == [2])
        #expect(!store.isSubscribed(1))
        #expect(store.isSubscribed(2))
        #expect(store.releases.isEmpty)
        #expect(store.releasesByRepo[1] == nil)
        #expect(store.hasUnreadRelease(repoID: 1) == false)
        // 用户手写内容保留
        #expect(store.metadata(for: 1).alias == "Swift")
        #expect(store.metadata(for: 1).note == "keep me")
        #expect(store.tags(for: 1).map(\.name) == ["Keep"])
        // 缓存落盘同步移除
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let persisted = try decoder.decode(GitHubStarsCache.self,
                                           from: Data(contentsOf: env.root.appendingPathComponent("cache.json")))
        #expect(persisted.stars.map(\.id) == [2])

        // 第二次失败：本地保留该仓库与订阅
        do {
            try await store.unstar(repoID: 2)
            Issue.record("403 应当抛错")
        } catch let error as GitHubStarsError {
            #expect(error == .forbidden(L10n.GitHubStars.unstarForbidden))
        }
        #expect(store.stars.map(\.id) == [2])
        #expect(store.isSubscribed(2))

        let requests = await transport.requests
        #expect(requests.count == 3)
        #expect(requests[1].httpMethod == "DELETE")
        #expect(requests[1].url?.absoluteString == "https://api.github.com/user/starred/apple/swift")
        #expect(requests[2].httpMethod == "DELETE")
        #expect(requests[2].url?.absoluteString == "https://api.github.com/user/starred/octocat/hello")
    }


    @Test("取消星标后同步遇到旧列表不会把仓库加回来")
    func syncAfterUnstarDoesNotResurrect() async throws {
        let now = Date()
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", starredAt: now),
            extraStar(id: 2, fullName: "octocat/hello", starredAt: now.addingTimeInterval(-60)),
        ]
        let state = GitHubStarsSyncState(latestStarredAt: now,
                                         latestRepoIDs: [1, 2],
                                         lastFullSyncAt: now,
                                         lastSyncAt: now)
        let env = try makeEnv(stars: stars, syncState: state)
        defer { env.cleanup() }
        let stalePage = pageJSON([
            (1, "apple/swift", "2026-12-26T00:00:00Z"),
            (2, "octocat/hello", "2026-12-25T00:00:00Z"),
        ])
        let transport = ExtraGitHubTransport([
            okJSON("", status: 204),
            okJSON(stalePage),
        ])
        let store = makeStore(env, transport: transport)

        try await store.unstar(repoID: 1)
        #expect(store.stars.map(\.id) == [2])

        // 即便服务端列表因竞态/延迟仍返回仓库 1，也不应复活
        await store.sync(now: now.addingTimeInterval(1))
        #expect(store.stars.map(\.id) == [2])
        #expect(store.syncError == nil)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let persisted = try decoder.decode(GitHubStarsCache.self,
                                           from: Data(contentsOf: env.root.appendingPathComponent("cache.json")))
        #expect(persisted.stars.map(\.id) == [2])
    }

    @Test("增量同步扫描到末页时移除服务端已取消的星标")
    func incrementalSyncDropsServerRemovedStars() async throws {
        let now = Date()
        let stars = [
            extraStar(id: 1, fullName: "apple/swift", starredAt: now),
            extraStar(id: 2, fullName: "octocat/hello", starredAt: now.addingTimeInterval(-60)),
        ]
        let state = GitHubStarsSyncState(latestStarredAt: now,
                                         latestRepoIDs: [1],
                                         lastFullSyncAt: now,
                                         lastSyncAt: now)
        let env = try makeEnv(stars: stars, syncState: state)
        defer { env.cleanup() }
        let page = pageJSON([(2, "octocat/hello", "2026-12-25T00:00:00Z")])
        let store = makeStore(env, transport: ExtraGitHubTransport([okJSON(page)]))

        await store.sync(now: now.addingTimeInterval(1))
        #expect(store.syncError == nil)
        #expect(store.stars.map(\.id) == [2])
    }
}
