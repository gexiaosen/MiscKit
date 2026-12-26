import AppKit
import MiscKitCore
import SwiftUI

/// 计算稿纸工作区。排版照参照图：左边一行一式子、结果右对齐大号，
/// 右边是张列表（默认按日期时间命名），底部一条工具条。
struct CalcPane: View {
    static let contentHeight: CGFloat = 420
    private static let sheetListWidth: CGFloat = 168

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var model: CalcModel
    @State private var store: CalcStore
    @State private var renameTarget: CalcSheet?
    @State private var renameText = ""
    @State private var notice: String?
    @State private var errorNotice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    /// 张列表看哪一堆。归档过的张只在 `archived` 这一列里出现，
    /// 所以这个开关是"取消归档"的唯一入口。
    @State private var listing: Listing = .active
    @State private var searchTerm = ""
    @FocusState private var focusedRow: UUID?

    enum Listing { case active, archived }

    init(model: CalcModel = CalcModel()) {
        _model = State(initialValue: model)
        _store = State(initialValue: model.store)
    }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                rows
                sheetList
            }
            .frame(maxHeight: .infinity)
            Divider()
            toolbar
        }
        .padding(.horizontal, Layout.Spacing.l)
        .padding(.vertical, Layout.Spacing.s)
        .frame(height: Self.contentHeight, alignment: .top)
        .background(keyboardLayer)
        .onChange(of: model.focusedRowID) { _, new in
            if let new { focusedRow = new }
        }
        .onChange(of: focusedRow) { _, new in
            if let new { model.focus(new) }
        }
        .onAppear {
            // 从启动器「记入稿纸并继续」进来时模型已经选好下一空行；首帧接管焦点不用再点一下。
            if let id = model.focusedRowID { focusedRow = id }
        }
        .alert(L10n.Calc.renameTitle, isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField(L10n.Calc.namePlaceholder, text: $renameText)
            Button(L10n.Common.cancel, role: .cancel) { renameTarget = nil }
            Button(L10n.Common.save) {
                if let target = renameTarget { store.rename(target.id, to: renameText) }
                renameTarget = nil
            }
        }
        .overlay(alignment: .bottom) {
            if let notice {
                ToastBanner(text: notice, showsIcon: false)
                    .padding(.bottom, 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let failure = errorNotice ?? store.lastError {
                // 存盘与剪贴板失败以前没人看得见，用户只会以为"没保存上是我的错"
                ToastBanner(text: failure, tone: .error, showsIcon: false)
                    .padding(.bottom, 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// ⌘D 复制结果、⌘R 删行（可撤销）。跟方向键一样走隐藏按钮：
    /// TextField 会吃掉键盘事件，按钮绑定不会。
    private var keyboardLayer: some View {
        VStack(spacing: 0) {
            Button("") {
                switch model.copyFocusedResult() {
                case .copied:
                    showNotice(L10n.Calc.copiedResult)
                case .failed:
                    showErrorNotice(L10n.Actions.clipboardFailed)
                case .empty:
                    break
                }
            }
            .keyboardShortcut("d", modifiers: .command)
            .accessibilityHidden(true)
            Button("") { model.deleteFocused() }
                .keyboardShortcut("r", modifiers: .command)
                .accessibilityHidden(true)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
    }

    // MARK: 左侧：行

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Layout.Metric.rowSpacing) {
                    ForEach(model.rows) { row in
                        CalcRowView(row: row, store: store,
                                    isFocused: model.focusedRowID == row.id,
                                    onSubmit: {
                                        _ = model.submitFocused()
                                    },
                                    onCopyResult: { text in
                                        copyResult(text)
                                    })
                            .id(row.id)
                            .focused($focusedRow, equals: row.id)
                            .onTapGesture { model.focus(row.id) }
                    }
                }
                .padding(.vertical, Layout.Spacing.xs)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: model.focusedRowID) { _, new in
                if let new { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    // MARK: 右侧：张列表

    private var sheetList: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
            if listing == .active {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(Type.meta)
                        .foregroundStyle(Theme.decorationOnly)
                    TextField(L10n.Calc.searchPlaceholder, text: $searchTerm)
                        .textFieldStyle(.plain)
                        .font(Type.label)
                }
                .padding(.horizontal, Layout.Spacing.s)
                .frame(height: 26)
                .background(Theme.chipFill,
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
            } else {
                Text(L10n.Calc.archivedHeader(store.archivedSheets.count))
                    .font(Type.label)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, Layout.Spacing.s)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Layout.Metric.rowSpacing) {
                    ForEach(listedSheets) { sheet in
                        sheetRow(sheet)
                    }
                    if listedSheets.isEmpty {
                        Text(listing == .archived ? L10n.Calc.emptyArchived : L10n.Calc.emptyMatching)
                            .font(Type.label)
                            .foregroundStyle(Theme.textBody)
                            .padding(.horizontal, Layout.Spacing.s)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: .infinity)
            if listing == .active {
                Button {
                    store.newSheet()
                    model.focus(store.selectedSheet?.rows.first?.id ?? UUID())
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(Type.meta.weight(.semibold))
                        Text(L10n.Calc.newSheet)
                            .font(Type.label.weight(.medium))
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            // 没有归档张时不摆这个入口：禁用态会被系统压到几乎看不见，
            // 一块灰字吊在右下角，比不显示更像出了 bug。
            if listing == .archived || !store.archivedSheets.isEmpty {
                Button {
                    listing = listing == .archived ? .active : .archived
                    searchTerm = ""
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: listing == .archived ? "chevron.left" : "archivebox")
                            .font(Type.meta.weight(.semibold))
                        Text(listing == .archived
                             ? L10n.Calc.backToActive
                             : L10n.Calc.archivedButton(store.archivedSheets.count))
                            .font(Type.label.weight(.medium))
                    }
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        // 历史一列以前是"悬在玻璃上的几行字"，没有边界；给它一层极淡的面，
        // 和左边的稿纸分开，但仍然能看见底下的玻璃。
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                         style: .continuous))
        .frame(width: Self.sheetListWidth, alignment: .leading)
    }

    /// 搜索走 `CalcStore.sheet(matching:)`（名字或任一行的式子），空词就是全部在用张。
    private var listedSheets: [CalcSheet] {
        listing == .archived ? store.archivedSheets : store.sheet(matching: searchTerm)
    }

    private func sheetRow(_ sheet: CalcSheet) -> some View {
        let isSelected = sheet.id == store.selectedSheetID
        return Button {
            // 点当前这张时什么都不做，不能把左侧滚动位置拽回第一行。
            guard sheet.id != store.selectedSheetID else { return }
            store.selectedSheetID = sheet.id
            model.focus(sheet.rows.first?.id)
        } label: {
            Text(sheet.name)
                .font(Type.label.weight(isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(isSelected ? Theme.ink : Theme.textBody)
                .lineLimit(1)
                .padding(.horizontal, Layout.Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 26)
                .background(isSelected ? Theme.ink.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.Calc.rename) {
                renameTarget = sheet
                renameText = sheet.name
            }
            Button(sheet.archived ? L10n.Calc.unarchive : L10n.Calc.archive) {
                store.setArchived(sheet.id, !sheet.archived)
            }
            Divider()
            Button(L10n.Calc.deleteSheet, role: .destructive) { store.delete(sheet.id) }
        }
    }

    // MARK: 底部工具条

    /// 底部工具条：左边全是文字按钮，右边是两组胶囊片。
    /// 以前用的是系统 bezel 按钮 + 分段控件 + 开关按钮 —— 一套里三种控件长相，
    /// 其中开关按钮还是系统蓝，和面板其它地方对不上。
    private var toolbar: some View {
        HStack(spacing: 2) {
            PanelTextButton(title: L10n.Calc.clearRows) {
                guard let id = store.selectedSheetID else { return }
                store.clearRows(of: id)
                model.focus(store.selectedSheet?.rows.first?.id)
            }
            PanelTextButton(title: L10n.Calc.rename) {
                guard let sheet = store.selectedSheet else { return }
                renameTarget = sheet
                renameText = sheet.name
            }
            PanelTextButton(title: L10n.Calc.copySheet) { copyAll() }
            PanelTextButton(title: L10n.Calc.undoDelete, enabled: store.canUndoRow) {
                model.undoDelete()
            }

            Spacer(minLength: Layout.Spacing.s)

            ChipGroup(items: CalcScale.allCases,
                      title: { $0.label },
                      isOn: { $0 == store.scale },
                      action: { store.scale = $0 })
            ChipSegment(title: L10n.Calc.grouping, isOn: store.groupingEnabled) {
                store.groupingEnabled.toggle()
            }
            .padding(.leading, Layout.Spacing.s)
        }
        .frame(height: 28)
    }

    private func copyResult(_ text: String) {
        guard ClipboardGuard.shared.write(text) else {
            showErrorNotice(L10n.Actions.clipboardFailed)
            return
        }
        showNotice(L10n.Calc.copiedResult)
    }

    private func showNotice(_ text: String) {
        withAnimation(toastAnimation) {
            errorNotice = nil
            notice = text
        }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(toastAnimation) { notice = nil }
        }
    }

    private func copyAll() {
        guard let sheet = store.selectedSheet else { return }
        let text = store.plainText(of: sheet)
        guard !text.isEmpty else { return }
        guard ClipboardGuard.shared.write(text) else {
            showErrorNotice(L10n.Actions.clipboardFailed)
            return
        }
        withAnimation(toastAnimation) {
            errorNotice = nil
            notice = L10n.Calc.copiedSheet(text.split(separator: "\n").count)
        }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(toastAnimation) { notice = nil }
        }
    }

    private func showErrorNotice(_ message: String) {
        withAnimation(toastAnimation) {
            notice = nil
            errorNotice = message
        }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(toastAnimation) { errorNotice = nil }
        }
    }

    private var toastAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.toast, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 一行：上面是式子输入，下面是右对齐的结果或错误。错误时把出错那个字符染红。
private struct CalcRowView: View {
    let row: CalcRow
    let store: CalcStore
    let isFocused: Bool

    let onSubmit: (() -> Void)?
    let onCopyResult: (String) -> Void

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hoveringResult = false

    /// 结果跟着输入实时变：数字滚动交代"新值到位"，快速连续输入时由动画系统自行合并
    private var hoverAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    private var rollAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.numericRoll, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: 2) {
            TextField(L10n.Calc.expressionPlaceholder, text: binding)
                .textFieldStyle(.plain)
                .font(Type.rounded(.panel))
                .lineLimit(1)
                // ↵ 在下一行接着写，不用先挪光标
                .onSubmit { onSubmit?() }
            resultLine
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, Layout.SpacingValue.rowPadding)
        .frame(minHeight: Layout.Metric.rowHeight, alignment: .leading)
        .background(isFocused ? Theme.editWell(for: scheme) : Color.clear,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.rowCornerRadius,
                                         style: .continuous))
        .contentShape(Rectangle())
        // 表达式出错的那一下抖一抖：只在出错瞬间和换错误时抖，同一条错误反复敲键不再抖；
        // 非焦点行不抖，免得整张纸一起晃。「式子没写完」属于打字过程，不算错误、不抖。
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: shakeMessage) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack(\.self) {
                if isFocused, shakeStep > 0 {
                    LinearKeyframe(-3, duration: shakeStep)
                    LinearKeyframe(3, duration: shakeStep * 1.2)
                    LinearKeyframe(-2, duration: shakeStep)
                    LinearKeyframe(0, duration: shakeStep)
                } else {
                    LinearKeyframe(0, duration: 0.001)
                }
            }
        }
    }

    /// 值得抖的错误文案：完整的错误才抖；写了一半（没写完/少个数/括号没闭合）不抖。
    /// 用文案当触发值：同一错误不重复抖。
    private var shakeMessage: String? {
        let expression = row.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty,
              case .failure(let issue) = CalcEvaluator.evaluate(expression),
              !issue.isIncompleteInput else { return nil }
        return issue.message
    }

    private var shakeStep: TimeInterval {
        a11y.motionDuration(Layout.Motion.errorShake, scale: settings.motionScale)
    }

    private var binding: Binding<String> {
        Binding(get: { row.expression },
                set: { store.updateRow(row.id, expression: $0) })
    }

    @ViewBuilder
    private var resultLine: some View {
        let expression = row.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        if expression.isEmpty {
            Text("=")
                .font(Type.row.weight(.medium))
                .foregroundStyle(Theme.decorationOnly)
        } else if case .success(let value) = CalcEvaluator.evaluate(expression) {
            let text = CalcFormat.string(value, scale: store.scale, grouping: store.groupingEnabled)
            Button {
                onCopyResult(text)
            } label: {
                HStack(spacing: 6) {
                    Text("=")
                        .font(Type.row.weight(.medium))
                        .foregroundStyle(Theme.decorationOnly)
                    Text(text)
                        .font(Type.rounded(.display).weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.tileText)
                        .contentTransition(.numericText())
                        .animation(rollAnimation, value: text)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(hoveringResult ? Theme.controlHoverFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.Calc.copyResult)
            .accessibilityLabel("\(L10n.Calc.copyResult): \(text)")
            .onHover { inside in
                hoveringResult = inside
                if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
            }
            .animation(hoverAnimation, value: hoveringResult)
        } else if case .failure(let issue) = CalcEvaluator.evaluate(expression) {
            HStack(spacing: 6) {
                markedExpression(issue)
                Text(issue.message)
                    .font(Type.label)
                    .foregroundStyle(Theme.errorText)
                    .lineLimit(1)
            }
        }
    }

    /// 把出错的那个字符单独染色，长式子里不用再数第几位。
    private func markedExpression(_ issue: CalcIssue) -> Text {
        let characters = Array(row.expression)
        guard !characters.isEmpty else { return Text("") }
        let index = min(max(issue.offset, 0), characters.count - 1)
        let head = String(characters[..<index])
        let hit = String(characters[index])
        let tail = index + 1 < characters.count ? String(characters[(index + 1)...]) : ""
        return Text("\(Text(head).foregroundStyle(Theme.secondaryText))\(Text(hit).foregroundStyle(Theme.errorText))\(Text(tail).foregroundStyle(Theme.secondaryText))")
    }
}
