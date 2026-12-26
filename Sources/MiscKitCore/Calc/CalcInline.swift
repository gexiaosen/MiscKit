import Foundation

/// 启动器里的即时计算：只认「完整算式」，不把普通搜索词和纯数字硬算成结果。
/// 求值、小数位和千分位全部走稿纸同一套 `CalcEvaluator` / `CalcFormat`。
public struct CalcInlineResult: Equatable, Sendable {
    public let expression: String
    public let value: Decimal
    public let formatted: String

    public init(expression: String, value: Decimal, formatted: String) {
        self.expression = expression
        self.value = value
        self.formatted = formatted
    }
}

public enum CalcInline {
    /// 启动器输入串的求值上限；超长串不参与即时计算，避免每次击键都解析一遍。
    public static let maxExpressionLength = 500

    /// `raw` 可以带 `=` 前缀强制按算式处理。未完成的算式、纯数字、日期样式输入返回 nil。
    public static func result(for raw: String, scale: CalcScale, grouping: Bool) -> CalcInlineResult? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var expression = trimmed
        let forced: Bool
        if expression.hasPrefix("=") {
            forced = true
            expression = String(expression.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            forced = false
        }
        guard !expression.isEmpty, expression.count <= maxExpressionLength else { return nil }
        guard forced || isExpression(expression) else { return nil }
        guard forced || !looksLikeDate(expression) else { return nil }

        guard case .success(let value) = CalcEvaluator.evaluate(expression) else { return nil }
        return CalcInlineResult(expression: expression, value: value,
                                formatted: CalcFormat.string(value, scale: scale, grouping: grouping))
    }

    /// 至少有一个运算符、括号、逗号或函数名才算算式；`2026` 这种纯数字不抢搜索。
    private static func isExpression(_ text: String) -> Bool {
        text.contains { char in
            char.isLetter || "+-*/%(),".contains(char)
        }
    }

    /// `2026-12-26` 既是合法减法也是日期；启动器里按日期处理，只有 `=` 强制前缀才计算。
    private static func looksLikeDate(_ text: String) -> Bool {
        let parts = text.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." })
        guard parts.count == 3, parts[0].count == 4 else { return false }
        return parts.allSatisfy { part in !part.isEmpty && part.allSatisfy(\.isNumber) }
    }
}