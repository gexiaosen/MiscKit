import Foundation

/// 色彩：色值转换 + 中国传统色 / 日本传统色 / 渐变 / 收藏。
///
/// 两条入口：说"色彩"进来；或者直接把 `#3A7BD5` / `rgb(58,123,213)` / `hsl(210,60%,40%)`
/// 敲进启动器，第一行就是它 —— 后者才是这个工具真正的用法，取到一个色值时人通常不会先想词。
public struct ColorTool: Tool {
    public init() {}
    public let id = ToolID.color
    public var title: String { L10n.Tools.Color.title }
    public let symbol = "paintpalette.fill"
    public let capabilities: Set<Capability> = []
    public var entries: [String] { [L10n.Tools.Color.entry] }

    public let triggers: [TriggerDescriptor] = [
        TriggerDescriptor(code: "color", title: L10n.Tools.Color.trigger,
                          kind: .keyword(["colors", "color", "colour", "色彩", "颜色", "颜色助手", "secai", "yanse"])),
        TriggerDescriptor(code: "color-value", title: L10n.Color.tabValue,
                          kind: .regex(pattern: ColorTool.valuePattern, label: L10n.Color.tabValue)),
    ]

    /// 只认整段都是色值的输入：`abc` 这种半个十六进制不该弹出来抢应用名。
    public static let valuePattern = #"^(?:#[0-9a-fA-F]{3,8}|[0-9a-fA-F]{6}|rgba?\([^)]*\)|hsla?\([^)]*\))$"#

    public func results(for input: MatchInput, hit: MatchHit) -> [ToolResult] {
        let text = input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let value = ColorValue(text: text)
        var rows: [ToolResult] = []

        if let value {
            rows.append(ToolResult(toolID: id,
                                   title: L10n.Tools.Color.valueRow(value.hexString),
                                   subtitle: "\(value.rgbString) · \(value.hslString)",
                                   symbol: symbol,
                                   score: hit.score + 20,
                                   action: .openTool(id),
                                   source: title,
                                   highlight: "",
                                   key: "color:value:\(value.hexString)"))
        }

        let palette = ColorPaletteData.shared
        let subtitle = palette.isLoaded
            ? L10n.Tools.Color.paletteSummary(palette.chineseColorCount, palette.japan.count, palette.gradients.count)
            : ""
        rows.append(ToolResult(toolID: id,
                               title: L10n.Tools.Color.titleRow,
                               subtitle: subtitle,
                               symbol: symbol,
                               score: hit.score,
                               action: .openTool(id),
                               source: title,
                               highlight: "",
                               sortPriority: 6,
                               key: "color:open"))
        return rows
    }
}