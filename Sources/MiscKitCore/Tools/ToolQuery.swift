import Foundation

enum ToolQuery {
    /// `词典 apple` → `apple`；只打了关键词 → 空串；没打关键词 → nil。
    /// 支持多词关键词（如 `github stars`）：按完整短语优先匹配，剩余内容原样保留。
    static func strip(_ keywords: Set<String>, from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let ordered = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { lhs, rhs in
                let lc = lhs.split(whereSeparator: \.isWhitespace).count
                let rc = rhs.split(whereSeparator: \.isWhitespace).count
                return lc != rc ? lc > rc : lhs.count > rhs.count
            }
        for keyword in ordered {
            let tokens = keyword.lowercased().split(whereSeparator: \.isWhitespace)
            guard !tokens.isEmpty else { continue }
            var cursor = trimmed.startIndex
            var matched = true
            for token in tokens {
                while cursor < trimmed.endIndex, trimmed[cursor].isWhitespace {
                    cursor = trimmed.index(after: cursor)
                }
                let start = cursor
                while cursor < trimmed.endIndex, !trimmed[cursor].isWhitespace {
                    cursor = trimmed.index(after: cursor)
                }
                guard cursor > start, trimmed[start..<cursor].lowercased() == token else {
                    matched = false
                    break
                }
            }
            guard matched else { continue }
            if cursor == trimmed.endIndex { return "" }
            return trimmed[cursor...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}
