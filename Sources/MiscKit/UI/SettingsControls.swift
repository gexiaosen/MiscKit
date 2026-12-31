import AppKit
import MiscKitCore
import SwiftUI

// MARK: - 动效出口

/// 设置窗自绘控件（方案 B · 2026-12-31）的动效统一出口：
/// 必须经过减少动态效果出口，视图里不再自己写动画时长。
@MainActor
enum SettingsControlMotion {
    static func duration(_ base: TimeInterval) -> TimeInterval {
        AccessibilityPreferences.shared.motionDuration(base)
    }

    static func animation(_ base: TimeInterval) -> Animation? {
        let length = duration(base)
        return length > 0 ? .easeOut(duration: length) : nil
    }
}

// MARK: - MKSwitch · 开关

/// 设置窗唯一的开关样式：墨色轨道 + 常亮/反色旋钮，系统蓝退场。
/// 调用点照旧写 `Toggle(…)`，只在后面把 `.toggleStyle(.switch)` 换成 `.toggleStyle(.inkSwitch)`。
struct InkSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        InkSwitchRow(configuration: configuration)
    }
}

extension ToggleStyle where Self == InkSwitchToggleStyle {
    static var inkSwitch: InkSwitchToggleStyle { InkSwitchToggleStyle() }
}

private struct InkSwitchBareKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var inkSwitchBare: Bool {
        get { self[InkSwitchBareKey.self] }
        set { self[InkSwitchBareKey.self] = newValue }
    }
}

extension View {
    /// 裸开关（卡片、详情头里只有轨道，没有标签）。
    /// 系统 `.labelsHidden()` 的内部环境值自绘样式读不到，所以由开关样式自己声明这一档。
    func inkSwitchBare() -> some View {
        environment(\.inkSwitchBare, true)
    }
}

private struct InkSwitchRow: View {
    let configuration: InkSwitchToggleStyle.Configuration

    /// 一行里只有两种排法：带标签的表单行（标签在左、开关在右），
    /// 或者 `.inkSwitchBare()` 的裸开关（卡片、详情头里贴着 HStack 的末尾）。
    @Environment(\.inkSwitchBare) private var bare
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Layout.Spacing.m) {
            if !bare {
                configuration.label
                    .foregroundStyle(Theme.rowText)
                Spacer(minLength: Layout.Spacing.s)
            }
            switchButton
        }
    }

    private var switchButton: some View {
        let on = configuration.isOn
        return Button {
            configuration.isOn.toggle()
        } label: {
            EmptyView()
        }
        .buttonStyle(InkSwitchButtonStyle(isOn: on, hovering: hovering, scheme: scheme))
        .focusEffectDisabled()
        .focused($focused)
        .overlay {
            // 键盘焦点：外扩 2 的 1pt 墨色环，只围轨道本身，不围整行
            if focused {
                Capsule(style: .continuous)
                    .stroke(Theme.focusRing, lineWidth: 1)
                    .frame(width: Layout.ControlMetrics.switchTrackWidth + 4,
                           height: Layout.ControlMetrics.switchTrackHeight + 4)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering = $0 }
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .accessibilityValue(on ? L10n.Settings.Control.on : L10n.Settings.Control.off)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

private struct InkSwitchButtonStyle: ButtonStyle {
    let isOn: Bool
    let hovering: Bool
    let scheme: ColorScheme

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return InkSwitchTrack(isOn: isOn, hovering: hovering, pressed: pressed, scheme: scheme)
            .frame(width: Layout.ControlMetrics.switchHitWidth,
                   height: Layout.ControlMetrics.switchHitHeight)
            .contentShape(Rectangle())
            .opacity(1)
            .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: pressed)
            .animation(SettingsControlMotion.animation(Layout.Motion.resize), value: isOn)
    }
}

/// 开关本体：轨道 36×20（胶囊）· 旋钮 16 圆（内缩 2）· 按下未松时旋钮朝滑动方向拉伸到 20。
private struct InkSwitchTrack: View {
    let isOn: Bool
    let hovering: Bool
    let pressed: Bool
    let scheme: ColorScheme

    var body: some View {
        let metrics = Layout.ControlMetrics.self
        let knobWidth = pressed ? metrics.switchKnobPressedWidth : metrics.switchKnobDiameter
        let inset = metrics.switchKnobInset
        let knobX: CGFloat = isOn ? (metrics.switchTrackWidth - inset - knobWidth) : inset
        ZStack(alignment: .topLeading) {
            Capsule(style: .continuous)
                .fill(trackFill)
                .overlay {
                    if !isOn {
                        Capsule(style: .continuous)
                            .strokeBorder(Theme.borderSubtle, lineWidth: 0.5)
                    }
                }
                .frame(width: metrics.switchTrackWidth, height: metrics.switchTrackHeight)
            RoundedRectangle(cornerRadius: knobWidth / 2, style: .continuous)
                .fill(knobFill)
                .frame(width: knobWidth, height: metrics.switchKnobDiameter)
                .shadow(color: Theme.chromeShadow.opacity(0.55), radius: 2, x: 0, y: 1)
                .offset(x: knobX, y: inset)
        }
    }

    private var trackFill: Color {
        if isOn { return hovering ? Theme.ink.opacity(0.86) : Theme.ink }
        return hovering ? Theme.controlHoverFill : Theme.chipFill
    }

    /// 压在墨上就反色（inkInverted），压在浅底上就常亮（controlKnob）。
    private var knobFill: Color {
        isOn ? Theme.inkInverted : Theme.controlKnob(for: scheme)
    }
}

// MARK: - MKDropdown · 下拉菜单

/// 设置窗唯一的下拉：28 高 `Control · Md` 壳 + `popoverGlass(14)` 菜单（行 28 · r8）。
/// 选中项只带一个 ✓，不铺底、不改字重；hover 与键盘高亮行共用 controlHoverFill。
struct MKDropdown<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item
    /// 无障碍标签（字段名）。空时退回当前值。
    var label: String = ""

    @Environment(\.isEnabled) private var enabled
    @State private var open = false
    @State private var highlighted: Item?
    @State private var hovering = false
    @State private var triggerWidth: CGFloat = Layout.ControlMetrics.menuIdealWidth
    @FocusState private var menuFocused: Bool

    var body: some View {
        let metrics = Layout.ControlMetrics.self
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.controlCornerRadius, style: .continuous)
        Button {
            highlighted = selection
            open.toggle()
        } label: {
            HStack(spacing: Layout.Spacing.xs) {
                Text(title(selection))
                    .font(Type.body)
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(Type.label.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.leading, Layout.Spacing.m)
            .padding(.trailing, Layout.Spacing.s)
            .frame(height: Layout.Metric.controlMdHeight)
            .frame(maxWidth: .infinity)
            .background(hovering || open ? Theme.controlHoverFill : Theme.chipFill, in: shape)
            .overlay {
                shape.strokeBorder(open ? Theme.borderActive : Theme.borderSubtle, lineWidth: 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: open)
        .frame(minWidth: metrics.menuMinWidth, idealWidth: metrics.menuIdealWidth,
               maxWidth: metrics.menuMaxWidth)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { triggerWidth = geo.size.width }
                    .onChange(of: geo.size) { _, size in triggerWidth = size.width }
            }
        }
        .popover(isPresented: $open, arrowEdge: .top) {
            menu
                .popoverGlass(cornerRadius: 14)
                .presentationBackground(.clear)
                .presentationCornerRadius(14)
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label.isEmpty ? title(selection) : label)
        .accessibilityValue(title(selection))
    }

    private var menu: some View {
        let metrics = Layout.ControlMetrics.self
        let width = min(max(triggerWidth, metrics.menuMinWidth), metrics.menuMaxWidth)
        let needsScroll = items.count > metrics.menuMaxRows
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(items, id: \.self) { item in
                    menuRow(item)
                }
            }
            .padding(metrics.menuPadding)
        }
        .frame(width: width)
        .frame(maxHeight: needsScroll
               ? CGFloat(metrics.menuMaxRows) * metrics.menuRowHeight + metrics.menuPadding * 2
               : nil)
        .focusable()
        .focusEffectDisabled()
        .focused($menuFocused)
        .onAppear {
            DispatchQueue.main.async { menuFocused = true }
        }
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            if let highlighted { select(highlighted) }
            return .handled
        }
        .onKeyPress(.escape) {
            open = false
            return .handled
        }
    }

    private func menuRow(_ item: Item) -> some View {
        let metrics = Layout.ControlMetrics.self
        let on = item == selection
        let shape = RoundedRectangle(cornerRadius: metrics.menuRowCornerRadius, style: .continuous)
        return Button {
            select(item)
        } label: {
            HStack(spacing: Layout.Spacing.s) {
                Text(title(item))
                    .font(Type.body)
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Spacer(minLength: Layout.Spacing.s)
                if on {
                    Image(systemName: "checkmark")
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                }
            }
            .padding(.horizontal, Layout.Spacing.s)
            .frame(height: metrics.menuRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(highlighted == item ? Theme.controlHoverFill : Color.clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                highlighted = item
            } else if highlighted == item {
                highlighted = nil
            }
        }
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: highlighted)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func select(_ item: Item) {
        withAnimation(SettingsControlMotion.animation(Layout.Motion.tabSwitch)) {
            selection = item
        }
        open = false
    }

    private func moveHighlight(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = highlighted.flatMap { items.firstIndex(of: $0) }
            ?? items.firstIndex(of: selection) ?? 0
        let next = (current + delta + items.count) % items.count
        highlighted = items[next]
    }
}

// MARK: - MKTextField · 输入框

/// 设置窗唯一的单行输入壳：32 高 · r8 · editWell 底 + 边框三档（静息 / 聚焦 / 错误）。
/// 壳与状态全部自绘，**文本内核仍是关闭边框与焦点环的 `NSTextField`**（`MKTextFieldHost`）：
/// 输入法候选、撤销、选区、朗读都归系统，不自己重写。
struct MKTextField<Accessory: View>: View {
    @Binding var text: String
    var placeholder: String = ""
    /// 无障碍标签（字段名）
    var label: String = ""
    var isSecure = false
    var showsError = false
    var showsClear = false
    /// 外部要求成为第一响应者（快捷内容编辑行的 activeField）
    var focused = false
    var onSubmit: (() -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil
    let accessory: () -> Accessory

    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var isFocused = false
    @State private var hoveringClear = false

    init(text: Binding<String>,
         placeholder: String = "",
         label: String = "",
         isSecure: Bool = false,
         showsError: Bool = false,
         showsClear: Bool = false,
         focused: Bool = false,
         onSubmit: (() -> Void)? = nil,
         onFocusChange: ((Bool) -> Void)? = nil,
         @ViewBuilder accessory: @escaping () -> Accessory) {
        self._text = text
        self.placeholder = placeholder
        self.label = label
        self.isSecure = isSecure
        self.showsError = showsError
        self.showsClear = showsClear
        self.focused = focused
        self.onSubmit = onSubmit
        self.onFocusChange = onFocusChange
        self.accessory = accessory
    }

    private var hasAccessory: Bool { Accessory.self != EmptyView.self }

    private var trailingInset: CGFloat {
        if hasAccessory { return Layout.ControlMetrics.fieldAccessoryTrailing + Layout.Metric.controlSmHeight + Layout.Spacing.xs }
        if showsClear, !text.isEmpty { return Layout.ControlMetrics.fieldAccessoryTrailing + Layout.Metric.controlSmHeight }
        return Layout.ControlMetrics.fieldPaddingTrailing
    }

    private var borderColor: Color {
        if showsError { return Theme.errorText }
        if isFocused { return Theme.borderActive }
        return Theme.borderSubtle
    }

    private var borderWidth: CGFloat {
        showsError || isFocused ? 1 : 0.5
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.controlCornerRadius, style: .continuous)
        ZStack(alignment: .trailing) {
            shape.fill(Theme.editWell(for: scheme))
            MKTextFieldHost(text: $text,
                            placeholder: placeholder,
                            isSecure: isSecure,
                            fieldLabel: label,
                            focused: focused,
                            alignment: .left,
                            leadingInset: Layout.ControlMetrics.fieldPaddingLeading,
                            trailingInset: trailingInset,
                            onSubmit: onSubmit,
                            onFocusChange: { editing in
                                isFocused = editing
                                onFocusChange?(editing)
                            })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            accessoryArea
                .padding(.trailing, Layout.ControlMetrics.fieldAccessoryTrailing)
        }
        .frame(height: Layout.Metric.controlLgHeight)
        .overlay {
            shape.strokeBorder(borderColor, lineWidth: borderWidth)
        }
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: isFocused)
    }

    @ViewBuilder
    private var accessoryArea: some View {
        if hasAccessory {
            accessory()
        } else if showsClear, !text.isEmpty {
            Button {
                text = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(Type.row)
                    .foregroundStyle(hoveringClear ? Theme.rowText : Theme.decorationOnly)
                    .frame(width: Layout.Metric.controlSmHeight, height: Layout.Metric.controlSmHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringClear = $0 }
            .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hoveringClear)
            .accessibilityLabel(L10n.Common.clear)
        }
    }
}

extension MKTextField where Accessory == EmptyView {
    init(text: Binding<String>,
         placeholder: String = "",
         label: String = "",
         isSecure: Bool = false,
         showsError: Bool = false,
         showsClear: Bool = false,
         focused: Bool = false,
         onSubmit: (() -> Void)? = nil,
         onFocusChange: ((Bool) -> Void)? = nil) {
        self.init(text: text, placeholder: placeholder, label: label, isSecure: isSecure,
                  showsError: showsError, showsClear: showsClear, focused: focused,
                  onSubmit: onSubmit, onFocusChange: onFocusChange) { EmptyView() }
    }
}

/// AppKit 文本内核：无边框、无背景、无系统焦点环、左对齐；用 centerY 约束在壳里垂直居中。
/// 点击宿主视图任意留白都能让字段获得焦点。
struct MKTextFieldHost: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var isSecure = false
    var fieldLabel: String = ""
    var focused = false
    var alignment: NSTextAlignment = .left
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    /// 获得焦点时全选（数字框的值区：直接输入即替换旧值）
    var selectsAllOnFocus = false
    /// 回车后主动交出第一响应者（数字框提交）
    var resignsOnSubmit = false
    var onSubmit: (() -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil
    var onKeyStep: ((Int) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> MKTextFieldHostView {
        let host = MKTextFieldHostView(secure: isSecure)
        let field = host.field
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = alignment
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.placeholderString = placeholder.isEmpty ? nil : placeholder
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        let leading = field.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: leadingInset)
        let trailing = field.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -trailingInset)
        NSLayoutConstraint.activate([
            leading,
            trailing,
            field.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        host.leadingConstraint = leading
        host.trailingConstraint = trailing
        return host
    }

    func updateNSView(_ nsView: MKTextFieldHostView, context: Context) {
        context.coordinator.parent = self
        let field = nsView.field
        field.alignment = alignment
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.placeholderString = placeholder.isEmpty ? nil : placeholder
        field.setAccessibilityLabel(fieldLabel.isEmpty ? nil : fieldLabel)
        nsView.leadingConstraint?.constant = leadingInset
        nsView.trailingConstraint?.constant = -trailingInset
        if field.stringValue != text {
            field.stringValue = text
        }
        if focused, field.currentEditor() == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak nsView, weak coordinator = context.coordinator] in
                guard let nsView, let coordinator,
                      coordinator.parent.focused,
                      nsView.field.currentEditor() == nil,
                      let window = nsView.field.window else { return }
                if window.firstResponder !== nsView.field {
                    window.makeFirstResponder(nsView.field)
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsView: MKTextFieldHostView,
                      context: Context) -> CGSize? {
        let intrinsic = nsView.field.intrinsicContentSize
        return CGSize(width: max(0, proposal.width ?? intrinsic.width),
                      height: proposal.height ?? intrinsic.height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MKTextFieldHost
        init(_ parent: MKTextFieldHost) { self.parent = parent }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange?(true)
            if parent.selectsAllOnFocus, let field = obj.object as? NSTextField {
                DispatchQueue.main.async { [weak field] in
                    field?.selectText(nil)
                }
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange?(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit?()
                if parent.resignsOnSubmit {
                    DispatchQueue.main.async { [weak control] in
                        control?.window?.makeFirstResponder(nil)
                    }
                }
                return true
            }
            guard let step = parent.onKeyStep else { return false }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                step(1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                step(-1)
                return true
            }
            if commandSelector == #selector(NSResponder.pageUp(_:)) {
                step(Layout.ControlMetrics.stepPageMultiplier)
                return true
            }
            if commandSelector == #selector(NSResponder.pageDown(_:)) {
                step(-Layout.ControlMetrics.stepPageMultiplier)
                return true
            }
            return false
        }
    }
}

/// 宿主视图撑满输入壳，`NSTextField` 用 centerY 约束垂直居中；点上下留白也能聚焦。
final class MKTextFieldHostView: NSView {
    let field: NSTextField
    var leadingConstraint: NSLayoutConstraint?
    var trailingConstraint: NSLayoutConstraint?

    init(secure: Bool) {
        field = secure ? NSSecureTextField() : NSTextField()
        super.init(frame: .zero)
        addSubview(field)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }
}

// MARK: - MKNumberStepper · 数字框

/// 设置窗唯一的数字 / 时间输入：32 × 96 的壳里 `[− 值 +]` 左右对称。
/// 左键减、右键加（24 键 · r6），值区居中（40 宽 · 等宽数字）；单击值区直接输入，
/// ↑↓ 走一步、PgUp / PgDn 走 10 步；按住 ± 键 400ms 后每 60ms 连发。
struct MKNumberStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    /// 无障碍标签（字段名）
    var label: String = ""
    let display: (Int) -> String
    let parse: (String) -> Int?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var editing = false
    @State private var draft = ""

    init(value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1, label: String = "") {
        self._value = value
        self.range = range
        self.step = step
        self.label = label
        self.display = { "\($0)" }
        self.parse = { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    init(value: Binding<Int>, range: ClosedRange<Int>, label: String = "",
         display: @escaping (Int) -> String, parse: @escaping (String) -> Int?) {
        self._value = value
        self.range = range
        self.step = 1
        self.label = label
        self.display = display
        self.parse = parse
    }

    private var clamped: Int { min(max(value, range.lowerBound), range.upperBound) }

    private func setValue(_ raw: Int) {
        let next = min(max(raw, range.lowerBound), range.upperBound)
        if next != value { value = next }
    }

    private func adjust(steps: Int) {
        setValue(value + steps * step)
    }

    private func commitDraft() {
        if let parsed = parse(draft) {
            setValue(parsed)
        }
        draft = display(clamped)
    }

    var body: some View {
        let metrics = Layout.ControlMetrics.self
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.controlCornerRadius, style: .continuous)
        HStack(spacing: 0) {
            key(symbol: "minus", sign: -1)
            valueArea
            key(symbol: "plus", sign: 1)
        }
        .padding(.horizontal, metrics.numberStepperPadding)
        .frame(width: SettingsChrome.fieldColumnWidth, height: Layout.Metric.controlLgHeight)
        .background(Theme.editWell(for: scheme), in: shape)
        .overlay {
            shape.strokeBorder(editing ? Theme.borderActive : Theme.borderSubtle,
                               lineWidth: editing ? 1 : 0.5)
        }
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: editing)
    }

    private func key(symbol: String, sign: Int) -> some View {
        let target = min(max(value + sign * step, range.lowerBound), range.upperBound)
        let keyEnabled = target != value
        let label = sign < 0 ? L10n.Settings.Control.decrease(label) : L10n.Settings.Control.increase(label)
        return MKStepperKey(symbol: symbol, enabled: keyEnabled, label: label) {
            setValue(value + sign * step)
        }
    }

    private var valueArea: some View {
        let metrics = Layout.ControlMetrics.self
        return ZStack {
            if editing {
                MKTextFieldHost(text: $draft,
                                fieldLabel: label,
                                focused: true,
                                alignment: .center,
                                selectsAllOnFocus: true,
                                resignsOnSubmit: true,
                                onSubmit: { commitDraft() },
                                onFocusChange: { nowEditing in
                                    if nowEditing {
                                        if draft != display(clamped) { draft = display(clamped) }
                                        editing = true
                                    } else {
                                        commitDraft()
                                        editing = false
                                    }
                                },
                                onKeyStep: { direction in
                                    adjust(steps: direction)
                                    draft = display(clamped)
                                })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(display(clamped))
                    .font(Type.body.monospacedDigit())
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        draft = display(clamped)
                        editing = true
                    }
            }
        }
        .frame(width: metrics.numberStepperValueWidth, height: Layout.Metric.controlLgHeight)
    }
}

/// 步进键：24×24 · r6 · hover controlHoverFill · 按下 0.94；按住 400ms 后每 60ms 连发。
private struct MKStepperKey: View {
    let symbol: String
    let enabled: Bool
    let label: String
    let action: () -> Void

    @State private var hovering = false
    @State private var holding = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.controlKeyCornerRadius, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(Type.label.weight(.medium))
                .foregroundStyle(enabled ? Theme.textBody : Theme.decorationOnly)
                .frame(width: Layout.ControlMetrics.numberStepperKey,
                       height: Layout.ControlMetrics.numberStepperKey)
                .background(hovering && enabled ? Theme.controlHoverFill : Color.clear, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(MKStepperKeyStyle(enabled: enabled))
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard enabled, !holding else { return }
                    holding = true
                }
                .onEnded { _ in holding = false }
        )
        .task(id: holding) {
            guard holding, enabled else { return }
            try? await Task.sleep(for: .seconds(Layout.ControlMetrics.stepLongPressDelay))
            while !Task.isCancelled, holding {
                action()
                try? await Task.sleep(for: .seconds(Layout.ControlMetrics.stepRepeatInterval))
            }
        }
        .accessibilityLabel(label)
    }
}

private struct MKStepperKeyStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed && enabled ? Theme.chipFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.controlKeyCornerRadius,
                                             style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback),
                       value: configuration.isPressed)
    }
}

// MARK: - MKSegmented · 分段

/// 设置窗唯一的分段控件（收编原 `GitHubSegmentedControl`）：
/// 轨 28 · r8 · chipFill + 静息边；内胶囊 24 · r6；选中墨底反色，滑片 120ms；
/// **字重恒定 medium**（不再用字重表示选中，选中只靠底色）。供设置窗与各功能工作区共用。
struct MKSegmented<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item
    var expands = false

    @Namespace private var namespace
    @Environment(\.isEnabled) private var enabled
    @State private var hovered: Item?

    private var itemRadius: CGFloat {
        Layout.concentric(Layout.Metric.segmentedTrackCornerRadius,
                          inset: Layout.Metric.segmentedTrackInset)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                     style: .continuous)
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                segment(item)
            }
        }
        .padding(Layout.Metric.segmentedTrackInset)
        .background(Theme.chipFill, in: shape)
        .overlay {
            shape.strokeBorder(Theme.borderSubtle, lineWidth: 0.5)
        }
        .opacity(enabled ? 1 : 0.4)
        .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hovered)
    }

    private func segment(_ item: Item) -> some View {
        let on = selection == item
        let shape = RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
        return Button {
            guard selection != item else { return }
            withAnimation(SettingsControlMotion.animation(Layout.Motion.tabSwitch)) {
                selection = item
            }
        } label: {
            Text(title(item))
                .font(Type.label.weight(.medium))
                .foregroundStyle(on ? Theme.inkInverted : (hovered == item ? Theme.rowText : Theme.textBody))
                .lineLimit(1)
                .frame(maxWidth: expands ? .infinity : nil)
                .padding(.horizontal, expands ? Layout.Spacing.xs : Layout.Spacing.m)
                .frame(height: Layout.Metric.segmentedItemHeight)
                .background {
                    if on {
                        shape
                            .fill(Theme.ink)
                            .matchedGeometryEffect(id: "segment", in: namespace)
                    } else if hovered == item {
                        shape.fill(Theme.controlHoverFill)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hovered = item
            } else if hovered == item {
                hovered = nil
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
