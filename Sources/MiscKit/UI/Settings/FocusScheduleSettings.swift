import MiscKitCore
import SwiftUI

/// 通用「专注时段」设置区。专注时段不属于提醒功能，而是所有功能共用的免打扰时段；
/// 当前由提醒在到点时读取，后续功能直接复用 `AppSettings.focusWindows` 与 `FocusSchedule`。
struct FocusScheduleSettings: View {
    @Bindable var settings: AppSettings
    @State private var newStart = MinuteOfDay(hour: 9, minute: 0)
    @State private var newEnd = MinuteOfDay(hour: 10, minute: 0)
    @State private var error: String?

    var body: some View {
        ForEach(Array(settings.focusWindows.enumerated()), id: \.offset) { index, window in
            LabeledContent {
                MKButton(title: L10n.Common.remove, kind: .text, destructive: true) {
                    settings.focusWindows.remove(at: index)
                }
            } label: {
                Text(window.display).monospacedDigit()
            }
        }
        LabeledContent(L10n.Settings.Focus.add) {
            HStack(spacing: Layout.Spacing.xs) {
                FocusTimePicker(value: $newStart)
                Text("–")
                    .font(Type.body.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                FocusTimePicker(value: $newEnd)
                MKButton(title: L10n.Common.add, kind: .secondary) { addWindow() }
            }
        }
        if let error {
            Text(error).font(Type.label).foregroundStyle(Theme.errorText)
        }
    }

    private func addWindow() {
        guard newStart < newEnd else {
            error = L10n.Settings.Focus.invalid
            return
        }
        let window = MinuteWindow(start: newStart, end: newEnd)
        guard !settings.focusWindows.contains(window) else {
            error = L10n.Settings.Focus.duplicate(window.display)
            return
        }
        settings.focusWindows.append(window)
        error = nil
    }
}

/// 时间胶囊触发器：点击后弹出左右两列的滚轮式选择面板（左小时、右分钟），
/// 鼠标在对应列滚动即可实时切换，也可以直接点选；不再用系统长菜单。
private struct FocusTimePicker: View {
    @Binding var value: MinuteOfDay
    @State private var showPopover = false
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.controlCornerRadius, style: .continuous)
        Button {
            showPopover.toggle()
        } label: {
            HStack(spacing: Layout.Spacing.xs) {
                Text(value.display)
                    .font(Type.body)
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(Type.label.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .rotationEffect(.degrees(showPopover ? 180 : 0))
            }
            .foregroundStyle(Theme.rowText)
            .padding(.horizontal, Layout.Spacing.m)
            .frame(height: Layout.Metric.controlMdHeight)
            .background(hovering || showPopover ? Theme.controlHoverFill : Theme.chipFill, in: shape)
            .overlay {
                shape.strokeBorder(showPopover ? Theme.borderActive : Theme.borderSubtle, lineWidth: 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            FocusTimePopover(value: $value) {
                showPopover = false
            }
            .popoverGlass(cornerRadius: 14)
            .presentationBackground(.clear)
            .presentationCornerRadius(14)
        }
        .accessibilityLabel(L10n.Settings.Focus.pickTime)
        .accessibilityValue(value.display)
    }
}

/// 双列滚轮面板：左列小时 00–23，右列分钟 00–55（5 分钟档，旧数据非整 5 分钟也会保留）。
/// 每列用 ScrollView + scrollPosition(id:anchor:.center) 绑定，滚动时自动选中居中项；
/// 点击某一项也会选中并把该项滚到中间。点分钟列后收起面板，滚动调整分钟不收起。
private struct FocusTimePopover: View {
    @Binding var value: MinuteOfDay
    let onPickMinute: () -> Void

    private let rowHeight: CGFloat = 28
    private let visibleRows = 7

    private var minuteOptions: [Int] {
        var options = Array(stride(from: 0, to: 60, by: 5))
        if !options.contains(value.minute) {
            options.append(value.minute)
            options.sort()
        }
        return options
    }

    private var hourBinding: Binding<Int> {
        Binding(get: { value.hour },
                set: { value = MinuteOfDay(hour: $0, minute: value.minute) })
    }

    private var minuteBinding: Binding<Int> {
        Binding(get: { value.minute },
                set: { value = MinuteOfDay(hour: value.hour, minute: $0) })
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Text(L10n.Settings.Focus.hour)
                    .frame(width: 68)
                Text(L10n.Settings.Focus.minute)
                    .frame(width: 68)
            }
            .font(Type.meta)
            .foregroundStyle(Theme.secondaryText)

            HStack(spacing: 0) {
                FocusTimeColumn(options: Array(0..<24),
                                selection: hourBinding,
                                rowHeight: rowHeight,
                                visibleRows: visibleRows)
                Rectangle()
                    .fill(Theme.hairline.opacity(0.6))
                    .frame(width: 0.5, height: rowHeight * CGFloat(visibleRows))
                FocusTimeColumn(options: minuteOptions,
                                selection: minuteBinding,
                                rowHeight: rowHeight,
                                visibleRows: visibleRows,
                                onPick: onPickMinute)
            }
        }
        .padding(8)
    }
}

private struct FocusTimeColumn: View {
    let options: [Int]
    @Binding var selection: Int
    let rowHeight: CGFloat
    let visibleRows: Int
    var onPick: (() -> Void)?

    @State private var scrollID: Int?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(options, id: \.self) { option in
                    FocusTimeRow(text: String(format: "%02d", option),
                                 isSelected: option == selection) {
                        pick(option)
                    }
                    .frame(height: rowHeight)
                    .id(option)
                }
            }
            .scrollTargetLayout()
        }
        .frame(width: 68, height: rowHeight * CGFloat(visibleRows))
        .contentMargins(.vertical, rowHeight * CGFloat(visibleRows - 1) / 2, for: .scrollContent)
        .scrollPosition(id: $scrollID, anchor: .center)
        .onAppear { scrollID = selection }
        .onChange(of: scrollID) { _, newValue in
            // 程序滚动（初始定位/点选）会先把 selection 设成目标值；这里只接用户滚动带来的变化。
            guard let newValue, newValue != selection else { return }
            selection = newValue
        }
    }

    private func pick(_ option: Int) {
        selection = option
        scrollID = option
        onPick?()
    }
}

private struct FocusTimeRow: View {
    let text: String
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(Type.rounded(.body).weight(isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(Theme.rowText)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background {
                    if hovering && !isSelected {
                        shape.fill(Theme.controlHoverFill)
                    }
                }
                .modifier(SelectedRowGlass(selected: isSelected, cornerRadius: 12))
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Theme.hairline.opacity(0.9), lineWidth: 0.5)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
    }
}
