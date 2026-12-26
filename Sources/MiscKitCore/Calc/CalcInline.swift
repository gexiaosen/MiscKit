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

    /// 启动器算式入口：只返回规范化的算式文本，不在启动器里显示结果。
    /// `raw` 可以带 `=` 前缀强制按算式处理；未完成、纯数字、日期样式返回 nil。
    public static func formulaExpression(for raw: String) -> String? {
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
        guard case .success = CalcEvaluator.evaluate(expression) else { return nil }
        return expression
    }

    /// 兼容旧调用：求值并格式化。启动器现在不再直接展示这个结果，只用于核心测试与复用。
    public static func result(for raw: String, scale: CalcScale, grouping: Bool) -> CalcInlineResult? {
        guard let expression = formulaExpression(for: raw),
              case .success(let value) = CalcEvaluator.evaluate(expression) else { return nil }
        return CalcInlineResult(expression: expression, value: value,
                                formatted: CalcFormat.string(value, scale: scale, grouping: grouping))
    }

    /// 稿纸里回车带到下一行的结果：不带千分位，保证下一行可以直接继续参与运算。
    public static func carriedResult(for expression: String, scale: CalcScale) -> String? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              case .success(let value) = CalcEvaluator.evaluate(trimmed) else { return nil }
        return CalcFormat.string(value, scale: scale, grouping: false)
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