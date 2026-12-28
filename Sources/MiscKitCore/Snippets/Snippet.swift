import Foundation

/// 一条文本片段：输入关键词命中后，把展开后的内容复制到剪贴板。
public struct Snippet: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var keyword: String
    public var title: String
    public var content: String

    public init(id: UUID = UUID(), keyword: String, title: String, content: String) {
        self.id = id
        self.keyword = keyword
        self.title = title
        self.content = content
    }
}

public enum SnippetValidationError: Error, LocalizedError, Equatable {
    case emptyKeyword
    case keywordHasWhitespace
    case reservedKeyword(String)
    case conflictingKeyword(String, owner: String)
    case duplicateKeyword(String)
    case emptyTitle
    case emptyContent

    public var errorDescription: String? {
        switch self {
        case .emptyKeyword: return L10n.Snippet.Error.emptyKeyword
        case .keywordHasWhitespace: return L10n.Snippet.Error.keywordWhitespace
        case .reservedKeyword(let keyword): return L10n.Snippet.Error.reservedKeyword(keyword)
        case .conflictingKeyword(let keyword, let owner):
            return L10n.Snippet.Error.conflictingKeyword(keyword, owner)
        case .duplicateKeyword(let keyword): return L10n.Snippet.Error.duplicateKeyword(keyword)
        case .emptyTitle: return L10n.Snippet.Error.emptyTitle
        case .emptyContent: return L10n.Snippet.Error.emptyContent
        }
    }
}