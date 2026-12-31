import CoreGraphics
import Foundation

/// 设置窗自绘控件（方案 B · 2026-12-31）的专属几何：开关、弹层菜单、数字框。
///
/// 三个壳（24 / 28 / 32）在 `Layout.Metric.control*Height`；这里只放「不属于任何壳」的形状：
/// 圆的开关轨与旋钮、弹层里的行。全部与 `Layout` 一样是纯常量，
/// AppKit 层可直接引用，不依赖主 Actor。
public extension Layout {
    enum ControlMetrics {
        // MARK: 开关 MKSwitch（轨道 36×20，旋钮 16，命中区 44×28）
        public static let switchTrackWidth: CGFloat = 36
        public static let switchTrackHeight: CGFloat = 20
        public static let switchKnobDiameter: CGFloat = 16
        /// 按下未松时旋钮拉伸到的宽度（朝滑动方向拉伸 4，贴边 2 不动）
        public static let switchKnobPressedWidth: CGFloat = 20
        public static let switchKnobInset: CGFloat = 2
        public static let switchHitWidth: CGFloat = 44
        public static let switchHitHeight: CGFloat = 28

        // MARK: 弹层菜单 MKDropdown（玻璃 r14，内边距 4，行 28 · r8）
        public static let menuRowHeight: CGFloat = 28
        public static let menuPadding: CGFloat = 4
        public static let menuMinWidth: CGFloat = 96
        public static let menuIdealWidth: CGFloat = 140
        public static let menuMaxWidth: CGFloat = 240
        /// 菜单最多显示 8 行，再多就滚动：8 × 28 + 8 = 232
        public static let menuMaxRows: Int = 8
        public static let menuRowCornerRadius: CGFloat = 8

        // MARK: 输入壳 MKTextField / MKNumberStepper（32 高 · r8）
        /// 字段壳里文字的左内缩（对审计 §04 4.1 的修正：16 → 12，96 列数字框才放得下两个 24 键）
        public static let fieldPaddingLeading: CGFloat = 12
        /// 没有行尾附件时的右内缩
        public static let fieldPaddingTrailing: CGFloat = 8
        /// 行尾有附件（清除钮 / 添加钮）时的右内缩
        public static let fieldAccessoryTrailing: CGFloat = 4
        /// 数字框总宽 = `SettingsChrome.fieldColumnWidth`（96），壳内左右各 4，两个 24 键，中间 40 给值
        public static let numberStepperPadding: CGFloat = 4
        public static let numberStepperKey: CGFloat = 24
        public static let numberStepperValueWidth: CGFloat = 40

        // MARK: 步进键按住连发
        /// 按住多久后开始连发
        public static let stepLongPressDelay: TimeInterval = 0.4
        /// 连发间隔
        public static let stepRepeatInterval: TimeInterval = 0.06
        /// PageUp / PageDown 一次走的步数倍数（↑↓ 走 1 倍 `step`）
        public static let stepPageMultiplier: Int = 10
    }
}
