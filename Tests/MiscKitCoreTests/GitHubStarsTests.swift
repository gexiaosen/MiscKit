import Foundation
import Testing

@testable import MiscKitCore

private struct StubRequest: Sendable {
    let url: String
    let method: String?
    let headers: [String: String]

    init(_ request: URLRequest) {
        url = request.url?.absoluteString ?? ""
        method = request.httpMethod
        headers = request.allHTTPHeaderFields ?? [:]
    }
}

private enum StubReply: Sendable {
    case response(GitHubHTTPResponse)
    case failure(GitHubStarsError)
    case cancelled
}

private actor StubGitHubTransport: GitHubHTTPTransport {
    private var replies: [StubReply]
    private(set) var requests: [StubRequest] = []

    init(_ replies: [StubReply]) {
        self.replies = replies
    }

    func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        requests.append(StubRequest(request))
        guard !replies.isEmpty else {
            throw GitHubStarsError.network("stub exhausted")
        }
        switch replies.removeFirst() {
        case .response(let response):
            return response
        case .failure(let error):
            throw error
        case .cancelled:
            throw CancellationError()
        }
    }
}

private actor ProgressRecorder {
    private(set) var values: [Int] = []
    func append(_ value: Int) { values.append(value) }
}

private func jsonReply(_ json: String, status: Int = 200,
                       headers: [String: String] = [:]) -> StubReply {
    .response(GitHubHTTPResponse(data: Data(json.utf8), statusCode: status, headers: headers))
}

private func starItemJSON(id: Int,
                          fullName: String,
                          owner: String? = nil,
                          summary: String? = "A useful repo",
                          language: String? = "Swift",
                          stars: Int = 42,
                          archived: Bool = false,
                          fork: Bool = false,
                          starredAt: String? = "2026-01-02T03:04:05Z",
                          pushedAt: String? = "2026-01-01T00:00:00Z",
                          topics: [String] = ["agent", "tools"],
                          license: String? = "MIT") -> String {
    let shortName = fullName.split(separator: "/").last.map(String.init) ?? fullName
    let ownerName = owner ?? (fullName.split(separator: "/").first.map(String.init) ?? "octocat")
    let summaryJSON = summary.map { "\"\($0)\"" } ?? "null"
    let languageJSON = language.map { "\"\($0)\"" } ?? "null"
    let starredJSON = starredAt.map { "\"\($0)\"" } ?? "null"
    let pushedJSON = pushedAt.map { "\"\($0)\"" } ?? "null"
    let licenseJSON = license.map { "{\"spdx_id\":\"\($0)\",\"name\":\"\($0) License\"}" } ?? "null"
    let topicsJSON = "[" + topics.map { "\"\($0)\"" }.joined(separator: ",") + "]"
    return """
    {
      "starred_at": \(starredJSON),
      "repo": {
        "id": \(id),
        "full_name": "\(fullName)",
        "name": "\(shortName)",
        "owner": {"login": "\(ownerName)"},
        "description": \(summaryJSON),
        "html_url": "https://github.com/\(fullName)",
        "clone_url": "https://github.com/\(fullName).git",
        "language": \(languageJSON),
        "topics": \(topicsJSON),
        "stargazers_count": \(stars),
        "forks_count": 7,
        "archived": \(archived),
        "fork": \(fork),
        "pushed_at": \(pushedJSON),
        "default_branch": "main",
        "license": \(licenseJSON)
      }
    }
    """
}

private func pageJSON(_ items: [String]) -> String {
    "[" + items.joined(separator: ",") + "]"
}

private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("misckit-github-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeCache(_ cache: GitHubStarsCache, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(cache).write(to: url, options: .atomic)
}

private func sampleStar(id: Int64, fullName: String, stars: Int = 10,
                        starredAt: Date?, pushedAt: Date? = nil,
                        summary: String? = nil) -> GitHubStar {
    GitHubStar(id: id, fullName: fullName, name: fullName.split(separator: "/").last.map(String.init) ?? fullName,
               owner: fullName.split(separator: "/").first.map(String.init) ?? "owner",
               summary: summary, htmlURL: "https://github.com/\(fullName)",
               cloneURL: "https://github.com/\(fullName).git", language: "Swift",
               topics: ["topic"], stargazersCount: stars, forksCount: 1,
               archived: false, fork: false, pushedAt: pushedAt, starredAt: starredAt,
               defaultBranch: "main", license: "MIT")
}

// MARK: - Client

@Suite("GitHub 星标 API 客户端")
struct GitHubStarsClientTests {
    @Test("请求带 Bearer、star media type 与 API 版本，并解析仓库字段")
    func fetchParsesFieldsAndHeaders() async throws {
        let payload = pageJSON([
            starItemJSON(id: 1, fullName: "apple/swift", summary: "The Swift language", stars: 123,
                         archived: true, fork: true, topics: ["compiler"], license: "Apache-2.0"),
            starItemJSON(id: 2, fullName: "octocat/hello", summary: nil, language: nil, stars: 9,
                         starredAt: nil, pushedAt: nil, topics: [], license: nil),
        ])
        let transport = StubGitHubTransport([jsonReply(payload)])
        let client = GitHubStarsClient(transport: transport)
        let stars = try await client.fetchStarred(token: "ghp_test_token")

        let requests = await transport.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.url.contains("https://api.github.com/user/starred"))
        #expect(request.url.contains("per_page=100"))
        #expect(request.url.contains("page=1"))
        #expect(request.method == "GET")
        #expect(request.headers["Authorization"] == "Bearer ghp_test_token")
        #expect(request.headers["Accept"] == "application/vnd.github.star+json")
        #expect(request.headers["X-GitHub-Api-Version"] == "2022-11-28")
        #expect(request.headers["User-Agent"] == "MiscKit")

        #expect(stars.count == 2)
        let first = stars[0]
        #expect(first.id == 1)
        #expect(first.fullName == "apple/swift")
        #expect(first.name == "swift")
        #expect(first.owner == "apple")
        #expect(first.summary == "The Swift language")
        #expect(first.language == "Swift")
        #expect(first.topics == ["compiler"])
        #expect(first.stargazersCount == 123)
        #expect(first.archived)
        #expect(first.fork)
        #expect(first.license == "Apache-2.0")
        #expect(first.starredAt != nil)
        #expect(first.pushedAt != nil)
        #expect(first.releasesURL == "https://github.com/apple/swift/releases")

        let second = stars[1]
        #expect(second.summary == nil)
        #expect(second.language == nil)
        #expect(second.starredAt == nil)
        #expect(second.license == nil)
        #expect(second.topics.isEmpty)
    }

    @Test("分页跟随 Link next，直到不足 100 条")
    func paginationFollowsNextLink() async throws {
        let firstPage = (1...100).map { starItemJSON(id: $0, fullName: "owner/repo\($0)") }
        let link = "<https://api.github.com/user/starred?per_page=100&page=2>; rel=\"next\", <https://api.github.com/user/starred?per_page=100&page=2>; rel=\"last\""
        let transport = StubGitHubTransport([
            jsonReply(pageJSON(firstPage), headers: ["Link": link]),
            jsonReply(pageJSON([starItemJSON(id: 101, fullName: "owner/repo101")])),
        ])
        let recorder = ProgressRecorder()
        let client = GitHubStarsClient(transport: transport)
        let stars = try await client.fetchStarred(token: "ghp_token") { count in
            await recorder.append(count)
        }
        #expect(stars.count == 101)
        #expect(stars.last?.id == 101)
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests[1].url.contains("page=2"))
        let progress = await recorder.values
        #expect(progress == [100, 101])
    }

    @Test("Link 没有 next 时即使满 100 条也停止")
    func paginationStopsWithoutNextLink() async throws {
        let firstPage = (1...100).map { starItemJSON(id: $0, fullName: "owner/repo\($0)") }
        let transport = StubGitHubTransport([
            jsonReply(pageJSON(firstPage),
                      headers: ["Link": "<https://api.github.com/user/starred?page=1>; rel=\"prev\""]),
        ])
        let client = GitHubStarsClient(transport: transport)
        let stars = try await client.fetchStarred(token: "ghp_token")
        #expect(stars.count == 100)
        let requests = await transport.requests
        #expect(requests.count == 1)
    }

    @Test("错误响应映射为 typed error，且不泄露 Token")
    func errorMapping() async throws {
        let token = "ghp_super_secret"
        let invalidToken = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"message\":\"Bad credentials\"}", status: 401),
        ]))
        await #expect(throws: GitHubStarsError.invalidToken) {
            _ = try await invalidToken.validateToken(token)
        }

        let limited = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"message\":\"API rate limit exceeded\"}", status: 403,
                      headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1760000000"]),
        ]))
        await #expect(throws: GitHubStarsError.rateLimited(resetAt: Date(timeIntervalSince1970: 1_760_000_000))) {
            _ = try await limited.fetchStarred(token: token)
        }

        let forbidden = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"message\":\"Resource not accessible\"}", status: 403),
        ]))
        do {
            _ = try await forbidden.fetchStarred(token: token)
            Issue.record("403 应当抛错")
        } catch let error as GitHubStarsError {
            #expect(error == .forbidden("Resource not accessible"))
            #expect(!L10n.GitHubStars.error(error).contains(token))
        }

        let server = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"message\":\"boom\"}", status: 500),
        ]))
        await #expect(throws: GitHubStarsError.server(500)) {
            _ = try await server.fetchStarred(token: token)
        }

        let malformed = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("not json"),
        ]))
        await #expect(throws: GitHubStarsError.invalidResponse) {
            _ = try await malformed.fetchStarred(token: token)
        }

        let emptyLogin = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"login\":\"\"}"),
        ]))
        await #expect(throws: GitHubStarsError.invalidResponse) {
            _ = try await emptyLogin.validateToken(token)
        }

        let cancelled = GitHubStarsClient(transport: StubGitHubTransport([.cancelled]))
        await #expect(throws: GitHubStarsError.cancelled) {
            _ = try await cancelled.fetchStarred(token: token)
        }

        let offline = GitHubStarsClient(transport: StubGitHubTransport([.failure(.network("offline"))]))
        await #expect(throws: GitHubStarsError.network("offline")) {
            _ = try await offline.fetchStarred(token: token)
        }
    }

    @Test("取消星标发送 DELETE 到 /user/starred/{owner}/{repo}，404 视为已取消")
    func unstarSendsDelete() async throws {
        let transport = StubGitHubTransport([
            .response(GitHubHTTPResponse(data: Data(), statusCode: 204, headers: [:])),
            .response(GitHubHTTPResponse(data: Data(), statusCode: 404, headers: [:])),
        ])
        let client = GitHubStarsClient(transport: transport)
        try await client.unstarRepository(token: "ghp_token", owner: "apple", repo: "swift")
        try await client.unstarRepository(token: "ghp_token", owner: "apple", repo: "swift")

        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].url == "https://api.github.com/user/starred/apple/swift")
        #expect(requests[0].method == "DELETE")
        #expect(requests[0].headers["Authorization"] == "Bearer ghp_token")

        let forbidden = GitHubStarsClient(transport: StubGitHubTransport([
            jsonReply("{\"message\":\"Resource not accessible\"}", status: 403),
        ]))
        do {
            try await forbidden.unstarRepository(token: "ghp_token", owner: "apple", repo: "swift")
            Issue.record("403 应当抛错")
        } catch let error as GitHubStarsError {
            #expect(error == .forbidden("Resource not accessible"))
        }

        let invalid = GitHubStarsClient(transport: StubGitHubTransport([]))
        await #expect(throws: GitHubStarsError.invalidResponse) {
            try await invalid.unstarRepository(token: "ghp_token", owner: "bad owner", repo: "swift")
        }
    }
}

// MARK: - Token store

@Suite("GitHub Token 存储")
@MainActor
struct GitHubTokenStoreTests {
    @Test("Token 规范化写入、读取与删除；空值拒绝；删除不存在项也算成功")
    func saveReadRemove() {
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        let store = GitHubTokenStore(secrets: secrets)
        #expect(store.token == nil)
        #expect(!store.save("   \n "))
        #expect(store.token == nil)
        #expect(store.save("  ghp_abc123 \n"))
        #expect(store.token == "ghp_abc123")
        #expect(store.remove())
        #expect(store.token == nil)
        #expect(store.remove())

        secrets.failNextWrite = true
        #expect(!store.save("ghp_xyz"))
        #expect(store.token == nil)

        #expect(store.save("ghp_keep"))
        secrets.failNextRemove = true
        #expect(!store.remove())
        #expect(store.token == "ghp_keep")
    }

    @Test("钥匙串 service 按 bundle 分叉到正式/.dev/.cli")
    func serviceFork() {
        let base = GitHubTokenStore.service
        #expect(GitHubTokenStore.service(forBundleID: nil) == "\(base).cli")
        #expect(GitHubTokenStore.service(forBundleID: "") == "\(base).cli")
        #expect(GitHubTokenStore.service(forBundleID: "app.misckit.launcher.dev") == "\(base).dev")
        #expect(GitHubTokenStore.service(forBundleID: "app.misckit.launcher") == base)
    }
}

// MARK: - Store

@Suite("GitHub 星标本地 Store")
@MainActor
struct GitHubStarsStoreTests {
    private struct Env {
        let root: URL
        let cacheURL: URL
        let userURL: URL
        let secrets: InMemorySecretStore
        let tokenStore: GitHubTokenStore
        func cleanup() { try? FileManager.default.removeItem(at: root) }
    }

    private func makeEnv(token: String? = nil) throws -> Env {
        let root = try makeTempDirectory()
        let secrets = InMemorySecretStore(synchronizesToCloud: false)
        let tokenStore = GitHubTokenStore(secrets: secrets)
        if let token { _ = tokenStore.save(token) }
        return Env(root: root,
                   cacheURL: root.appendingPathComponent("cache.json"),
                   userURL: root.appendingPathComponent("user.json"),
                   secrets: secrets, tokenStore: tokenStore)
    }

    @Test("同步成功原子替换缓存；失败或取消保留旧缓存；缓存不含 Token")
    func syncLifecycle() async throws {
        let env = try makeEnv(token: "ghp_secret_token")
        defer { env.cleanup() }
        let pageOne = pageJSON([
            starItemJSON(id: 1, fullName: "apple/swift", starredAt: "2026-01-01T00:00:00Z"),
            starItemJSON(id: 2, fullName: "octocat/hello", starredAt: "2026-01-02T00:00:00Z"),
        ])
        let incrementalPage = pageJSON([
            starItemJSON(id: 4, fullName: "new/repo2", starredAt: "2026-01-04T00:00:00Z"),
            starItemJSON(id: 3, fullName: "new/repo", starredAt: "2026-01-03T00:00:00Z"),
            starItemJSON(id: 2, fullName: "octocat/hello", starredAt: "2026-01-02T00:00:00Z"),
            starItemJSON(id: 1, fullName: "apple/swift", starredAt: "2026-01-01T00:00:00Z"),
        ])
        let transport = StubGitHubTransport([
            jsonReply("{\"login\":\"octocat\"}"),
            jsonReply(pageOne),
            .failure(.network("offline")),
            .cancelled,
            jsonReply(incrementalPage),
        ])
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore,
                                     client: GitHubStarsClient(transport: transport))
        #expect(store.hasToken)
        #expect(store.stars.isEmpty)
        #expect(store.lastSyncedAt == nil)

        await store.sync()
        #expect(store.syncError == nil)
        // 全量导入按 Star 时间倒序排列（较新的仓库在前）。
        #expect(store.stars.map(\.id) == [2, 1])
        #expect(store.accountLogin == "octocat")
        let syncedAt = try #require(store.lastSyncedAt)
        let cacheData = try Data(contentsOf: env.cacheURL)
        let cacheText = String(decoding: cacheData, as: UTF8.self)
        #expect(!cacheText.contains("ghp_secret_token"))
        #expect(!cacheText.contains("user.json"))

        await store.sync()
        #expect(store.syncError == .network("offline"))
        #expect(store.stars.map(\.id) == [2, 1])
        #expect(store.lastSyncedAt == syncedAt)

        await store.sync()
        #expect(store.syncError == .cancelled)
        #expect(store.stars.map(\.id) == [2, 1])
        #expect(store.lastSyncedAt == syncedAt)

        await store.sync()
        #expect(store.syncError == nil)
        // 增量同步保留已有仓库并合并新 Star，按时间倒序排列。
        #expect(store.stars.map(\.id) == [4, 3, 2, 1])

        let requests = await transport.requests
        #expect(requests.count == 5)
        // 只有第一次同步需要 /user 校验；后续拉取跳过登录名验证
        #expect(requests[0].url == "https://api.github.com/user")
        #expect(requests[1].url.contains("/user/starred"))
        #expect(requests[2].url.contains("/user/starred"))
    }

    @Test("连接先验证 Token 再写入钥匙串；写入失败不置为已连接")
    func connectFlow() async throws {
        let env = try makeEnv()
        defer { env.cleanup() }
        let transport = StubGitHubTransport([
            jsonReply("{\"login\":\"octocat\"}"),
            jsonReply(pageJSON([starItemJSON(id: 1, fullName: "apple/swift")])),
            jsonReply("{\"login\":\"octocat\"}"),
        ])
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore,
                                     client: GitHubStarsClient(transport: transport))
        #expect(!store.hasToken)
        await store.connect(with: "  ghp_new_token \n")
        #expect(store.hasToken)
        #expect(env.tokenStore.token == "ghp_new_token")
        #expect(store.stars.count == 1)
        #expect(store.syncError == nil)

        // 写入失败：即使 /user 验证通过也不能进入已连接状态
        let env2 = try makeEnv()
        defer { env2.cleanup() }
        env2.secrets.failNextWrite = true
        let store2 = GitHubStarsStore(cacheURL: env2.cacheURL, userURL: env2.userURL,
                                      tokenStore: env2.tokenStore,
                                      client: GitHubStarsClient(transport: StubGitHubTransport([
                                          jsonReply("{\"login\":\"octocat\"}"),
                                      ])))
        await store2.connect(with: "ghp_fail")
        #expect(!store2.hasToken)
        #expect(env2.tokenStore.token == nil)
        #expect(store2.syncError == .keychain)

        await store2.connect(with: "   ")
        #expect(store2.syncError == .missingToken)
    }

    @Test("断开只删 Token；清缓存删仓库；用户标签笔记独立落盘")
    func separationOfTokenCacheAndUserData() async throws {
        let env = try makeEnv(token: "ghp_secret")
        defer { env.cleanup() }
        let transport = StubGitHubTransport([
            jsonReply("{\"login\":\"octocat\"}"),
            jsonReply(pageJSON([starItemJSON(id: 1, fullName: "apple/swift")])),
        ])
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore,
                                     client: GitHubStarsClient(transport: transport))
        await store.sync()
        let tag = try store.addTag(named: "AI")
        try store.updateMetadata(repoID: 1, alias: "Swift 编译器", note: "关注并发")
        try store.setTags([tag.id], for: 1)
        #expect(store.stars.count == 1)

        let userText = String(decoding: try Data(contentsOf: env.userURL), as: UTF8.self)
        #expect(userText.contains("AI"))
        #expect(!userText.contains("ghp_secret"))
        #expect(!userText.contains("apple/swift"))

        #expect(store.disconnect())
        #expect(!store.hasToken)
        #expect(env.tokenStore.token == nil)
        #expect(FileManager.default.fileExists(atPath: env.cacheURL.path))
        #expect(FileManager.default.fileExists(atPath: env.userURL.path))
        #expect(store.stars.count == 1)
        #expect(store.metadata(for: 1).alias == "Swift 编译器")
        #expect(store.metadata(for: 1).note == "关注并发")
        #expect(store.tags(for: 1).map(\.name) == ["AI"])

        try store.clearCache()
        #expect(store.stars.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: env.cacheURL.path))
        #expect(store.metadata(for: 1).alias == "Swift 编译器")
        #expect(store.userData.tags.map(\.name) == ["AI"])

        try store.removeAllUserData()
        #expect(store.userData.isEmpty)
        #expect(store.metadata(for: 1).isEmpty)
    }

    @Test("标签、别名、笔记可持久化并支持搜索、筛选与排序")
    func metadataSearchFilterSort() throws {
        let env = try makeEnv()
        defer { env.cleanup() }
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        let stars = [
            sampleStar(id: 1, fullName: "apple/swift", stars: 100,
                       starredAt: date.addingTimeInterval(100), pushedAt: date.addingTimeInterval(500),
                       summary: "The Swift language"),
            sampleStar(id: 2, fullName: "octocat/hello", stars: 300,
                       starredAt: date.addingTimeInterval(200), pushedAt: date.addingTimeInterval(100),
                       summary: "Hello world"),
            sampleStar(id: 3, fullName: "zeta/last", stars: 50,
                       starredAt: date, pushedAt: nil, summary: "Toolbox"),
        ]
        try writeCache(GitHubStarsCache(accountLogin: "octocat", lastSyncedAt: date, stars: stars),
                       to: env.cacheURL)
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore)
        #expect(store.stars.map(\.id) == [1, 2, 3])
        #expect(store.lastSyncedAt == date)

        let ai = try store.addTag(named: "AI")
        let tools = try store.addTag(named: "Tools")
        #expect(throws: GitHubStarsUserDataError.emptyTagName) {
            try store.addTag(named: "  ")
        }
        #expect(throws: GitHubStarsUserDataError.duplicateTagName("ai")) {
            try store.addTag(named: "ai")
        }
        try store.updateMetadata(repoID: 1, alias: "Swift 编译器", note: "agents framework")
        try store.setTags([ai.id, tools.id], for: 1)
        try store.updateMetadata(repoID: 2, alias: "", note: "legacy demo")
        #expect(store.tags(for: 1).map(\.name) == ["AI", "Tools"])
        #expect(store.metadata(for: 2).tagIDs.isEmpty)

        // 搜索范围：仓库名、描述、别名、笔记、标签
        #expect(store.filteredStars(search: "swift language", filter: .all, tagID: nil, sort: .starredAt).map(\.id) == [1])
        #expect(store.filteredStars(search: "agents", filter: .all, tagID: nil, sort: .starredAt).map(\.id) == [1])
        #expect(store.filteredStars(search: "swift 编译器", filter: .all, tagID: nil, sort: .starredAt).map(\.id) == [1])
        #expect(store.filteredStars(search: "tools", filter: .all, tagID: nil, sort: .starredAt).map(\.id) == [1])
        #expect(store.filteredStars(search: "no-such", filter: .all, tagID: nil, sort: .starredAt).isEmpty)

        // 筛选
        #expect(store.filteredStars(search: "", filter: .untagged, tagID: nil, sort: .starredAt).map(\.id) == [2, 3])
        #expect(store.filteredStars(search: "", filter: .noted, tagID: nil, sort: .starredAt).map(\.id) == [2, 1])
        #expect(store.filteredStars(search: "", filter: .all, tagID: ai.id, sort: .starredAt).map(\.id) == [1])

        // 排序
        #expect(store.filteredStars(search: "", filter: .all, tagID: nil, sort: .starredAt).map(\.id) == [2, 1, 3])
        #expect(store.filteredStars(search: "", filter: .all, tagID: nil, sort: .stars).map(\.id) == [2, 1, 3])
        #expect(store.filteredStars(search: "", filter: .all, tagID: nil, sort: .pushed).map(\.id) == [1, 2, 3])
        #expect(store.filteredStars(search: "", filter: .all, tagID: nil, sort: .name).map(\.id) == [1, 2, 3])

        // 重命名保留引用，删除标签同步从元数据移除
        try store.renameTag(id: ai.id, to: "人工智能")
        #expect(store.tags(for: 1).map(\.name) == ["人工智能", "Tools"])
        #expect(throws: GitHubStarsUserDataError.duplicateTagName("tools")) {
            try store.renameTag(id: ai.id, to: "tools")
        }
        try store.deleteTag(id: tools.id)
        #expect(store.tags(for: 1).map(\.name) == ["人工智能"])

        // 重新打开从磁盘恢复
        let reopened = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                        tokenStore: env.tokenStore)
        #expect(reopened.metadata(for: 1).alias == "Swift 编译器")
        #expect(reopened.metadata(for: 1).note == "agents framework")
        #expect(reopened.userData.tags.map(\.name) == ["人工智能"])
        #expect(reopened.tags(for: 1).map(\.name) == ["人工智能"])
    }

    @Test("用户数据文件损坏时另存备份、拒绝覆盖，删除后可重新开始")
    func corruptUserDataIsPreserved() throws {
        let env = try makeEnv()
        defer { env.cleanup() }
        try Data("{broken".utf8).write(to: env.userURL)
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore)
        #expect(store.userData.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: env.userURL.path))
        let files = try FileManager.default.contentsOfDirectory(atPath: env.root.path)
        #expect(files.contains { $0.hasPrefix("user.broken-") })
        #expect(throws: GitHubStarsError.self) {
            try store.addTag(named: "AI")
        }
        try store.removeAllUserData()
        _ = try store.addTag(named: "AI")
        #expect(store.userData.tags.map(\.name) == ["AI"])
    }

    @Test("备份合并只增不改本地，重复合并幂等")
    func backupMerge() throws {
        let env = try makeEnv()
        defer { env.cleanup() }
        let store = GitHubStarsStore(cacheURL: env.cacheURL, userURL: env.userURL,
                                     tokenStore: env.tokenStore)
        let localTag = try store.addTag(named: "本地")
        try store.updateMetadata(repoID: 1, alias: "本机别名", note: "本机笔记")
        try store.setTags([localTag.id], for: 1)

        let incomingTag = GitHubStarTag(name: "远端")
        let duplicateNameTag = GitHubStarTag(name: "本地")
        let incoming = GitHubStarsUserData(tags: [incomingTag, duplicateNameTag], metadata: [
            GitHubStarMetadata(repoID: 1, alias: "远端别名", note: "远端笔记",
                               tagIDs: [incomingTag.id], updatedAt: Date()),
            GitHubStarMetadata(repoID: 2, alias: "第二个", note: "", tagIDs: [incomingTag.id]),
        ])
        let preview = try store.previewMerge(incoming)
        #expect(preview.addedTags == 1)
        #expect(preview.addedMetadata == 1)
        #expect(preview.totalAdded == 2)

        let result = try store.merge(incoming)
        #expect(result.totalAdded == 2)
        #expect(store.metadata(for: 1).alias == "本机别名")
        #expect(store.metadata(for: 2).alias == "第二个")
        #expect(store.tags(for: 2).map(\.name) == ["远端"])
        #expect(store.userData.tags.map(\.name) == ["本地", "远端"])

        let second = try store.merge(incoming)
        #expect(second.totalAdded == 0)
    }
}

@Suite("GitHub 用户数据校验")
struct GitHubStarsUserDataValidationTests {
    @Test("格式、版本、标签唯一性与引用必须自洽")
    func validationRules() {
        let tagID = UUID()
        let tag = GitHubStarTag(id: tagID, name: "AI")
        let valid = GitHubStarsUserData(tags: [tag], metadata: [
            GitHubStarMetadata(repoID: 1, tagIDs: [tagID]),
        ])
        #expect((try? valid.validated()) != nil)

        var wrongFormat = valid
        wrongFormat.format = "other"
        #expect(throws: GitHubStarsUserDataError.invalidFormat) { try wrongFormat.validated() }

        var wrongVersion = valid
        wrongVersion.version = 99
        #expect(throws: GitHubStarsUserDataError.unsupportedVersion(99)) { try wrongVersion.validated() }

        var emptyTag = valid
        emptyTag.tags = [GitHubStarTag(name: "  ")]
        #expect(throws: GitHubStarsUserDataError.emptyTagName) { try emptyTag.validated() }

        var duplicateName = valid
        duplicateName.tags.append(GitHubStarTag(name: "ai"))
        #expect(throws: GitHubStarsUserDataError.duplicateTagName("ai")) { try duplicateName.validated() }

        var unknownTag = valid
        unknownTag.metadata = [GitHubStarMetadata(repoID: 1, tagIDs: [UUID()])]
        #expect(throws: GitHubStarsUserDataError.self) { try unknownTag.validated() }

        var duplicateRepo = valid
        duplicateRepo.metadata.append(GitHubStarMetadata(repoID: 1))
        #expect(throws: GitHubStarsUserDataError.duplicateRepoMetadata(1)) { try duplicateRepo.validated() }
    }
}