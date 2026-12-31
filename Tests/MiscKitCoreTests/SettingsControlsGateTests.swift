import Foundation
import Testing

@testable import MiscKitCore

/// 设置窗自绘控件门禁（方案 B · 2026-12-31）。
///
/// 设置窗 13 个文件一律用自绘控件：`InkSwitch` / `MKDropdown` / `MKTextField` /
/// `MKNumberStepper` / `MKSegmented` / `MKButton`。
/// 系统原生控件不许回流；裸 `Button` 只留给 alert 内的 6 个系统按钮与 6 个自绘点击区
/// （侧栏 tab 行、功能卡片、详情返回、关键词词条删除叉、专注时段触发器与滚轮行）。
@MainActor
@Suite("设置窗自绘控件门禁")
struct SettingsControlsGateTests {
    private static let settingsFiles = [
        "UI/Settings/DataSettingsPane.swift",
        "UI/Settings/FeatureKeywordEditor.swift",
        "UI/Settings/FeaturesPane.swift",
        "UI/Settings/FocusScheduleSettings.swift",
        "UI/Settings/LauncherPane.swift",
        "UI/Settings/OTPBackupSettings.swift",
        "UI/Settings/QuicklinkPane.swift",
        "UI/Settings/SettingsPanes.swift",
        "UI/Settings/SettingsRootView.swift",
        "UI/Settings/SummonSettings.swift",
        "UI/Settings/TranslateSettingsPane.swift",
        "UI/Settings/UserContentBackupSettings.swift",
        "UI/NetworkMonitor/NetworkMonitorSettingsPane.swift",
    ]

    private func source(_ relative: String) throws -> String {
        let root = #filePath.components(separatedBy: "/Tests/").first!
        return try String(contentsOfFile: "\(root)/Sources/MiscKit/\(relative)", encoding: .utf8)
    }

    /// 去注释后再断言：注释里提到旧控件名不算回流，但代码里有就算。
    private func stripped(_ source: String) -> String {
        source
            .replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"//[^\n]*"#, with: "", options: .regularExpression)
    }

    private func count(_ pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    @Test("系统开关、分段、原生输入框、步进器、滑杆与系统按钮样式不再出现在设置窗")
    func nativeControlsAreGone() throws {
        let banned = [
            #"\.toggleStyle\(\.switch\)"#,
            #"\.pickerStyle\(\.segmented\)"#,
            #"\.textFieldStyle\(\.roundedBorder\)"#,
            #"(?<![A-Za-z0-9_])Stepper\("#,
            #"(?<![A-Za-z0-9_])Slider\("#,
            #"(?<![A-Za-z0-9_])Picker\("#,
            #"(?<![A-Za-z0-9_])SecureField\("#,
            #"(?<![A-Za-z0-9_])TextField\("#,
        ]
        for file in Self.settingsFiles {
            let text = stripped(try source(file))
            for pattern in banned {
                #expect(count(pattern, in: text) == 0,
                        "\(file) 出现 \(pattern)：设置窗只用 MK 自绘控件")
            }
            // 剩下的 Button 样式只准 `.plain`（自绘点击区），其余全走 MKButton
            let anyStyle = count(#"\.buttonStyle\("#, in: text)
            let plain = count(#"\.buttonStyle\(\.plain\)"#, in: text)
            #expect(anyStyle == plain,
                    "\(file) 还有非 .plain 的 buttonStyle（\(anyStyle - plain) 处）：请改用 MKButton")
            // 开关样式只准 .inkSwitch
            let anyToggleStyle = count(#"\.toggleStyle\("#, in: text)
            let ink = count(#"\.toggleStyle\(\.inkSwitch\)"#, in: text)
            #expect(anyToggleStyle == ink,
                    "\(file) 还有非 .inkSwitch 的 toggleStyle（\(anyToggleStyle - ink) 处）")
        }
    }

    @Test("每个 Toggle 都挂 .inkSwitch，没有漏网的系统开关")
    func everyToggleIsInk() throws {
        for file in Self.settingsFiles {
            let text = stripped(try source(file))
            let toggles = count(#"(?<![A-Za-z0-9_])Toggle\s*\("#, in: text)
            let ink = count(#"\.toggleStyle\(\.inkSwitch\)"#, in: text)
            #expect(toggles <= ink, "\(file) 有 \(toggles) 个 Toggle，却只有 \(ink) 个 .inkSwitch")
        }
    }

    @Test("裸 Button 总数不超过 12：6 个 alert 按钮 + 6 个自绘点击区")
    func rawButtonBudget() throws {
        var total = 0
        var breakdown: [String] = []
        for file in Self.settingsFiles {
            let text = stripped(try source(file))
            let n = count(#"(?<![A-Za-z0-9_])Button\s*[\({]"#, in: text)
            total += n
            if n > 0 { breakdown.append("\(file.split(separator: "/").last ?? ""): \(n)") }
        }
        #expect(total <= 12,
                "裸 Button 从 12 涨到 \(total)（\(breakdown.joined(separator: "，"))）：设置窗请用 MKButton")
    }

    @Test("旧控件高度字面量（26 / 30 / 36）不再出现在设置窗")
    func legacyControlHeightsAreGone() throws {
        let pattern = #"\.frame\(height:\s*(?:26|30|36)\s*\)"#
        for file in Self.settingsFiles {
            let text = stripped(try source(file))
            #expect(count(pattern, in: text) == 0,
                    "\(file) 还在写旧控件高度：请用 Layout.Metric.controlSmHeight / controlMdHeight / controlLgHeight")
        }
    }

    @Test("三壳高度、圆角与控件几何令牌钉死")
    func controlMetricsArePinned() {
        #expect(Layout.Metric.controlSmHeight == 24)
        #expect(Layout.Metric.controlMdHeight == 28)
        #expect(Layout.Metric.controlLgHeight == 32)
        #expect(Layout.Metric.controlCornerRadius == 8)
        #expect(Layout.Metric.controlKeyCornerRadius == 6)
        #expect(Layout.Metric.segmentedTrackCornerRadius == Layout.Metric.controlCornerRadius)

        #expect(Layout.ControlMetrics.switchTrackWidth == 36)
        #expect(Layout.ControlMetrics.switchTrackHeight == 20)
        #expect(Layout.ControlMetrics.switchKnobDiameter == 16)
        #expect(Layout.ControlMetrics.switchKnobPressedWidth == 20)
        #expect(Layout.ControlMetrics.switchKnobInset == 2)
        #expect(Layout.ControlMetrics.switchHitWidth == 44)
        #expect(Layout.ControlMetrics.switchHitHeight == 28)

        #expect(Layout.ControlMetrics.menuRowHeight == 28)
        #expect(Layout.ControlMetrics.menuPadding == 4)
        #expect(Layout.ControlMetrics.menuRowCornerRadius == 8)
        #expect(Layout.ControlMetrics.menuMinWidth == 96)
        #expect(Layout.ControlMetrics.menuIdealWidth == 140)
        #expect(Layout.ControlMetrics.menuMaxWidth == 240)
        #expect(Layout.ControlMetrics.menuMaxRows == 8)

        #expect(Layout.ControlMetrics.fieldPaddingLeading == 12)
        #expect(Layout.ControlMetrics.fieldPaddingTrailing == 8)
        #expect(Layout.ControlMetrics.fieldAccessoryTrailing == 4)
        #expect(Layout.ControlMetrics.numberStepperPadding == 4)
        #expect(Layout.ControlMetrics.numberStepperKey == 24)
        #expect(Layout.ControlMetrics.numberStepperValueWidth == 40)
        // 96 = 4 + 24 + 40 + 24 + 4：数字框的横向账要对得上
        #expect(Layout.ControlMetrics.numberStepperPadding * 2
                + Layout.ControlMetrics.numberStepperKey * 2
                + Layout.ControlMetrics.numberStepperValueWidth == SettingsChrome.fieldColumnWidth)
    }

    @Test("自绘控件文件不碰玻璃、不上系统 tint、不用语义字号")
    func customControlsStayInTheirLane() throws {
        for file in ["UI/SettingsControls.swift", "UI/SettingsButtons.swift"] {
            let text = stripped(try source(file))
            #expect(!text.contains(".glassEffect("))
            #expect(!text.contains(".ultraThinMaterial"))
            #expect(!text.contains("Theme.chromeBacking"))
            #expect(!text.contains(".tint("))
            #expect(!text.contains(".system(size:"))
            #expect(!text.contains("Theme.tertiaryText"))
        }
    }
}
