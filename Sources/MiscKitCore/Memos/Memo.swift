import Foundation

/// 一条本机备忘：纯文本，自动保存。标题取第一行非空文字（派生，不另存）。
public struct Memo: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public let createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), text: String, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// 第一条非空行。
    public var title: String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return (line?.isEmpty == false ? line! : L10n.Memo.untitled)
    }

    /// 折叠空白后的摘要，给列表与结果行做副标题。
    public var preview: String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let limit = 80
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}