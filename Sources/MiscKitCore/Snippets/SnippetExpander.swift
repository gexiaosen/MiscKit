import AppKit
import Foundation

/// 文本片段占位符展开。可注入时间/日历/剪贴板/UUID，方便单测确定性。
public enum SnippetExpander {
    public static let placeholders = ["{date}", "{time}", "{datetime}", "{uuid}", "{clipboard}"]

    /// 搜索结果的安全预览。动态占位符留到执行时再展开；剪贴板只用说明文字代替。
    /// 这里刻意不接收任何剪贴板闭包，从 API 上杜绝预览路径读取真实内容。
    public static func preview(_ template: String, clipboardPlaceholder: String) -> String {
        template.replacingOccurrences(of: "{clipboard}", with: clipboardPlaceholder)
    }

    public static func expand(
        _ template: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        clipboard: () -> String? = { NSPasteboard.general.string(forType: .string) },
        uuid: () -> String = { UUID().uuidString }
    ) -> String {
        guard template.contains("{") else { return template }
        var result = template

        if template.contains("{date}") || template.contains("{time}") || template.contains("{datetime}") {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            let date = String(format: "%04d-%02d-%02d",
                              parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            result = result.replacingOccurrences(of: "{date}", with: date)
            result = result.replacingOccurrences(of: "{time}", with: time)
            result = result.replacingOccurrences(of: "{datetime}", with: "\(date) \(time)")
        }
        if template.contains("{uuid}") {
            result = result.replacingOccurrences(of: "{uuid}", with: uuid())
        }
        // 剪贴板最后填：避免剪贴板里的 "{uuid}" 之类的文字被二次展开。
        if template.contains("{clipboard}") {
            let clip = clipboard() ?? ""
            result = result.replacingOccurrences(of: "{clipboard}", with: clip)
        }
        return result
    }
}