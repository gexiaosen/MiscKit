import Foundation
import Observation

/// 网址别名存储：功能自己的目录 `Features/quicklink/quicklinks.json`。
/// 旧版放在支持目录根部的 `quicklinks.json` 首次加载时一次性复制到这里（旧文件保留一个版本，回退安全）。
@MainActor
@Observable
public final class QuicklinkStore {
    public static let shared = QuicklinkStore(isAppShared: true)

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .quicklink).file("quicklinks.json")
    }

    /// 旧版文件位置（只读：迁移来源与迁移失败时的只读兜底）。
    public static var legacyFileURL: URL {
        AppStoragePaths.file("quicklinks.json")
    }

    public private(set) var links: [Quicklink] = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let isAppShared: Bool
    @ObservationIgnored private let snippetOwner: (String) -> String?
    @ObservationIgnored private let featureCustomKeywords: () -> [String: [String]]

    public init(fileURL: URL = QuicklinkStore.defaultFileURL,
                snippetOwner: @escaping (String) -> String? = { _ in nil },
                featureCustomKeywords: @escaping () -> [String: [String]] = { [:] },
                legacyFileURL: URL? = nil) {
        self.fileURL = fileURL
        self.isAppShared = false
        self.snippetOwner = snippetOwner
        self.featureCustomKeywords = featureCustomKeywords
        links = Self.loadOrMigrate(fileURL: fileURL, legacyFileURL: legacyFileURL)
    }

    private init(isAppShared: Bool) {
        self.fileURL = Self.defaultFileURL
        self.isAppShared = isAppShared
        self.snippetOwner = { _ in nil }
        self.featureCustomKeywords = { [:] }
        links = Self.loadOrMigrate(fileURL: Self.defaultFileURL, legacyFileURL: Self.legacyFileURL)
    }

    private static func loadOrMigrate(fileURL: URL, legacyFileURL: URL?) -> [Quicklink] {
        if let legacyFileURL, legacyFileURL != fileURL {
            FeatureBlob(fileURL: fileURL).migrateLegacyFile(legacyURL: legacyFileURL)
        }
        if FileManager.default.fileExists(atPath: fileURL.path) { return load(from: fileURL) }
        if let legacyFileURL { return load(from: legacyFileURL) }
        return []
    }

    public func link(keyword: String) -> Quicklink? {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return links.first { $0.keyword.lowercased() == key }
    }

    public func browse() -> [Quicklink] { links }

    /// 前缀命中排在包含命中前面；同分保持存储顺序（新加的在后面）。
    public func search(_ term: String) -> [Quicklink] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return links }
        var scored: [(rank: Int, index: Int, link: Quicklink)] = []
        for (index, link) in links.enumerated() {
            var best = 0
            for word in [link.keyword, link.title] {
                let w = word.lowercased()
                if w == q { best = max(best, 100) }
                else if w.hasPrefix(q) { best = max(best, 80) }
                else if w.contains(q) { best = max(best, 60) }
            }
            if best > 0 { scored.append((best, index, link)) }
        }
        scored.sort { lhs, rhs in
            lhs.rank == rhs.rank ? lhs.index < rhs.index : lhs.rank > rhs.rank
        }
        return scored.map(\.link)
    }

    static func normalized(_ link: Quicklink) -> Quicklink {
        var normalized = link
        normalized.keyword = link.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.title = link.title.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.template = link.template.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized
    }

    public func add(_ link: Quicklink) throws {
        let normalized = Self.normalized(link)
        try validate(normalized, editing: nil)
        var updated = links
        updated.append(normalized)
        try persist(updated)
        links = updated
    }

    public func update(_ link: Quicklink) throws {
        let normalized = Self.normalized(link)
        try validate(normalized, editing: link.id)
        guard let index = links.firstIndex(where: { $0.id == link.id }) else { return }
        var updated = links
        updated[index] = normalized
        try persist(updated)
        links = updated
    }

    public func remove(id: UUID) throws {
        let updated = links.filter { $0.id != id }
        guard updated.count != links.count else { return }
        try persist(updated)
        links = updated
    }

    public func validate(_ link: Quicklink, editing: UUID?) throws {
        try Self.validate(link, existing: links, editing: editing)
        let keyword = link.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = keyword.lowercased()
        if let editing, links.contains(where: { $0.id == editing && $0.keyword.lowercased() == key }) {
            return
        }
        if let owner = keywordConflictOwner(for: keyword) {
            throw QuicklinkValidationError.conflictingKeyword(keyword, owner: owner)
        }
    }

    private func keywordConflictOwner(for raw: String) -> String? {
        let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = keyword.lowercased()
        if let owner = ItemKeywordConflict.defaultFeatureOwner(for: key) {
            return owner
        }
        let custom = isAppShared ? FeatureKeywordStore.shared.custom : featureCustomKeywords()
        if let owner = ItemKeywordConflict.customFeatureOwner(for: key, custom: custom) {
            return owner
        }
        if isAppShared,
           let snippet = SnippetStore.shared.snippets.first(where: { $0.keyword.lowercased() == key }) {
            return L10n.Features.Keywords.snippetOwner(snippet.title)
        }
        return snippetOwner(key)
    }

    static func validate(_ link: Quicklink, existing: [Quicklink], editing: UUID?) throws {
        let keyword = link.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw QuicklinkValidationError.emptyKeyword }
        guard !keyword.contains(where: \.isWhitespace) else {
            throw QuicklinkValidationError.keywordHasWhitespace
        }
        if let other = existing.first(where: { $0.keyword.lowercased() == keyword.lowercased() }),
           other.id != editing {
            throw QuicklinkValidationError.duplicateKeyword(other.keyword)
        }
        guard !link.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw QuicklinkValidationError.emptyTitle
        }
        let template = link.template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else {
            throw QuicklinkValidationError.invalidTemplate(L10n.Quicklink.Error.templateEmpty)
        }
        guard let url = Quicklink(keyword: keyword, title: link.title, template: template).url(query: "x"),
              let scheme = url.scheme?.lowercased()
        else {
            throw QuicklinkValidationError.invalidTemplate(L10n.Quicklink.Error.templateScheme)
        }
        guard scheme == "http" || scheme == "https" else {
            throw QuicklinkValidationError.invalidTemplate(L10n.Quicklink.Error.templateScheme)
        }
    }

    /// 同 ID 或同关键词都保留本机；非法 URL 在任何写盘前抛出。
    public func merge(_ incoming: [Quicklink]) throws -> UserContentMergeResult {
        var updated = links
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
            } catch QuicklinkValidationError.duplicateKeyword(_) {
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
        links = updated
        return UserContentMergeResult(added: added, skipped: skipped)
    }

    private func persist(_ updated: [Quicklink]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(updated)
        try data.write(to: fileURL, options: .atomic)
    }

    /// 解不开的 JSON 先留一份 .broken 再当空列表跑：下一次 add 会用新内容覆盖原文件，
    /// 不留备份等于把用户手写的模板直接抹掉。
    private static func load(from url: URL) -> [Quicklink] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let links = try? JSONDecoder().decode([Quicklink].self, from: data) { return links }
        let backup = url.deletingPathExtension().appendingPathExtension("broken.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        NSLog("MiscKit 网址别名 JSON 解不开，已备份到 %@", backup.path)
        return []
    }
}
