import CoreGraphics
import Foundation

/// 与 SwiftUI 无关的纯常量，供 AppKit 层直接引用（不依赖主 Actor）。
public enum Layout {
    public enum SpacingValue {
        /// 行的水平内缩：行圆角 = 列表圆角 − 这个值，二者同心
        public static let rowPadding: CGFloat = 10
    }

    public enum Metric {
        /// 期望宽度（点）。2x 屏上 750pt = 1500px
        public static let panelWidth: CGFloat = 750
        public static let panelWidthRatioOnSmallScreen: CGFloat = 0.92
        public static let panelMinWidth: CGFloat = 360
        public static let collapsedHeight: CGFloat = 60
        public static let maxContentHeight: CGFloat = 620
        public static let barHeight: CGFloat = 60
        /// 面板四角统一半径。收起与展开同形，展开只是向下拉伸，角部不跳变。
        /// 2026-10-22 定 20：先按 `barHeight / 2 = 30` 做成完整胶囊，你判"太圆、和其他项目不一致"
        /// （Selected 8/4/6、MoonPal 14/10/12、DentCore 24）。20 是"比系统卡片松一档、但不是胶囊"。
        /// 2026-12-14 提到 22：对齐 iOS 26 内容卡的 26pt 一档，同时仍明显小于胶囊。
        /// ⚠ 这是观感取值，不是官方数值 —— Apple 没公布过面板/popover 的圆角。
        /// 派生量都跟着它走：文字内缩 = 半径 + 12 = 34，行圆角 = 同心(半径, 8) = 14。
        public static let panelRadius: CGFloat = 22
        public static let panelGap: CGFloat = 10
        /// 让开圆角的文字内缩距离（= 半径 + 一点余量）
        public static let barTextInset: CGFloat = panelRadius + 12
        /// 结果列表在容器内的水平内缩，用于算同心圆
        public static let listInset: CGFloat = 8
        /// 列表底部留白必须与左右内缩一致，选中行才能和面板四角同心
        public static let listBottomInset: CGFloat = listInset
        /// 行间距：算列表视口高度时必须计入，否则最后一行会被 ScrollView 裁掉
        public static let rowSpacing: CGFloat = 2
        /// 行的圆角与容器同心：外层半径 − 内缩距离
        public static let rowCornerRadius: CGFloat = Layout.concentric(panelRadius, inset: listInset)
        /// 序号方块 / 站点字母标。不嵌在行的角上，同心规则不适用：
        /// 32pt 方块取 9（≈28%，参考规范里 32pt icon well 的 9–10）。
        public static let tileCornerRadius: CGFloat = 9
        public static let maxVisibleRows: Int = 8
        public static let maxVisibleFileRows: Int = 7
        public static let fileChipsHeight: CGFloat = 36
        public static let fileFooterHeight: CGFloat = 30
        public static let filePaneGap: CGFloat = 8
        public static let fileNoticeHeight: CGFloat = 22
        public static let previewWidth: CGFloat = 286
        /// 分栏预览的最小高度：保证 7 个属性字段不被裁切，行数少时不塌陷
        public static let filePreviewMinHeight: CGFloat = 220
        /// 卡片内部小块的圆角：比行小一档，同样走同心（面板 22 − 内缩 10）。
        public static let innerCornerRadius: CGFloat = 12
        public static let topInsetRatio: CGFloat = 0.15
        /// 行高。2026-12-14 由 52 提到 56：副标题从 11pt 抬到 12pt 后，
        /// 52 会把两行文字压在一起；56 也让右侧验证码有呼吸空间。
        public static let rowHeight: CGFloat = 56
        public static let rowHeightCompact: CGFloat = 40
        public static let previewBreakpoint: CGFloat = 620
        public static let tile: CGFloat = 32
        /// 设置窗自绘控件（2026-12-31 方案 B）的三档壳：
        /// Key 24（步进键、文字按钮、图标按钮）· Control 28（次级按钮、下拉触发器）· Field 32（输入框、数字框）。
        /// 圆角只有两把尺：壳 8，键 6（= 8 − 2 同心）。不允许再出现 26 / 30 / 36 这类夹在中间的控件高度。
        public static let controlSmHeight: CGFloat = 24
        public static let controlMdHeight: CGFloat = 28
        public static let controlLgHeight: CGFloat = 32
        public static let controlCornerRadius: CGFloat = 8
        public static let controlKeyCornerRadius: CGFloat = 6
        /// 设置页两段切换：外轨 28 = 内胶囊 24 + 上下各 2；
        /// 外轨与其它控件同用 8（方案 B 收紧），内胶囊按同心推导 = 8 − 2 = 6。
        public static let segmentedTrackHeight: CGFloat = 28
        public static let segmentedTrackInset: CGFloat = 2
        public static let segmentedItemHeight: CGFloat = 24
        public static let segmentedItemWidth: CGFloat = 88
        public static let segmentedTrackCornerRadius: CGFloat = controlCornerRadius
    }

    /// macOS 同心圆规则：内层半径 = 外层半径 − 内缩距离。
    public static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(0, outer - inset)
    }

    /// 列表高度只留一个算法：行数、行间距、留白一次算清，视图不得再手工相加。
    public static func listHeight(rows: Int, verticalPadding: CGFloat = Metric.listBottomInset) -> CGFloat {
        let count = max(rows, 0)
        guard count > 0 else { return verticalPadding }
        return CGFloat(count) * Metric.rowHeight
            + CGFloat(count - 1) * Metric.rowSpacing
            + verticalPadding
    }

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    public enum Motion {
        public static let summon: TimeInterval = 0.14
        public static let dismiss: TimeInterval = 0.10
        public static let resize: TimeInterval = 0.18
        public static let reorder: TimeInterval = 0.18

        /// 结果行首次展开的浮入时长；配合 `staggerStep` 递延出级联
        public static let rowReveal: TimeInterval = 0.12
        /// 级联的逐行间隔（只前 8 行参与，长列表不拖延）
        public static let staggerStep: TimeInterval = 0.012
        /// 级联窗口：列表出现后这段时间内新到的行才带延迟，之后的输入直接出现
        public static let staggerWindow: TimeInterval = 0.45
        /// 数字滚动（稿纸结果、OTP 验证码轮换、校准值）
        public static let numericRoll: TimeInterval = 0.22
        /// 设置页签切换
        public static let tabSwitch: TimeInterval = 0.12
        /// 错误抖动的一个节拍（总时长约 4 拍）
        public static let errorShake: TimeInterval = 0.05
        /// ⌘ 数字提示弹出
        public static let shortcutHint: TimeInterval = 0.10
        /// 结果行 / chip 的鼠标悬浮反馈
        public static let hoverFeedback: TimeInterval = 0.10
        /// 关于页新版本文字、侧栏红点出现
        public static let statusReveal: TimeInterval = 0.12
        /// 共用 toast 进出
        public static let toast: TimeInterval = 0.16
        /// 设置窗首次打开淡入
        public static let settingsOpen: TimeInterval = 0.12
        /// 命令列表 ↔ 工作区切换
        public static let workspaceSwitch: TimeInterval = 0.12
        /// 屏幕提醒卡的入场
        public static let reminderEntrance: TimeInterval = 0.24
        public static let reminderBounce: Double = 0.15
        /// 拖拽落点让位时的回弹
        public static let dropBounce: Double = 0.25
        /// 拖拽时其他行让位的回弹
        public static let shiftBounce: Double = 0.12
    }
}
