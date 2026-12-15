import MiscKitCore
import SwiftUI

/// 色彩工作区。四页：色值 / 传统色 / 渐变 / 收藏。
///
/// 排版照面板的既有规矩：分页用胶囊片，内容压在一层极淡的 well 上，
/// 只有色块本身是彩色的 —— 界面其余部分仍然只有墨色，色卡不能把面板变成调色盘。
struct ColorPane: View {
    static let contentHeight: CGFloat = 448

    enum Tab: String, CaseIterable, Identifiable {
        case value, traditional, gradient, favorite
        var id: String { rawValue }
        var title: String {
            switch self {
            case .value: return L10n.Color.tabValue
            case .traditional: return L10n.Color.tabTraditional
            case .gradient: return L10n.Color.tabGradient
            case .favorite: return L10n.Color.tabFavorite
            }
        }
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var store = ColorStore.shared

    @State private var tab: Tab = .value
    @State private var showsJapan = false
    /// 默认落在今天所在的节气 —— 打开就是"当下这半个月的颜色"。
    @State private var termName = SolarTermInfo.current().name
    /// 传统色 / 渐变的检索词
    @State private var filter = ""
    /// 色值页的输入。和 `filter` 分开：一页是"读一个色值"，另一页是"找一种颜色"，
    /// 合成一个框会让输入 `#3A7BD5` 时把色板过滤空。
    @State private var input = ""
    @State private var picked = ColorValue.systemBlue
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool

    init(seed: String = "") {
        let text = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = ColorValue(text: text) {
            _input = State(initialValue: text)
            _picked = State(initialValue: value)
        }
    }

    private var palette: ColorPaletteData { .shared }

    /// 输入框里是合法色值时以它为准，否则停在最近一次点中的那一格。
    private var current: ColorValue {
        ColorValue(text: input) ?? picked
    }

    private var inputIsInvalid: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ColorValue(text: input) == nil
    }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            header
            content
        }
        .padding(.horizontal, Layout.Spacing.l)
        .padding(.vertical, Layout.Spacing.s)
        .frame(height: Self.contentHeight, alignment: .top)
        .overlay(alignment: .bottom) {
            if let notice {
                ToastBanner(text: notice, showsIcon: false)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            if tab == .value { inputFocused = true }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: Layout.Spacing.s) {
            ChipGroup(items: Tab.allCases,
                      title: { $0.title },
                      isOn: { $0 == tab },
                      action: { next in
                          tab = next
                          if next != .value { inputFocused = false }
                      })
            Spacer(minLength: Layout.Spacing.s)
            if tab == .traditional {
                chipField(placeholder: L10n.Color.searchPlaceholder)
                    .frame(width: 188)
                Button { withAnimation(feedback) { showsJapan.toggle() } } label: {
                    Text(showsJapan ? L10n.Color.chinaEntry(palette.chineseColorCount)
                                    : L10n.Color.japanEntry(palette.japan.count))
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(Theme.chipFill,
                                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                         style: .continuous))
                }
                .buttonStyle(.plain)
            } else if tab == .gradient {
                chipField(placeholder: L10n.Color.searchPlaceholder)
                    .frame(width: 208)
            }
        }
        .frame(height: 26)
    }

    private func chipField(placeholder: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(Type.meta)
                .foregroundStyle(Theme.decorationOnly)
            TextField(placeholder, text: $filter)
                .textFieldStyle(.plain)
                .font(Type.label)
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(height: 26)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .value: valuePage
        case .traditional: traditionalPage
        case .gradient: gradientPage
        case .favorite: favoritePage
        }
    }

    // MARK: 色值

    private var valuePage: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            inputRow
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                swatchColumn
                Divider()
                conversionColumn
                Divider()
                sideColumn
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var inputRow: some View {
        HStack(spacing: Layout.Spacing.s) {
            TextField(L10n.Color.inputPlaceholder, text: $input)
                .textFieldStyle(.plain)
                .font(Type.mono(.body))
                .focused($inputFocused)
                .onSubmit { commitInput() }
            if inputIsInvalid {
                Text(L10n.Color.invalidInput)
                    .font(Type.meta)
                    .foregroundStyle(Theme.errorText)
            }
            Spacer(minLength: 0)
            PanelTextButton(title: L10n.Color.save) { toggleFavorite() }
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(height: 26)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
    }

    private var swatchColumn: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            Button { copy(current.hexString, toast: L10n.Color.copied(current.hexString)) } label: {
                RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                    .fill(current.swiftUIColor)
                    .frame(height: 150)
                    .overlay(alignment: .bottomLeading) {
                        Text(current.hexString)
                            .font(Type.mono(.label))
                            .foregroundStyle(Theme.onSwatch(darkText: current.readsBetterWithDarkText))
                            .padding(.horizontal, Layout.Spacing.s)
                            .padding(.bottom, 6)
                    }
                    .overlay(alignment: .topTrailing) {
                        if store.contains(current) {
                            Image(systemName: "star.fill")
                                .font(Type.micro)
                                .foregroundStyle(Theme.onSwatch(darkText: current.readsBetterWithDarkText))
                                .padding(6)
                        }
                    }
            }
            .buttonStyle(.plain)

            Text(current.hexString)
                .font(Type.mono(.row))
                .foregroundStyle(Theme.rowText)
                .textSelection(.enabled)
            Text(L10n.Color.copyHint)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
        }
        .frame(width: 172, alignment: .leading)
    }

    private var conversionColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            conversionRow("HEX", current.hexStringWithAlpha)
            conversionRow("RGB", current.rgbString)
            conversionRow("HSL", current.hslString)
            conversionRow("HSV", current.hsvString)
            conversionRow("CMYK", current.cmykString)
            conversionRow("LAB", current.labString)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func conversionRow(_ label: String, _ value: String) -> some View {
        CopyRow(label: label, value: value) { copy(value, toast: L10n.Color.copied(value)) }
    }

    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            VStack(alignment: .leading, spacing: 6) {
                contrastLine(L10n.Color.contrastWhite, current.contrast(with: .white))
                contrastLine(L10n.Color.contrastBlack, current.contrast(with: .black))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.Color.harmonyTitle)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 6)], spacing: 6) {
                    harmonySwatch(L10n.Color.harmonyComplement, current.rotated(by: 180))
                    harmonySwatch(L10n.Color.harmonyAnalogous, current.rotated(by: 30))
                    harmonySwatch(L10n.Color.harmonyTriad, current.rotated(by: 120))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 158, alignment: .leading)
    }

    private func contrastLine(_ label: String, _ ratio: Double) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
            Text(String(format: "%.2f:1", ratio))
                .font(Type.mono(.label))
                .foregroundStyle(Theme.rowText)
        }
    }

    private func harmonySwatch(_ label: String, _ value: ColorValue) -> some View {
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString)) } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(value.swiftUIColor)
                    .frame(height: 30)
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(label)
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.Color.save) { save(value) }
        }
    }

    // MARK: 传统色

    private var todayTerm: SolarTermInfo { SolarTermInfo.current() }

    private var traditionalPage: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            if !filter.isEmpty {
                searchBoard
            } else if showsJapan {
                japanBoard
            } else {
                HStack(alignment: .top, spacing: Layout.Spacing.m) {
                    termIndex
                        .frame(width: 284, alignment: .leading)
                    termBoard
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// 二十四节气索引：四季各一行、行内六个。今天所在的节气右上角点一个墨点。
    private var termIndex: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(SolarTermInfo.Season.allCases, id: \.self) { season in
                HStack(spacing: 4) {
                    Text(season.name)
                        .font(Type.micro)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 13, alignment: .leading)
                    ForEach(SolarTermInfo.all.filter { $0.season == season }) { term in
                        termChip(term)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func termChip(_ term: SolarTermInfo) -> some View {
        let isOn = term.name == termName
        return Button { select(term.name) } label: {
            Text(term.name)
                .font(Type.label)
                .foregroundStyle(isOn ? Theme.rowText : Theme.secondaryText)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(isOn ? Theme.chipFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if term.name == todayTerm.name {
                        Circle()
                            .fill(Theme.rowText)
                            .frame(width: 3, height: 3)
                            .offset(x: 1, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(term.name)
    }

    /// 选中节气的十六色。换节气时整块淡入，不做位移动画——色卡跳来跳去反而看不清。
    private var termBoard: some View {
        let colors = palette.china.first { $0.term == termName }?.colors ?? []
        return VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: 6) {
                Text(termName)
                    .font(Type.row.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                if termName == todayTerm.name {
                    Text(L10n.Color.todayHint)
                        .font(Type.micro)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Theme.chipFill, in: Capsule())
                }
                Spacer(minLength: 0)
                Text(L10n.Color.count(colors.count))
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
            }
            LazyVGrid(columns: columns(4), spacing: 6) {
                ForEach(colors) { swatchTile($0) }
            }
            Spacer(minLength: 0)
        }
        .id(termName)
        .transition(.opacity)
    }

    private var japanBoard: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: 6) {
                Text(L10n.Color.groupJapan)
                    .font(Type.row.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                Spacer(minLength: 0)
                Text(L10n.Color.count(palette.japan.count))
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
            }
            ScrollView {
                LazyVGrid(columns: columns(6), spacing: 6) {
                    ForEach(palette.japan) { swatchTile($0) }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    /// 搜索时不分组、不分节气：按名字/读音/色值全库命中，命中的格子标出所属节气。
    private var searchBoard: some View {
        let hits = palette.search(filter)
        let chinaHits = hits.china
        let total = showsJapan ? hits.japan.count : chinaHits.reduce(0) { $0 + $1.colors.count }
        return VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: 6) {
                Text(L10n.Color.count(total))
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
            }
            ScrollView {
                LazyVGrid(columns: columns(6), spacing: 6) {
                    if showsJapan {
                        ForEach(hits.japan) { swatchTile($0) }
                    } else {
                        ForEach(chinaHits) { group in
                            ForEach(group.colors) { swatchTile($0, showsTerm: true) }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
    }

    private func select(_ name: String) {
        guard name != termName else { return }
        withAnimation(feedback) { termName = name }
    }

    private func swatchTile(_ item: PaletteSwatch, showsTerm: Bool = false) -> some View {
        Button { pick(item) } label: {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(item.value.swiftUIColor)
                    .frame(height: 46)
                    .overlay(alignment: .bottomLeading) {
                        Text(item.name)
                            .font(Type.meta.weight(.medium))
                            .foregroundStyle(Theme.onSwatch(darkText: item.value.readsBetterWithDarkText))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(showsTerm && !item.note.isEmpty ? "\(item.hex) · \(item.note)" : item.hex)
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help(item.note.isEmpty ? item.name : "\(item.name) · \(item.note)")
        .contextMenu {
            Button(L10n.Color.tabValue) { picked = item.value; input = item.hex; tab = .value }
            Button(L10n.Color.save) { save(item.value) }
        }
    }

    // MARK: 渐变

    private var gradientPage: some View {
        let result = palette.search(filter).gradients
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: Layout.Spacing.s)],
                      spacing: Layout.Spacing.s) {
                ForEach(Array(result.enumerated()), id: \.offset) { _, stops in
                    gradientBar(stops)
                }
            }
            emptyHint(result.isEmpty)
        }
        .scrollIndicators(.hidden)
    }

    private func gradientBar(_ stops: [ColorValue]) -> some View {
        Button { copy(Self.css(stops), toast: L10n.Color.copiedCSS) } label: {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: stops.map(\.swiftUIColor),
                                         startPoint: .leading,
                                         endPoint: .trailing))
                    .frame(height: 46)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(stops.map(\.hexString).joined(separator: "  "))
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.Color.copyCSS) { copy(Self.css(stops), toast: L10n.Color.copiedCSS) }
            ForEach(stops, id: \.hexString) { stop in
                Button(L10n.Color.save) { save(stop) }
            }
        }
    }

    /// 复制出去能直接贴进 CSS 的那一行。
    static func css(_ stops: [ColorValue]) -> String {
        "linear-gradient(90deg, " + stops.map(\.hexString).joined(separator: ", ") + ")"
    }

    // MARK: 收藏

    private var favoritePage: some View {
        ScrollView {
            if store.favorites.isEmpty {
                Text(L10n.Color.emptyFavorite)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Layout.Spacing.m)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Layout.Spacing.s)],
                          spacing: Layout.Spacing.s) {
                    ForEach(store.favorites, id: \.hexString) { value in
                        favoriteTile(value)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func favoriteTile(_ value: ColorValue) -> some View {
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString)) } label: {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(value.swiftUIColor)
                    .frame(height: 46)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(value.hexString)
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.Color.tabValue) { picked = value; input = value.hexString; tab = .value }
            Button(L10n.Color.unsave, role: .destructive) {
                store.remove(value)
                show(L10n.Color.unsaved(value.hexString))
            }
        }
    }

    // MARK: - 动作

    private func pick(_ item: PaletteSwatch) {
        picked = item.value
        copy(item.hex, toast: L10n.Color.copied("\(item.name) · \(item.hex)"))
    }

    private func commitInput() {
        guard let value = ColorValue(text: input) else { return }
        picked = value
        input = value.hexString
    }

    private func save(_ value: ColorValue) {
        store.add(value)
        show(L10n.Color.saved(value.hexString))
    }

    private func toggleFavorite() {
        let value = current
        let added = store.toggle(value)
        show(added ? L10n.Color.saved(value.hexString) : L10n.Color.unsaved(value.hexString))
    }

    private func copy(_ text: String, toast: String) {
        guard ClipboardGuard.shared.write(text) else {
            show(L10n.Actions.clipboardFailed)
            return
        }
        show(toast)
    }

    private func show(_ text: String) {
        withAnimation(toastAnimation) {
            notice = text
        }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(toastAnimation) { notice = nil }
        }
    }

    private var toastAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.toast, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    /// 换节气、切数据集这类"同一块地方换内容"的过渡：只走淡入，不做位移。
    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    private func emptyHint(_ isEmpty: Bool) -> some View {
        Group {
            if isEmpty {
                Text(L10n.Launcher.noMatch)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .padding(.top, Layout.Spacing.m)
            }
        }
    }
}

/// 一行"标签 + 值"，点一下复制。悬浮才给一层极淡底，静止时只有字。
private struct CopyRow: View {
    let label: String
    let value: String
    let action: () -> Void

    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.Spacing.s) {
                Text(label)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 42, alignment: .leading)
                Text(value)
                    .font(Type.mono(.body))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(feedback, value: hovering)
    }

    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}