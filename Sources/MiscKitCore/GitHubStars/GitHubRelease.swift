import Foundation

/// Release 资产的平台分类；识别规则与参考插件一致，另加 other 兜底。
public enum GitHubReleasePlatform: String, Codable, CaseIterable, Hashable, Sendable {
    case mac
    case windows
    case linux
    case ios
    case android
    case docker
    case web
    case cli
    case other

    public static func detect(assetName: String, contentType: String = "") -> GitHubReleasePlatform {
        let name = assetName.lowercased()
        let haystack = name.isEmpty ? contentType.lowercased() : name
        for platform in orderedDetection {
            if patterns[platform]?.contains(where: { matches($0, in: haystack) }) == true {
                return platform
            }
        }
        return .other
    }

    private static let orderedDetection: [GitHubReleasePlatform] = [
        .mac, .windows, .linux, .ios, .android, .docker, .web, .cli,
    ]

    private static func matches(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    // 与参考插件相同的正则族；CLI 优先，避免 "linux-cli" 被归成桌面端。
    private static let patterns: [GitHubReleasePlatform: [String]] = [
        .mac: ["darwin", "macos", "mac[-_.]os", "\\.dmg$", "\\.pkg$", "-mac[-._]", "-osx[-._]", "apple"],
        .windows: ["win", "windows", "\\.exe$", "\\.msi$", "-win[-._]", "-windows[-._]"],
        .linux: ["linux", "\\.deb$", "\\.rpm$", "\\.appimage$", "\\.snap$", "-linux[-._]"],
        .ios: ["ios", "iphone", "ipad", "\\.ipa$"],
        .android: ["android", "\\.apk$", "-android[-._]"],
        .docker: ["docker", "\\.docker", "container"],
        .web: ["web", "browser", "\\.html$"],
        .cli: ["cli", "command[-_.]line", "terminal"],
    ]
}

public struct GitHubReleaseAsset: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public var name: String
    public var size: Int64
    public var downloadCount: Int
    public var contentType: String
    public var browserDownloadURL: String

    public init(id: Int64, name: String, size: Int64, downloadCount: Int,
                contentType: String, browserDownloadURL: String) {
        self.id = id
        self.name = name
        self.size = size
        self.downloadCount = downloadCount
        self.contentType = contentType
        self.browserDownloadURL = browserDownloadURL
    }

    public var platform: GitHubReleasePlatform {
        GitHubReleasePlatform.detect(assetName: name, contentType: contentType)
    }
}

public struct GitHubRelease: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public var repoID: Int64
    public var repoFullName: String
    public var tagName: String
    public var name: String
    public var body: String
    public var htmlURL: String
    public var publishedAt: Date?
    public var createdAt: Date?
    public var isDraft: Bool
    public var isPrerelease: Bool
    public var authorLogin: String?
    public var assets: [GitHubReleaseAsset]

    public init(id: Int64, repoID: Int64, repoFullName: String, tagName: String,
                name: String, body: String, htmlURL: String, publishedAt: Date?,
                createdAt: Date? = nil, isDraft: Bool = false, isPrerelease: Bool = false,
                authorLogin: String? = nil, assets: [GitHubReleaseAsset] = []) {
        self.id = id
        self.repoID = repoID
        self.repoFullName = repoFullName
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.createdAt = createdAt
        self.isDraft = isDraft
        self.isPrerelease = isPrerelease
        self.authorLogin = authorLogin
        self.assets = assets
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? tagName : trimmed
    }

    public var displayDate: Date? {
        publishedAt ?? createdAt
    }

    public var pageURL: URL? {
        URL(string: htmlURL)
    }

    public func assets(for platform: GitHubReleasePlatform?) -> [GitHubReleaseAsset] {
        guard let platform else { return assets }
        return assets.filter { $0.platform == platform }
    }

    public var assetPlatforms: [GitHubReleasePlatform] {
        var seen = Set<GitHubReleasePlatform>()
        var result: [GitHubReleasePlatform] = []
        for asset in assets {
            let platform = asset.platform
            if seen.insert(platform).inserted { result.append(platform) }
        }
        return result
    }
}

public struct GitHubReleaseTranslation: Codable, Equatable, Sendable {
    public var releaseID: Int64
    public var language: String
    public var text: String
    public var translatedAt: Date

    public init(releaseID: Int64, language: String, text: String,
                translatedAt: Date = Date()) {
        self.releaseID = releaseID
        self.language = language
        self.text = text
        self.translatedAt = translatedAt
    }
}

/// 可重建的 Release 缓存：latestByRepo 用于判断是否出现新版本；history 是更新流；
/// translations 是 7 天翻译缓存。都不含 Token，也不进用户内容备份。
public struct GitHubReleasesCache: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.github-stars.releases"
    public static let currentVersion = 1
    public static let maxHistoryCount = 100
    public static let maxTranslationCount = 100
    public static let cacheAge: TimeInterval = 7 * 24 * 3600
    public static let translationAge: TimeInterval = 7 * 24 * 3600

    public var format: String
    public var version: Int
    public var latestByRepo: [GitHubRelease]
    public var history: [GitHubRelease]
    public var translations: [GitHubReleaseTranslation]

    public init(format: String = GitHubReleasesCache.formatIdentifier,
                version: Int = GitHubReleasesCache.currentVersion,
                latestByRepo: [GitHubRelease] = [],
                history: [GitHubRelease] = [],
                translations: [GitHubReleaseTranslation] = []) {
        self.format = format
        self.version = version
        self.latestByRepo = latestByRepo
        self.history = history
        self.translations = translations
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, latestByRepo, history, translations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? Self.formatIdentifier
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        latestByRepo = try container.decodeIfPresent([GitHubRelease].self, forKey: .latestByRepo) ?? []
        history = try container.decodeIfPresent([GitHubRelease].self, forKey: .history) ?? []
        translations = try container.decodeIfPresent([GitHubReleaseTranslation].self, forKey: .translations) ?? []
    }

    public var isEmpty: Bool {
        latestByRepo.isEmpty && history.isEmpty && translations.isEmpty
    }

    public func latestRelease(for repoID: Int64) -> GitHubRelease? {
        latestByRepo.first { $0.repoID == repoID }
    }

    public func translation(for releaseID: Int64, language: String) -> GitHubReleaseTranslation? {
        translations.first { $0.releaseID == releaseID && $0.language == language }
    }

    public func isTranslationFresh(_ translation: GitHubReleaseTranslation, now: Date = Date()) -> Bool {
        now.timeIntervalSince(translation.translatedAt) < Self.translationAge
    }

    /// 去重、保留 7 天内、按发布时间倒序、截断 100 条。latestByRepo 单独保留（版本锚点不能过期）。
    public mutating func cleanup(now: Date = Date()) {
        var seenLatest = Set<Int64>()
        latestByRepo = latestByRepo.filter { seenLatest.insert($0.repoID).inserted }

        var seenHistory = Set<Int64>()
        let filtered = history.filter { release in
            guard seenHistory.insert(release.id).inserted else { return false }
            guard let date = release.displayDate else { return false }
            return now.timeIntervalSince(date) < Self.cacheAge
        }
        history = Array(filtered.sorted { lhs, rhs in
            let l = lhs.displayDate ?? .distantPast
            let r = rhs.displayDate ?? .distantPast
            if l != r { return l > r }
            return lhs.id > rhs.id
        }.prefix(Self.maxHistoryCount))

        var seenTranslations = Set<String>()
        let fresh = translations.filter { item in
            guard now.timeIntervalSince(item.translatedAt) < Self.translationAge else { return false }
            return seenTranslations.insert("\(item.releaseID)-\(item.language)").inserted
        }
        translations = Array(fresh.sorted { $0.translatedAt > $1.translatedAt }
            .prefix(Self.maxTranslationCount))
    }

    public mutating func upsertTranslation(_ translation: GitHubReleaseTranslation) {
        translations.removeAll {
            $0.releaseID == translation.releaseID && $0.language == translation.language
        }
        translations.insert(translation, at: 0)
        if translations.count > Self.maxTranslationCount {
            translations.removeLast(translations.count - Self.maxTranslationCount)
        }
    }
}

public struct GitHubRateLimit: Equatable, Sendable {
    public let limit: Int
    public let remaining: Int
    public let resetAt: Date?

    public init(limit: Int, remaining: Int, resetAt: Date?) {
        self.limit = limit
        self.remaining = remaining
        self.resetAt = resetAt
    }
}

public struct GitHubStarsSyncSummary: Equatable, Sendable {
    public let mode: GitHubStarsSyncMode
    public let added: Int
    public let removed: Int
    public let total: Int

    public init(mode: GitHubStarsSyncMode, added: Int, removed: Int, total: Int) {
        self.mode = mode
        self.added = added
        self.removed = removed
        self.total = total
    }
}