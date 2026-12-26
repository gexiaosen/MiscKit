import Foundation

public enum GitHubStarsError: Error, Equatable, Sendable {
    case missingToken
    case invalidToken
    case forbidden(String)
    case rateLimited(resetAt: Date?)
    case network(String)
    case server(Int)
    case invalidResponse
    case emptyResult
    case cancelled
    case storage(String)
    case keychain
}

public struct GitHubStarPage: Equatable, Sendable {
    public let items: [GitHubStar]
    public let hasNext: Bool

    public init(items: [GitHubStar], hasNext: Bool) {
        self.items = items
        self.hasNext = hasNext
    }
}

public struct GitHubHTTPResponse: Sendable {
    public let data: Data
    public let statusCode: Int
    public var headers: [String: String]

    public init(data: Data, statusCode: Int, headers: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

public protocol GitHubHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> GitHubHTTPResponse
}

/// 真实网络传输。只走 ephemeral session；重定向仅允许留在 api.github.com，避免 Token 被带往其他主机。
public struct URLSessionGitHubTransport: GitHubHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: GitHubRedirectGuard())
        guard let http = response as? HTTPURLResponse else {
            throw GitHubStarsError.invalidResponse
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }
        return GitHubHTTPResponse(data: data, statusCode: http.statusCode, headers: headers)
    }
}

private final class GitHubRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme == "https", url.host == "api.github.com" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public struct GitHubStarsClient: Sendable {
    public static let apiHost = "api.github.com"
    private static let perPage = 100
    private static let maxPages = 500

    private let transport: any GitHubHTTPTransport

    public init(transport: any GitHubHTTPTransport = URLSessionGitHubTransport()) {
        self.transport = transport
    }

    public func validateToken(_ token: String) async throws -> String {
        let request = makeRequest(path: "/user", query: [], token: token,
                                  accept: "application/vnd.github+json")
        let response = try await send(request)
        try check(response)
        let decoder = JSONDecoder()
        guard let user = try? decoder.decode(GitHubUserDTO.self, from: response.data),
              !user.login.isEmpty else {
            throw GitHubStarsError.invalidResponse
        }
        return user.login
    }

    /// 单页星标仓库；增量同步按页扫描并依据 hasNext / 短页停止。
    public func fetchStarredPage(token: String, page: Int, perPage: Int = 100) async throws -> GitHubStarPage {
        let request = makeRequest(
            path: "/user/starred",
            query: [
                URLQueryItem(name: "per_page", value: String(perPage)),
                URLQueryItem(name: "page", value: String(page)),
            ],
            token: token,
            accept: "application/vnd.github.star+json"
        )
        let response = try await send(request)
        try check(response)
        let items: [StarredItemDTO]
        do {
            items = try JSONDecoder().decode([StarredItemDTO].self, from: response.data)
        } catch {
            throw GitHubStarsError.invalidResponse
        }
        let link = response.header("link")
        let linkHasNoNext = link.map { !$0.contains("rel=\"next\"") } ?? false
        let hasNext = items.count >= perPage && !linkHasNoNext
        return GitHubStarPage(items: items.map(\.model), hasNext: hasNext)
    }

    /// 分页拉取全部星标仓库。只有完整成功才会返回数组；取消或出错直接抛出，由调用方保留旧缓存。
    public func fetchStarred(token: String,
                             onProgress: (@Sendable (Int) async -> Void)? = nil) async throws -> [GitHubStar] {
        var page = 1
        var collected: [GitHubStar] = []
        while true {
            try Task.checkCancellation()
            let result = try await fetchStarredPage(token: token, page: page, perPage: Self.perPage)
            collected.append(contentsOf: result.items)
            await onProgress?(collected.count)
            if !result.hasNext { break }
            guard page < Self.maxPages else { break }
            page += 1
        }
        return collected
    }

    // MARK: - README / Releases / 限流

    public func fetchReadme(token: String, owner: String, repo: String) async throws -> String? {
        let request = makeRequest(path: try repoPath(owner: owner, repo: repo, suffix: "readme"),
                                  query: [], token: token,
                                  accept: "application/vnd.github.raw+json")
        let response = try await send(request)
        if response.statusCode == 404 { return nil }
        try check(response)
        if let first = response.data.first, first == UInt8(ascii: "{") {
            struct ReadmeDTO: Decodable {
                let content: String?
                let encoding: String?
            }
            if let dto = try? JSONDecoder().decode(ReadmeDTO.self, from: response.data),
               let content = dto.content {
                if dto.encoding == "base64",
                   let decoded = Data(base64Encoded: content.replacingOccurrences(of: "\n", with: "")) {
                    return String(decoding: decoded, as: UTF8.self)
                }
                return content
            }
        }
        return String(decoding: response.data, as: UTF8.self)
    }

    public func fetchReleases(token: String, owner: String, repo: String, repoID: Int64,
                              repoFullName: String, perPage: Int = 20,
                              page: Int = 1) async throws -> [GitHubRelease] {
        let request = makeRequest(path: try repoPath(owner: owner, repo: repo, suffix: "releases"),
                                  query: [
                                    URLQueryItem(name: "per_page", value: String(perPage)),
                                    URLQueryItem(name: "page", value: String(page)),
                                  ], token: token, accept: "application/vnd.github+json")
        let response = try await send(request)
        if response.statusCode == 404 { return [] }
        try check(response)
        guard let items = try? JSONDecoder().decode([ReleaseDTO].self, from: response.data) else {
            throw GitHubStarsError.invalidResponse
        }
        return items.map { $0.model(repoID: repoID, repoFullName: repoFullName) }
    }

    public func fetchLatestRelease(token: String, owner: String, repo: String, repoID: Int64,
                                   repoFullName: String) async throws -> GitHubRelease? {
        let request = makeRequest(path: try repoPath(owner: owner, repo: repo, suffix: "releases/latest"),
                                  query: [], token: token, accept: "application/vnd.github+json")
        let response = try await send(request)
        if response.statusCode == 404 { return nil }
        try check(response)
        guard let dto = try? JSONDecoder().decode(ReleaseDTO.self, from: response.data) else {
            throw GitHubStarsError.invalidResponse
        }
        return dto.model(repoID: repoID, repoFullName: repoFullName)
    }

    public func fetchRateLimit(token: String) async throws -> GitHubRateLimit {
        let request = makeRequest(path: "/rate_limit", query: [], token: token,
                                  accept: "application/vnd.github+json")
        let response = try await send(request)
        try check(response)
        struct RateDTO: Decodable {
            struct Core: Decodable {
                let limit: Int?
                let remaining: Int?
                let reset: Double?
            }
            let resources: Resources
            struct Resources: Decodable { let core: Core }
        }
        guard let dto = try? JSONDecoder().decode(RateDTO.self, from: response.data) else {
            throw GitHubStarsError.invalidResponse
        }
        return GitHubRateLimit(limit: dto.resources.core.limit ?? 0,
                               remaining: dto.resources.core.remaining ?? 0,
                               resetAt: dto.resources.core.reset.map { Date(timeIntervalSince1970: $0) })
    }

    /// 取消星标；仓库本来就没有星标（404）视为已达成目标。
    public func unstarRepository(token: String, owner: String, repo: String) async throws {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !owner.isEmpty, !repo.isEmpty,
              owner.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              repo.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw GitHubStarsError.invalidResponse
        }
        let request = makeRequest(path: "/user/starred/\(owner)/\(repo)",
                                  query: [],
                                  token: token,
                                  accept: "application/vnd.github+json",
                                  method: "DELETE")
        let response = try await send(request)
        if response.statusCode == 404 { return }
        try check(response)
    }

    private func repoPath(owner: String, repo: String, suffix: String) throws -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !owner.isEmpty, !repo.isEmpty,
              owner.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              repo.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw GitHubStarsError.invalidResponse
        }
        return "/repos/\(owner)/\(repo)/\(suffix)"
    }

    private func makeRequest(path: String, query: [URLQueryItem],
                             token: String, accept: String,
                             method: String = "GET") -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.apiHost
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("MiscKit", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw GitHubStarsError.cancelled
        } catch let error as GitHubStarsError {
            throw error
        } catch {
            if Task.isCancelled { throw GitHubStarsError.cancelled }
            throw GitHubStarsError.network(error.localizedDescription)
        }
    }

    private func check(_ response: GitHubHTTPResponse) throws {
        if (200..<300).contains(response.statusCode) { return }
        if response.statusCode == 401 { throw GitHubStarsError.invalidToken }
        if response.statusCode == 403 || response.statusCode == 429 {
            let remaining = response.header("x-ratelimit-remaining")
            let message = Self.apiMessage(from: response.data)
            let reset = response.header("x-ratelimit-reset")
                .flatMap(TimeInterval.init)
                .map { Date(timeIntervalSince1970: $0) }
            let retryAfter = response.header("retry-after")
                .flatMap(TimeInterval.init)
                .map { Date().addingTimeInterval($0) }
            let isRateLimit = response.statusCode == 429
                || remaining == "0"
                || (message?.lowercased().contains("rate limit") ?? false)
            if isRateLimit {
                throw GitHubStarsError.rateLimited(resetAt: retryAfter ?? reset)
            }
            throw GitHubStarsError.forbidden(message ?? "")
        }
        throw GitHubStarsError.server(response.statusCode)
    }

    private static func apiMessage(from data: Data) -> String? {
        struct Envelope: Decodable { let message: String? }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let message = envelope.message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else { return nil }
        return String(message.prefix(200))
    }
}

// MARK: - API DTOs

private struct GitHubUserDTO: Decodable {
    let login: String
}

private struct StarredItemDTO: Decodable {
    let starredAt: String?
    let repo: RepoDTO

    enum CodingKeys: String, CodingKey {
        case starredAt = "starred_at"
        case repo
    }

    var model: GitHubStar { repo.model(starredAt: GitHubStarsDateParser.parse(starredAt)) }
}

private struct RepoDTO: Decodable {
    let id: Int64
    let fullName: String
    let name: String
    let owner: OwnerDTO
    let description: String?
    let homepage: String?
    let htmlURL: String
    let cloneURL: String
    let language: String?
    let topics: [String]?
    let stargazersCount: Int?
    let forksCount: Int?
    let archived: Bool?
    let fork: Bool?
    let createdAt: String?
    let updatedAt: String?
    let pushedAt: String?
    let defaultBranch: String?
    let license: LicenseDTO?

    enum CodingKeys: String, CodingKey {
        case id
        case fullName = "full_name"
        case name
        case owner
        case description
        case homepage
        case htmlURL = "html_url"
        case cloneURL = "clone_url"
        case language
        case topics
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case archived
        case fork
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case pushedAt = "pushed_at"
        case defaultBranch = "default_branch"
        case license
    }

    func model(starredAt: Date?) -> GitHubStar {
        let trimmedSummary = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let licenseName = license?.spdxID.flatMap { $0 == "NOASSERTION" ? nil : $0 } ?? license?.name
        let trimmedHomepage = homepage?.trimmingCharacters(in: .whitespacesAndNewlines)
        return GitHubStar(
            id: id,
            fullName: fullName,
            name: name,
            owner: owner.login,
            summary: (trimmedSummary?.isEmpty ?? true) ? nil : trimmedSummary,
            homepage: (trimmedHomepage?.isEmpty ?? true) ? nil : trimmedHomepage,
            htmlURL: htmlURL,
            cloneURL: cloneURL,
            language: language,
            topics: topics ?? [],
            stargazersCount: stargazersCount ?? 0,
            forksCount: forksCount ?? 0,
            archived: archived ?? false,
            fork: fork ?? false,
            createdAt: GitHubStarsDateParser.parse(createdAt),
            updatedAt: GitHubStarsDateParser.parse(updatedAt),
            pushedAt: GitHubStarsDateParser.parse(pushedAt),
            starredAt: starredAt,
            defaultBranch: defaultBranch,
            license: licenseName,
            ownerAvatarURL: owner.avatarURL
        )
    }
}

private struct OwnerDTO: Decodable {
    let login: String
    let avatarURL: String?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
    }
}

private struct ReleaseDTO: Decodable {
    let id: Int64
    let tagName: String?
    let name: String?
    let body: String?
    let htmlURL: String?
    let publishedAt: String?
    let createdAt: String?
    let draft: Bool?
    let prerelease: Bool?
    let author: AuthorDTO?
    let assets: [AssetDTO]?

    enum CodingKeys: String, CodingKey {
        case id
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case createdAt = "created_at"
        case draft
        case prerelease
        case author
        case assets
    }

    func model(repoID: Int64, repoFullName: String) -> GitHubRelease {
        let tag = tagName ?? ""
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GitHubRelease(
            id: id,
            repoID: repoID,
            repoFullName: repoFullName,
            tagName: tag,
            name: trimmedName.isEmpty ? tag : trimmedName,
            body: body ?? "",
            htmlURL: htmlURL ?? "",
            publishedAt: GitHubStarsDateParser.parse(publishedAt),
            createdAt: GitHubStarsDateParser.parse(createdAt),
            isDraft: draft ?? false,
            isPrerelease: prerelease ?? false,
            authorLogin: author?.login,
            assets: (assets ?? []).map(\.model)
        )
    }
}

private struct AuthorDTO: Decodable {
    let login: String?
}

private struct AssetDTO: Decodable {
    let id: Int64?
    let name: String?
    let size: Int64?
    let downloadCount: Int?
    let contentType: String?
    let browserDownloadURL: String?

    enum CodingKeys: String, CodingKey {
        case id, name, size
        case downloadCount = "download_count"
        case contentType = "content_type"
        case browserDownloadURL = "browser_download_url"
    }

    var model: GitHubReleaseAsset {
        GitHubReleaseAsset(id: id ?? 0,
                           name: name ?? "",
                           size: size ?? 0,
                           downloadCount: downloadCount ?? 0,
                           contentType: contentType ?? "",
                           browserDownloadURL: browserDownloadURL ?? "")
    }
}

private struct LicenseDTO: Decodable {
    let spdxID: String?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case spdxID = "spdx_id"
        case name
    }
}

enum GitHubStarsDateParser {
    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = try? Date(raw, strategy: .iso8601) { return date }
        return try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}