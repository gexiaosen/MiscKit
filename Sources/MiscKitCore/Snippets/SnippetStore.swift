import Foundation
import Observation

/// 文本片段存储：`Application Support/MiscKit/snippets.json`。
@MainActor
@Observable
public final class SnippetStore {
    public static let shared = SnippetStore()

    public static var defaultFileURL: URL {
        AppStoragePaths.file("snippets.json")
    }

    /// 列片段用的保留词，不许被当作片段关键词。
    public static let reservedKeywords: Set<String> = [
        "snippet", "snippets", "snip", "片段", "文本片段", "pianduan",
    ]

    public private(set) var snippets: [Snippet] = []

    @ObservationIgnored private let fileURL: URL

    public init(fileURL: URL = SnippetStore.defaultFileURL) {
        self.fileURL = fileURL
        snippets = Self.load(from: fileURL)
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

    public func add(_ snippet: Snippet) throws {
        var normalized = snippet
        normalized.keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.content = snippet.content.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(normalized, editing: nil)
        snippets.append(normalized)
        persist()
    }

    public func update(_ snippet: Snippet) throws {
        var normalized = snippet
        normalized.keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.content = snippet.content.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(normalized, editing: snippet.id)
        guard let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
        snippets[index] = normalized
        persist()
    }

    public func remove(id: UUID) {
        snippets.removeAll { $0.id == id }
        persist()
    }

    public func validate(_ snippet: Snippet, editing: UUID?) throws {
        let keyword = snippet.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw SnippetValidationError.emptyKeyword }
        guard !keyword.contains(where: \.isWhitespace) else {
            throw SnippetValidationError.keywordHasWhitespace
        }
        if Self.reservedKeywords.contains(keyword.lowercased()) {
            throw SnippetValidationError.reservedKeyword(keyword)
        }
        if let other = self.snippet(keyword: keyword), other.id != editing {
            throw SnippetValidationError.duplicateKeyword(other.keyword)
        }
        guard !snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SnippetValidationError.emptyTitle
        }
        guard !snippet.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SnippetValidationError.emptyContent
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snippets)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("MiscKit 文本片段保存失败: %@", error.localizedDescription)
        }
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