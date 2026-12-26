import Foundation

public enum GitHubAIError: Error, Equatable, Sendable {
    case notConfigured
    case missingToken
    case cooldown(Int)
    case invalidEndpoint
    case unauthorized
    case rateLimited
    case network(String)
    case server(Int)
    case invalidResponse
    case cancelled
    case keychain
}

public struct GitHubAIAnalysis: Equatable, Sendable {
    public let summary: String
    public let tags: [String]
    public let platforms: [String]

    public init(summary: String, tags: [String], platforms: [String]) {
        self.summary = summary
        self.tags = tags
        self.platforms = platforms
    }
}

public protocol GitHubAIHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> GitHubHTTPResponse
}

/// AI 请求传输：只允许 HTTPS，或本机回环地址的 HTTP；重定向只允许留在同一主机与协议。
public struct URLSessionGitHubAITransport: GitHubAIHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let allowed = request.url.flatMap { url -> String? in
            guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
            return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
        } ?? ""
        let (data, response) = try await session.data(for: request,
                                                     delegate: GitHubAIRedirectGuard(allowedOrigin: allowed))
        guard let http = response as? HTTPURLResponse else { throw GitHubAIError.invalidResponse }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        return GitHubHTTPResponse(data: data, statusCode: http.statusCode, headers: headers)
    }
}

private final class GitHubAIRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let allowedOrigin: String

    init(allowedOrigin: String) {
        self.allowedOrigin = allowedOrigin
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            completionHandler(nil)
            return
        }
        let origin = "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
        guard !allowedOrigin.isEmpty, origin == allowedOrigin else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public struct GitHubAIClient: Sendable {
    private let transport: any GitHubAIHTTPTransport

    public init(transport: any GitHubAIHTTPTransport = URLSessionGitHubAITransport()) {
        self.transport = transport
    }

    // MARK: - 端点校验

    public static func isLocalHost(_ host: String) -> Bool {
        // URL.host 对 IPv6 字面量可能带方括号（"[::1]"），统一去掉后再判断。
        let lower = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return lower == "localhost" || lower == "127.0.0.1" || lower == "::1"
    }

    public static func isValidBaseURL(_ raw: String) -> Bool {
        (try? endpoint(baseURL: raw, suffix: "chat/completions")) != nil
    }

    static func endpoint(baseURL: String, suffix: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw GitHubAIError.invalidEndpoint
        }
        switch scheme {
        case "https":
            break
        case "http" where isLocalHost(host):
            break
        default:
            throw GitHubAIError.invalidEndpoint
        }
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") {
            path = String(path.dropLast("/chat/completions".count))
        }
        for extra in ["/models"] where path.hasSuffix(extra) {
            path = String(path.dropLast(extra.count))
        }
        path += "/" + suffix
        var components = URLComponents()
        components.scheme = scheme
        // URLComponents 的 host 需要带方括号的 IPv6 字面量；URL.host 会去掉方括号。
        components.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        components.port = url.port
        components.path = path
        guard let built = components.url else { throw GitHubAIError.invalidEndpoint }
        return built
    }

    // MARK: - 模型列表

    public func listModels(baseURL: String, apiKey: String?) async throws -> [String] {
        let endpoint = try Self.endpoint(baseURL: baseURL, suffix: "models")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MiscKit", forHTTPHeaderField: "User-Agent")
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let response = try await send(request)
        try check(response)
        struct ModelList: Decodable {
            struct Item: Decodable { let id: String }
            let data: [Item]
        }
        guard let list = try? JSONDecoder().decode(ModelList.self, from: response.data) else {
            throw GitHubAIError.invalidResponse
        }
        return list.data.map(\.id).filter { !$0.isEmpty }.sorted()
    }

    // MARK: - 仓库分析

    public func analyze(baseURL: String, model: String, apiKey: String?, customPrompt: String?,
                        thinking: Bool, languageCode: String, repoFullName: String,
                        description: String?, topics: [String], languageName: String?,
                        readme: String?) async throws -> GitHubAIAnalysis {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw GitHubAIError.notConfigured }
        let messages = Self.buildAnalyzeMessages(
            readme: readme ?? "", repo: (repoFullName, description, languageName, topics),
            language: languageCode, customPrompt: customPrompt)
        let content = try await chat(baseURL: baseURL, model: model, apiKey: apiKey,
                                     messages: messages, thinking: thinking)
        return try Self.parseAnalysis(content)
    }

    public static func buildAnalyzeMessages(
        readme: String, repo: (String, String?, String?, [String]),
        language: String, customPrompt: String?
    ) -> [(role: String, content: String)] {
        let isChinese = language.lowercased().hasPrefix("zh")
        let defaultPrompt = isChinese
            ? """
            你是一个 GitHub 仓库分析专家。请分析以下仓库信息，生成：
            1. 一个简洁的中文概述（不超过50字）
            2. 3-5个相关标签（用中文）
            3. 支持的平台类型（从 mac、windows、linux、ios、android、docker、web、cli 中选择）

            请以 JSON 格式返回: {"summary": "...", "tags": [...], "platforms": [...]}
            """
            : """
            You are a GitHub repository analysis expert. Analyze the following repository and generate:
            1. A concise English overview (no more than 50 words)
            2. 3-5 relevant tags
            3. Supported platforms (from: mac, windows, linux, ios, android, docker, web, cli)

            Return in JSON format: {"summary": "...", "tags": [...], "platforms": [...]}
            """
        var systemPrompt = defaultPrompt
        if let custom = customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            systemPrompt = custom + "\n\n" + (isChinese
                ? "请仅返回 JSON：{\"summary\": \"...\", \"tags\": [...], \"platforms\": [...]}"
                : "Return only JSON: {\"summary\": \"...\", \"tags\": [...], \"platforms\": [...]}")
        }
        let safeReadme = readme.trimmingCharacters(in: .whitespacesAndNewlines)
        let topicsLine = repo.3.isEmpty ? "" : "\nTopics: \(repo.3.joined(separator: ", "))"
        let readmeSection = safeReadme.isEmpty
            ? "(No README available; infer summary, tags, and supported platforms from repo name, description, language, and topics)"
            : String(safeReadme.prefix(2000))
        let userPrompt = """
        仓库名称: \(repo.0)
        描述: \(repo.1 ?? (isChinese ? "无描述" : "No description"))
        语言: \(repo.2 ?? (isChinese ? "未知" : "Unknown"))\(topicsLine)

        README (前2000字符):
        \(readmeSection)
        """
        return [("system", systemPrompt), ("user", userPrompt)]
    }

    public static func extractJSONObject(from content: String) -> [String: Any]? {
        let ns = content as NSString
        let fenced = try? NSRegularExpression(pattern: #"```(?:json)?\s*(\{[\s\S]*?\})\s*```"#,
                                              options: [.caseInsensitive])
        if let match = fenced?.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)),
           match.numberOfRanges > 1 {
            let candidate = ns.substring(with: match.range(at: 1))
            if let data = candidate.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return object
            }
        }
        let chars = Array(content)
        for start in chars.indices where chars[start] == "{" {
            var depth = 0
            var inString = false
            var escaped = false
            for index in start..<chars.count {
                let ch = chars[index]
                if inString {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == "\"" { inString = false }
                    continue
                }
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let candidate = String(chars[start...index])
                        if let data = candidate.data(using: .utf8),
                           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            return object
                        }
                        break
                    }
                }
            }
        }
        if let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}"), start < end,
           let data = String(content[start...end]).data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        return nil
    }

    public static func parseAnalysis(_ content: String) throws -> GitHubAIAnalysis {
        guard let object = extractJSONObject(from: content) else {
            throw GitHubAIError.invalidResponse
        }
        let summary = (object["summary"] as? String)
            ?? (object["overview"] as? String)
            ?? (object["description"] as? String) ?? ""
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSummary.isEmpty else { throw GitHubAIError.invalidResponse }

        let rawTags = object["tags"] as? [Any] ?? []
        var tags: [String] = []
        var seenTags = Set<String>()
        for item in rawTags {
            let tag = String(describing: item).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, tag.lowercased() != "null" else { continue }
            let folded = tag.lowercased()
            if seenTags.insert(folded).inserted { tags.append(tag) }
        }

        let aliases: [String: String] = [
            "mac": "mac", "macos": "mac", "mac os": "mac", "osx": "mac", "darwin": "mac",
            "win": "windows", "win32": "windows", "win64": "windows", "windows": "windows",
            "linux": "linux", "ubuntu": "linux",
            "ios": "ios", "iphone": "ios", "ipad": "ios",
            "android": "android", "docker": "docker", "web": "web", "browser": "web",
            "cli": "cli", "command line": "cli", "terminal": "cli",
        ]
        let rawPlatforms = object["platforms"] as? [Any] ?? []
        var platforms: [String] = []
        var seenPlatforms = Set<String>()
        for item in rawPlatforms {
            let raw = String(describing: item).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !raw.isEmpty, raw != "null" else { continue }
            let normalized = aliases[raw] ?? raw
            if seenPlatforms.insert(normalized).inserted { platforms.append(normalized) }
        }
        return GitHubAIAnalysis(summary: trimmedSummary, tags: tags, platforms: platforms)
    }

    // MARK: - Release 翻译

    public func translateRelease(baseURL: String, model: String, apiKey: String?, thinking: Bool,
                                 languageCode: String, content: String) async throws -> String {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw GitHubAIError.notConfigured }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let isChinese = languageCode.lowercased().hasPrefix("zh")
        if isChinese, trimmed.unicodeScalars.contains(where: { (0x4E00...0x9FA5).contains($0.value) }) {
            return trimmed
        }
        let truncated = trimmed.count > 8000 ? String(trimmed.prefix(8000)) + "\n\n..." : trimmed
        let target = isChinese ? "中文" : "English"
        let systemPrompt = """
        你是一个专业的技术文档翻译专家。请将以下 GitHub Release 更新说明翻译成\(target)。

        要求：
        1. 保持 Markdown 格式不变
        2. 保留所有链接、代码块、标题格式
        3. 技术术语保留英文原文（如 API、SDK、Docker、Kubernetes 等）
        4. 版本号、命令、代码不要翻译
        5. 翻译要准确、通顺，符合技术文档风格
        \(trimmed.count > 8000 ? "6. 内容已被截断，在末尾有省略号，请正常翻译到省略号处即可" : "")

        直接输出翻译后的内容，不要添加任何解释或说明。
        """
        return try await chat(baseURL: baseURL, model: model, apiKey: apiKey,
                              messages: [("system", systemPrompt), ("user", truncated)],
                              thinking: thinking).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Chat

    private struct ChatMessage: Codable { let role: String; let content: String }
    private struct ChatRequest: Encodable {
        let model: String
        let messages: [ChatMessage]
        let stream: Bool
        let reasoningEffort: String?
        enum CodingKeys: String, CodingKey {
            case model, messages, stream
            case reasoningEffort = "reasoning_effort"
        }
    }
    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
                let reasoningContent: String?
                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                }
            }
            let message: Message
        }
        let choices: [Choice]
    }

    private func chat(baseURL: String, model: String, apiKey: String?,
                      messages: [(role: String, content: String)], thinking: Bool) async throws -> String {
        let endpoint = try Self.endpoint(baseURL: baseURL, suffix: "chat/completions")
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if key.isEmpty, let host = endpoint.host, !Self.isLocalHost(host) {
            throw GitHubAIError.notConfigured
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MiscKit", forHTTPHeaderField: "User-Agent")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let payload = ChatRequest(
            model: model,
            messages: messages.map { ChatMessage(role: $0.role, content: $0.content) },
            stream: false,
            reasoningEffort: thinking ? "high" : nil)
        do {
            request.httpBody = try JSONEncoder().encode(payload)
        } catch {
            throw GitHubAIError.invalidResponse
        }
        let response = try await send(request)
        try check(response)
        guard let decoded = try? JSONDecoder().decode(ChatResponse.self, from: response.data),
              let message = decoded.choices.first?.message else {
            throw GitHubAIError.invalidResponse
        }
        let content = (message.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !content.isEmpty { return content }
        let reasoning = (message.reasoningContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoning.isEmpty { return reasoning }
        throw GitHubAIError.invalidResponse
    }

    private func send(_ request: URLRequest) async throws -> GitHubHTTPResponse {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw GitHubAIError.cancelled
        } catch let error as GitHubAIError {
            throw error
        } catch {
            if Task.isCancelled { throw GitHubAIError.cancelled }
            throw GitHubAIError.network(error.localizedDescription)
        }
    }

    private func check(_ response: GitHubHTTPResponse) throws {
        if (200..<300).contains(response.statusCode) { return }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw GitHubAIError.unauthorized
        }
        if response.statusCode == 429 { throw GitHubAIError.rateLimited }
        throw GitHubAIError.server(response.statusCode)
    }
}