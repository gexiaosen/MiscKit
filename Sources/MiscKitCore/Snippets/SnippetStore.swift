import Foundation
import Observation

/// 文本片段存储：功能自己的目录 `Features/snippet/snippets.json`。
/// 旧版放在支持目录根部的 `snippets.json` 首次加载时一次性复制到这里（旧文件保留一个版本，回退安全）。
@MainActor
@Observable
public final class SnippetStore {
    public static let shared = SnippetStore(isAppShared: true)

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .snippet).file("snippets.json")
    }

    /// 旧版文件位置（只读：迁移来源与迁移失败时的只读兜底）。
    public static var legacyFileURL: URL {
        AppStoragePaths.file("snippets.json")
    }

    /// 列片段用的保留词，不许被当作片段关键词。
    public static let reservedKeywords: Set<String> = Set(FeatureKeywordCatalog.defaultKeywords(for: .snippet))

    public private(set) var snippets: [Snippet] = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let isAppShared: Bool
    @ObservationIgnored private let quicklinkOwner: (String) -> String?
    @ObservationIgnored private let featureCustomKeywords: () -> [String: [String]]

    public init(fileURL: URL = SnippetStore.defaultFileURL,
                quicklinkOwner: @escaping (String) -> String? = { _ in nil },
                featureCustomKeywords: @escaping () -> [String: [String]] = { [:] },
                legacyFileURL: URL? = nil) {
        self.fileURL = fileURL
        self.isAppShared = false
        self.quicklinkOwner = quicklinkOwner
        self.featureCustomKeywords = featureCustomKeywords
        snippets = Self.loadOrMigrate(fileURL: fileURL, legacyFileURL: legacyFileURL)
    }

    private init(isAppShared: Bool) {
        self.fileURL = Self.defaultFileURL
        self.isAppShared = isAppShared
        self.quicklinkOwner = { _ in nil }
        self.featureCustomKeywords = { [:] }
        snippets = Self.loadOrMigrate(fileURL: Self.defaultFileURL, legacyFileURL: Self.legacyFileURL)
    }

    private static func loadOrMigrate(fileURL: URL, legacyFileURL: URL?) -> [Snippet] {
        if let legacyFileURL, legacyFileURL != fileURL {
            FeatureBlob(fileURL: fileURL).migrateLegacyFile(legacyURL: legacyFileURL)
        }
        if FileManager.default.fileExists(atPath: fileURL.path) { return load(from: fileURL) }
        if let legacyFileURL { return load(from: legacyFileURL) }
        return []
    }

    public func snippet(keyword: String) -> Snippet? {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return snippets.first { $0.keyword.lowercased() == key }
    }

    public func browse() -> [Snippet] { snippets }

    /// 关键词/名称/内容匹配，同 Quicklink：前缀在前、同分保持存储顺序。
    public func search(_ term: String) -> [Snippet] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return snippets }
        var scored: [(rank: Int, index: Int, snippet: Snippet)] = []
        for (index, snippet) in snippets.enumerated() {
            var best = 0
            for word in [snippet.keyword, snippet.title] {
                let w = word.lowercased()
                if w == q { best = max(best, 100) }
                else if w.hasPrefix(q) { best = max(best, 80) }
                else if w.contains(q) { best = max(best, 60) }
            }
            if snippet.content.lowercased().contains(q) { best = max(best, 40) }
            if best > 0 { scored.append((best, index, snippet)) }
        }
        scored.sort { lhs, rhs in
            lhs.rank == rhs.rank ? lhs.index < rhs.index : lhs.rank > rhs.rank
        }
        return scored.map(\.snippet)
    }

    static func normalized(_ snippet: Snippet) -> Snippet {
        var normalized = snippet
        normalized.keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.content = snippet.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized
    }

    public func add(_ snippet: Snippet) throws {
        let normalized = Self.normalized(snippet)
        try validate(normalized, editing: nil)
        var updated = snippets
        updated.append(normalized)
        try persist(updated)
        snippets = updated
    }

    public func update(_ snippet: Snippet) throws {
        let normalized = Self.normalized(snippet)
        try validate(normalized, editing: snippet.id)
        guard let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
        var updated = snippets
        updated[index] = normalized
        try persist(updated)
        snippets = updated
    }

    public func remove(id: UUID) throws {
        let updated = snippets.filter { $0.id != id }
        guard updated.count != snippets.count else { return }
        try persist(updated)
        snippets = updated
    }

    public func validate(_ snippet: Snippet, editing: UUID?) throws {
        try Self.validate(snippet, existing: snippets, editing: editing)
        let keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = keyword.lowercased()
        // 兼容旧数据：关键词没改时允许编辑标题/内容；改词必须解决冲突。
        if let editing, snippets.contains(where: { $0.id == editing && $0.keyword.lowercased() == key }) {
            return
        }
        if let owner = keywordConflictOwner(for: keyword) {
            throw SnippetValidationError.conflictingKeyword(keyword, owner: owner)
        }
    }

    private func keywordConflictOwner(for raw: String) -> String? {
        let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = keyword.lowercased()
        if let owner = ItemKeywordConflict.defaultFeatureOwner(for: key, excluding: .snippet) {
            return owner
        }
        let custom = isAppShared ? FeatureKeywordStore.shared.custom : featureCustomKeywords()
        if let owner = ItemKeywordConflict.customFeatureOwner(for: key, custom: custom) {
            return owner
        }
        if isAppShared,
           let link = QuicklinkStore.shared.links.first(where: { $0.keyword.lowercased() == key }) {
            return L10n.Features.Keywords.quicklinkOwner(link.title)
        }
        return quicklinkOwner(key)
    }

    static func validate(_ snippet: Snippet, existing: [Snippet], editing: UUID?) throws {
        let keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw SnippetValidationError.emptyKeyword }
        guard !keyword.contains(where: \.isWhitespace) else {
            throw SnippetValidationError.keywordHasWhitespace
        }
        if Self.reservedKeywords.contains(keyword.lowercased()) {
            throw SnippetValidationError.reservedKeyword(keyword)
        }
        if let other = existing.first(where: { $0.keyword.lowercased() == keyword.lowercased() }),
           other.id != editing {
            throw SnippetValidationError.duplicateKeyword(other.keyword)
        }
        guard !snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SnippetValidationError.emptyTitle
        }
        guard !snippet.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SnippetValidationError.emptyContent
        }
    }

    /// 同 ID 或同关键词都保留本机；非法内容在任何写盘前抛出。
    public func merge(_ incoming: [Snippet]) throws -> UserContentMergeResult {
        var updated = snippets
        var added = 0
        var skipped = 0
        for raw in incoming {
            guard !updated.contains(where: { $0.id == raw.id }) else {
                skipped += 1
                continue
            }
            let normalized = Self.normalized(raw)
            do {
                try Self.validate(normalized, existing: updated, editing: nil)
            } catch SnippetValidationError.duplicateKeyword(_) {
                skipped += 1
                continue
            }
            if keywordConflictOwner(for: normalized.keyword) != nil {
                skipped += 1
                continue
            }
            updated.append(normalized)
            added += 1
        }
        if added > 0 { try persist(updated) }
        snippets = updated
        return UserContentMergeResult(added: added, skipped: skipped)
    }

    private func persist(_ updated: [Snippet]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(updated)
        try data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [Snippet] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let snippets = try? JSONDecoder().decode([Snippet].self, from: data) { return snippets }
        let backup = url.deletingPathExtension().appendingPathExtension("broken.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        NSLog("MiscKit 文本片段 JSON 解不开，已备份到 %@", backup.path)
        return []
    }
}