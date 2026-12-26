import Foundation

/// 一条本机备忘：纯文本，自动保存。标题取第一行非空文字（派生，不另存）。
public struct Memo: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public let createdAt: Date
    public var updatedAt: Date
    /// 置顶只影响列表展示顺序，不改内容与更新时间。
    public var pinned: Bool

    public init(id: UUID = UUID(), text: String, createdAt: Date = Date(),
                updatedAt: Date? = nil, pinned: Bool = false) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.pinned = pinned
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, createdAt, updatedAt, pinned
    }

    /// 旧版本地文件与备份没有 `pinned` 字段，读入时默认 false。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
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