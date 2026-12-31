import SwiftUI

/// 颜色与玻璃参数的唯一来源。视图层禁止出现字面量色值（`ContrastAuditTests` 拦）。
/// 尺寸/间距/时长见 `Layout`。
@MainActor
public enum Theme {
    /// 系统强调色。**只给系统对话框**（alert、NSOpenPanel 等 OS 自己的界面）用。
    /// 设置窗 2026-12-31 起全部自绘（方案 B）：开关、滑杆、分段、焦点环都不再引用它，
    /// 界面里唯一的强调是墨色本身。
    public static var accent: Color { Color(nsColor: .controlAccentColor) }

    /// 界面里唯一的"强调"就是墨色本身（2026-12-14 定）：
    /// 选中方块、命中片段、进度环全部改用它，把原来的系统蓝从主动作里撤掉。
    /// 设置窗自绘控件（2026-12-31 方案 B）同样只认墨色：开关开态、滑杆已填段、
    /// 分段选中、主按钮全部走 ink，系统蓝在设置窗里归零。
    public static var ink: Color { Color(nsColor: .labelColor) }

    /// 图标底色块用的那小组颜色。只给「图标井」上色 —— 文字、选中、玻璃仍然走墨色。
    /// 这是 Apple 真正上色的地方（系统设置侧栏、Spotlight 结果），也是这版被说"太素"的地方。
    public enum Palette {
        public static var graphite: Color { Color(nsColor: .systemGray) }
        public static var blue: Color { Color(nsColor: .systemBlue) }
        public static var indigo: Color { Color(nsColor: .systemIndigo) }
        public static var teal: Color { Color(nsColor: .systemTeal) }
        public static var cyan: Color { Color(nsColor: .systemCyan) }
        public static var green: Color { Color(nsColor: .systemGreen) }
        public static var amber: Color { Color(nsColor: .systemOrange) }
        public static var violet: Color { Color(nsColor: .systemPurple) }
        public static var pink: Color { Color(nsColor: .systemPink) }
        /// 第九块：色彩工具的图标井。八块已经被现有工具占满，新功能才补这一档。
        public static var mint: Color { Color(nsColor: .systemMint) }
        /// 第十块：JSON 工具的图标井。
        public static var brown: Color { Color(nsColor: .systemBrown) }
    }

    /// 压在彩色图标井上的符号：饱和底色上一律白色，深浅外观都不换。
    public static var onTint: Color { .white }

    /// 压在**任意色块**上的字（色彩工具里的色卡、大色块）。
    /// 这两个黑白不是界面配色，而是相对色块本身算出来的选择：色块是数据，可能是任何亮度，
    /// 跟当前是深色还是浅色外观无关。所以它留在 `Theme` 里，但不走语义色。
    public static func onSwatch(darkText: Bool) -> Color {
        darkText ? .black : .white
    }

    /// 面板结果行左侧方块的底色，按工具分。应用行不会用到（它显示真实图标）。
    public static func toolTint(_ id: ToolID) -> Color {
        switch id {
        case .files: return Palette.blue
        case .otp: return Palette.green
        case .calc: return Palette.amber
        case .color: return Palette.mint
        case .json: return Palette.brown
        case .memo: return Palette.amber
        case .snippet: return Palette.violet
        case .reminder: return Palette.cyan
        case .hosts: return Palette.indigo
        case .quicklink: return Palette.teal
        case .dictionary: return Palette.violet
        case .meeting: return Palette.pink
        case .githubStars: return Palette.teal
        case .translate: return Palette.blue
        case .networkMonitor: return Palette.blue
        default: return Palette.graphite
        }
    }

    /// 流量图表的下载/上传两条色：下载用系统蓝、上传用系统橙，深浅外观自动适配，视图层不再写字面色。
    public static var trafficDownload: Color { Palette.blue }
    public static var trafficUpload: Color { Palette.amber }

    /// 压在墨色上的字：浅色外观为白、深色外观为近黑，跟着 `ink` 反向走。
    public static var inkInverted: Color { Color(nsColor: .textBackgroundColor) }

    /// 全项目的玻璃**一律不上色**（2026-10-21 定案）：给玻璃加 tint 会把文字冲掉，
    /// 实测薄荷色选中胶囊让副标题与序号都读不出来。Apple 没给 Glass 的 opacity，
    /// 所以连"轻一点"这个选项都没有 —— 要么纯色要么不加。
    /// 这里只存语义档位；26 才有的原生 `Glass` 由 `PanelGlassStyle.swiftUI` 在视图层映射。
    public static let panelGlass: PanelGlassStyle = .regular

    /// 设置窗玻璃底下的那层**中性底衬**：他要"稍微有点透就行"，而 `Glass` 没有 opacity，
    /// 想少透只能垫东西。它不是当年那个"压暗层"（那是把内容往下压），也不许换成材质 ——
    /// 只准出现在 `Components.swift` 的 `ChromeGlass` 里一处，由 `ContrastAuditTests` 钉住。
    public static func chromeBacking(for scheme: ColorScheme) -> Color {
        Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.80 : 0.74)
    }
    /// 系统「降低透明度」时面板的**不透明底**（此时不许用玻璃）。
    /// 它以前也是那层可拧的着色层，那个功能 2026-10-22 删了，这里只剩全不透明这一种用法。
    public static func dimColor(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(nsColor: .black) : Color(nsColor: .white)
    }

    public static var secondaryText: Color { Color(nsColor: .secondaryLabelColor) }
    /// 玻璃上承载信息的小字（副标题、说明、计数）用的次级色。
    ///
    /// 为什么不用 `secondaryLabelColor`：它是 α0.50/0.55，而 `ContrastAudit` 算下来
    /// 玻璃上任何底衬档位都到不了小字 4.5:1 的门槛（浅色外观需要底衬 α≥1.00，即完全不透明）。
    /// 这里从 `labelColor` 派生，仍然是语义色，不引入任何字面量。
    public static var textBody: Color { Color(nsColor: .labelColor).opacity(0.85) }
    /// 压在玻璃上的**行标签**用满强度 labelColor。
    /// 为什么不用 `textBody`（0.85）：`.glassEffect` 会给包在里面的文字上 vibrancy，
    /// 白色桌面上 0.85 被冲淡到"看着发灰"（他连着两轮说"还是有点底"）。
    /// 玻璃仍然一层、仍然不上色，这里只是不再自己先打八五折。
    public static var rowText: Color { Color(nsColor: .labelColor) }
    /// 只用于装饰与占位（水印、禁用态点缀）。承载信息的文字一律用 `textBody` 以上。
    public static var decorationOnly: Color { Color(nsColor: .tertiaryLabelColor) }
    /// 应用图标角上那个「正在运行」的点。绿色是要一眼看见"它开着"，跟命中高亮无关。
    public static var runningDot: Color { Color(nsColor: .systemGreen) }
    /// 输入框提示词。用系统给 placeholder 的那一档，和 AppKit 自绘时一字不差。
    public static var searchHint: Color { Color(nsColor: .placeholderTextColor) }
    public static var hairline: Color { Color(nsColor: .separatorColor) }
    /// 描边三档（审计 §04，方案 B 起自绘控件统一走这三档，不再手写透明度小数）：
    /// `border` = 分隔线（hairline 原值）· `borderSubtle` = 壳与卡片的静息边（×0.6）·
    /// `borderActive` = 开启 / 聚焦边（ink × 0.28）。
    public static var border: Color { hairline }
    public static var borderSubtle: Color { hairline.opacity(0.6) }
    public static var borderActive: Color { ink.opacity(0.28) }
    /// 键盘焦点环：输入类用 1.0pt `borderActive`，其余控件外扩 2pt 的 1pt 环用这一档。
    public static var focusRing: Color { ink.opacity(0.36) }
    /// 自绘开关与滑杆的旋钮（2026-12-31 方案 B）。
    /// 规则：旋钮压在墨上就反色（`inkInverted`），压在浅底上就常亮（本令牌）。
    /// 浅色外观是白；深色外观近白（labelColor × 0.92），不写死白 —— 深色底上要让边读得出来。
    public static func controlKnob(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(nsColor: .labelColor).opacity(0.92) : Color(nsColor: .white)
    }
    public static var rowSelection: Color { Color(nsColor: .unemphasizedSelectedContentBackgroundColor) }
    public static var tileFill: Color { Color(nsColor: .quaternaryLabelColor) }
    public static var tileText: Color { Color(nsColor: .labelColor) }
    public static var keycapFill: Color { Color(nsColor: .quaternaryLabelColor) }
    public static var keycapText: Color { Color(nsColor: .secondaryLabelColor) }
    public static var chipFill: Color { Color(nsColor: .quaternaryLabelColor).opacity(0.55) }
    /// 胶囊选中态的字：压在墨色上，不能写死白色（深色外观墨色是白的）。
    public static var chipSelectedText: Color { Color(nsColor: .textBackgroundColor) }
    public static var warningText: Color { Color(nsColor: .systemOrange) }
    public static var errorText: Color { Color(nsColor: .systemRed) }
    public static var successText: Color { Color(nsColor: .systemGreen) }
    /// 唯一允许出现在"时间将尽"上的暖色：倒计时最后 5 秒。
    public static var ember: Color { Color(nsColor: .systemOrange) }
    /// 可编辑行的底衬（稿纸当前行、输入框）。只比纸面深一点点，
    /// 不能再用 `previewFill` —— 那是不透明灰，一整条横过去像选中了一块水泥。
    public static func editWell(for scheme: ColorScheme) -> Color {
        Color(nsColor: .labelColor).opacity(scheme == .dark ? 0.10 : 0.055)
    }
    /// 内容层（列表/分组）压在玻璃上的那层极淡底衬。0 就是不铺。
    /// P2 的"内容 well"只由这一个数控制，觉得太厚/太薄就改它。
    public static func contentWell(for scheme: ColorScheme) -> Color {
        Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.34 : 0.30)
    }
    public static var previewFill: Color { Color(nsColor: .underPageBackgroundColor).opacity(0.35) }
    /// 多选行与批量操作按钮的强调色铺底。
    public static var multiSelectionFill: Color { ink.opacity(0.10) }
    public static var errorFill: Color { Color(nsColor: .systemRed).opacity(0.09) }
    /// 警告态曾经没有自己的铺底色，`OTPPane` 只能写 `warning ? errorFill : errorFill`。
    public static var warningFill: Color { Color(nsColor: .systemOrange).opacity(0.10) }
    public static var successFill: Color { Color(nsColor: .systemGreen).opacity(0.10) }
    /// 侧栏标签**悬浮**那一层灰：比选中浅一档，且永远不上色。
    /// 曾经用 `quaternaryLabelColor.opacity(0.7)`（≈α0.07）—— 白色桌面上完全看不见，
    /// 悬浮态等于没有。tertiary 是这一层能到的下限，仍然只是装饰，不承载文字。
    public static var rowHover: Color { Color(nsColor: .tertiaryLabelColor) }
    /// 结果行 / 筛选 chip / 轻量控件共用的悬浮底：比 `rowHover` 稍实一档，
    /// 压在玻璃上要能读出来“鼠标在这里”，但仍不承载文字。
    public static var controlHoverFill: Color {
        Color(nsColor: .tertiaryLabelColor).opacity(0.30)
    }
    /// 设置左栏的两档底色：同一块浅灰（tertiaryLabel 自适应深浅外观），悬浮轻、选中重。
    /// 不与 `rowHover` 合并：那一档叠在提醒浮层的深色卡上，语义不同。
    public static var sidebarHoverFill: Color {
        Color(nsColor: .tertiaryLabelColor).opacity(0.30)
    }
    public static var sidebarSelectedFill: Color {
        Color(nsColor: .tertiaryLabelColor).opacity(0.55)
    }

    /// 玻璃外框与内容卡的投影色：浅色桌面上玻璃边几乎不存在，
    /// 只有描边 + 投影才能把"这是一块面、卡片浮在它上面"读出来。
    public static var chromeShadow: Color { Color(nsColor: .black).opacity(0.18) }

    // MARK: 屏幕提醒（2026-10-26 取自验收 demo）

    /// 浮层背后的压暗层；厚度由 `ReminderOverlayChrome.scrimOpacity` 钉住。
    public static var reminderScrim: Color {
        Color(nsColor: .black).opacity(ReminderOverlayChrome.scrimOpacity)
    }

    /// 水滴 / 伸展小人的上下两道渐变色。浅色与深色各一组，取自 demo 的 sRGB。
    public static func reminderHue(for kind: ReminderKind,
                                   scheme: ColorScheme) -> (top: Color, bottom: Color) {
        switch (kind, scheme) {
        case (.water, .dark):
            return (Color(red: 0.525, green: 0.639, blue: 0.718),
                    Color(red: 0.310, green: 0.439, blue: 0.529))
        case (.water, _):
            return (Color(red: 0.612, green: 0.722, blue: 0.796),
                    Color(red: 0.373, green: 0.514, blue: 0.608))
        case (.stand, .dark):
            return (Color(red: 0.698, green: 0.576, blue: 0.451),
                    Color(red: 0.490, green: 0.373, blue: 0.263))
        case (.stand, _):
            return (Color(red: 0.765, green: 0.647, blue: 0.525),
                    Color(red: 0.561, green: 0.435, blue: 0.314))
        }
    }

    /// 提醒卡的主按钮：墨色底 + 反色字，和 demo 一致（不用系统强调色）。
    public static func reminderPrimaryFill(for scheme: ColorScheme) -> Color {
        Color(nsColor: .labelColor).opacity(scheme == .dark ? 0.92 : 0.88)
    }

    public static func reminderPrimaryText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(nsColor: .black) : Color(nsColor: .white)
    }
}

