import Foundation

public enum GitHubStarsError: Error, Equatable, Sendable {
    case missingToken
    case invalidToken
    case forbidden(String)
    case rateLimited(resetAt: Date?)
    case network(String)
    case server(Int)
    case invalidResponse
    case cancelled
    case storage(String)
    case keychain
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

    /// 分页拉取全部星标仓库。只有完整成功才会返回数组；取消或出错直接抛出，由调用方保留旧缓存。
    public func fetchStarred(token: String,
                             onProgress: (@Sendable (Int) async -> Void)? = nil) async throws -> [GitHubStar] {
        var page = 1
        var collected: [GitHubStar] = []
        while true {
            try Task.checkCancellation()
            let request = makeRequest(
                path: "/user/starred",
                query: [
                    URLQueryItem(name: "per_page", value: String(Self.perPage)),
                    URLQueryItem(name: "page", value: String(page)),
                ],
                token: token,
                accept: "application/vnd.github.star+json"
            )
            let response = try await send(request)
            try check(response)
            let decoder = JSONDecoder()
            let items: [StarredItemDTO]
            do {
                items = try decoder.decode([StarredItemDTO].self, from: response.data)
            } catch {
                throw GitHubStarsError.invalidResponse
            }
            collected.append(contentsOf: items.map(\.model))
            await onProgress?(collected.count)
            if items.count < Self.perPage {
                break
            }
            if let link = response.header("link"), !link.contains("rel=\"next\"") {
                break
            }
            guard page < Self.maxPages else { break }
            page += 1
        }
        return collected
    }

    private func makeRequest(path: String, query: [URLQueryItem],
                             token: String, accept: String) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.apiHost
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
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
    let htmlURL: String
    let cloneURL: String
    let language: String?
    let topics: [String]?
    let stargazersCount: Int?
    let forksCount: Int?
    let archived: Bool?
    let fork: Bool?
    let pushedAt: String?
    let defaultBranch: String?
    let license: LicenseDTO?

    enum CodingKeys: String, CodingKey {
        case id
        case fullName = "full_name"
        case name
        case owner
        case description
        case htmlURL = "html_url"
        case cloneURL = "clone_url"
        case language
        case topics
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case archived
        case fork
        case pushedAt = "pushed_at"
        case defaultBranch = "default_branch"
        case license
    }

    func model(starredAt: Date?) -> GitHubStar {
        let trimmedSummary = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let licenseName = license?.spdxID.flatMap { $0 == "NOASSERTION" ? nil : $0 } ?? license?.name
        return GitHubStar(
            id: id,
            fullName: fullName,
            name: name,
            owner: owner.login,
            summary: (trimmedSummary?.isEmpty ?? true) ? nil : trimmedSummary,
            htmlURL: htmlURL,
            cloneURL: cloneURL,
            language: language,
            topics: topics ?? [],
            stargazersCount: stargazersCount ?? 0,
            forksCount: forksCount ?? 0,
            archived: archived ?? false,
            fork: fork ?? false,
            pushedAt: GitHubStarsDateParser.parse(pushedAt),
            starredAt: starredAt,
            defaultBranch: defaultBranch,
            license: licenseName
        )
    }
}

private struct OwnerDTO: Decodable {
    let login: String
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