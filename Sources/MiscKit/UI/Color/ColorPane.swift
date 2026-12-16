import MiscKitCore
import SwiftUI

/// 色典工作区。五页：色值 / 中国色 / 日本色 / 渐变 / 收藏。
///
/// 排版规矩：
/// - 左边一条线：所有内容都从 `barTextInset` 起，与上面输入条里的文字对齐；
/// - 只有色块本身是彩色，界面其余部分仍是墨色；
/// - 三级字阶：标题（panel）/ 值（mono body）/ 标签（meta、micro），不再混用；
/// - 中国色与日本色共用同一副骨架：左边索引栏（节气 / 五十音行），右边色板。
struct ColorPane: View {
    static let contentHeight: CGFloat = 448

    enum Tab: String, CaseIterable, Identifiable {
        case value, china, japan, gradient, favorite
        var id: String { rawValue }
        var title: String {
            switch self {
            case .value: return L10n.Color.tabValue
            case .china: return L10n.Color.tabChina
            case .japan: return L10n.Color.tabJapan
            case .gradient: return L10n.Color.tabGradient
            case .favorite: return L10n.Color.tabFavorite
            }
        }
        var isSearchable: Bool {
            switch self {
            case .china, .japan, .gradient: return true
            case .value, .favorite: return false
            }
        }
    }

    /// 整页骨架的固定尺寸。视图里不再出现散落的数字。
    private enum Gauge {
        static let swatch: CGFloat = 200
        static let side: CGFloat = 184
        /// 索引栏宽度：中国色、日本色两页共用，切页时右栏起点不跳。
        static let index: CGFloat = 268
        static let columnGap = Layout.Spacing.xl
        static let tileHeight: CGFloat = 50
        static let termRow: CGFloat = 28
        static let kanaRow: CGFloat = 34
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var store = ColorStore.shared

    @State private var tab: Tab = .value
    /// 默认落在今天所在的节气 —— 打开就是"当下这半个月的颜色"。
    @State private var termName = SolarTermInfo.current().name
    /// 日本色页选中的五十音行
    @State private var kanaLead = "あ"
    /// 中国色 / 日本色 / 渐变的检索词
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
        #if DEBUG
        // 调试：直接落到某一页（value / china / japan / gradient / favorite），截图与对稿用。
        if let raw = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_COLOR_TAB"],
           let target = Tab(rawValue: raw) {
            _tab = State(initialValue: target)
        }
        #endif
    }

    private var palette: ColorPaletteData { .shared }

    /// 输入框里是合法色值时以它为准，否则停在最近一次点中的那一格。
    private var current: ColorValue {
        ColorValue(text: input) ?? picked
    }

    private var inputIsInvalid: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ColorValue(text: input) == nil
    }

    private var isSaved: Bool { store.contains(current) }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            header
            content
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .overlay(alignment: .bottom) {
            if let notice {
                ToastBanner(text: notice, showsIcon: false)
                    .padding(.bottom, Layout.Spacing.s)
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
                      action: { select(tab: $0) })
            Spacer(minLength: Layout.Spacing.s)
            if tab.isSearchable {
                chipField(placeholder: L10n.Color.searchPlaceholder)
                    .frame(width: 200)
            }
        }
        .frame(height: 26)
    }

    private func chipField(placeholder: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(Type.meta)
                .foregroundStyle(Theme.decorationOnly)
            TextField(placeholder, text: $filter)
                .textFieldStyle(.plain)
                .font(Type.label)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
    }

    private func select(tab next: Tab) {
        guard next != tab else { return }
        tab = next
        // 检索词属于上一页的数据集，换页即清空，免得日本色页被上一页残留的中文词过滤成空。
        filter = ""
        inputFocused = next == .value
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .value: valuePage
        case .china: chinaPage
        case .japan: japanPage
        case .gradient: gradientPage
        case .favorite: favoritePage
        }
    }

    // MARK: 色值

    private var valuePage: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.l) {
            inputBar
            HStack(alignment: .top, spacing: Gauge.columnGap) {
                swatchColumn
                conversionColumn
                sideCard
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(current.swiftUIColor)
                .frame(width: 18, height: 18)
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            TextField(L10n.Color.inputPlaceholder, text: $input)
                .textFieldStyle(.plain)
                .font(Type.mono(.body))
                .focused($inputFocused)
                .onSubmit { commitInput() }
            if inputIsInvalid {
                Text(L10n.Color.invalidInput)
                    .font(Type.meta)
                    .foregroundStyle(Theme.errorText)
                    .lineLimit(1)
            }
            Spacer(minLength: Layout.Spacing.s)
            PanelTextButton(title: isSaved ? L10n.Color.unsave : L10n.Color.save) { toggleFavorite() }
        }
        .padding(.leading, Layout.Spacing.m)
        .padding(.trailing, 6)
        .frame(height: 38)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var swatchColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { copy(current.hexString, toast: L10n.Color.copied(current.hexString)) } label: {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(current.swiftUIColor)
                    .frame(width: Gauge.swatch, height: Gauge.swatch)
                    .overlay(alignment: .topTrailing) {
                        if isSaved {
                            Image(systemName: "star.fill")
                                .font(Type.micro)
                                .foregroundStyle(Theme.onSwatch(darkText: current.readsBetterWithDarkText))
                                .padding(10)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
            }
            .buttonStyle(.plain)

            Text(current.hexString)
                .font(Type.mono(.panel).weight(.medium))
                .foregroundStyle(Theme.rowText)
                .textSelection(.enabled)
                .padding(.top, Layout.Spacing.m)
            Text(L10n.Color.copyHint)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 2)
        }
        .frame(width: Gauge.swatch, alignment: .leading)
    }

    private var conversionColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            conversionRow("HEX", current.hexStringWithAlpha)
            conversionRow("RGB", current.rgbString)
            conversionRow("HSL", current.hslString)
            conversionRow("HSV", current.hsvString)
            conversionRow("CMYK", current.cmykString)
            conversionRow("LAB", current.labString)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func conversionRow(_ label: String, _ value: String) -> some View {
        CopyRow(label: label, value: value) { copy(value, toast: L10n.Color.copied(value)) }
    }

    private var sideCard: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            VStack(alignment: .leading, spacing: 8) {
                cardLabel(L10n.Color.contrastTitle)
                contrastLine(L10n.Color.contrastWhite, current.contrast(with: .white))
                contrastLine(L10n.Color.contrastBlack, current.contrast(with: .black))
            }
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.5)
            VStack(alignment: .leading, spacing: 10) {
                cardLabel(L10n.Color.harmonyTitle)
                HStack(spacing: 10) {
                    harmonySwatch(L10n.Color.harmonyComplement, current.rotated(by: 180))
                    harmonySwatch(L10n.Color.harmonyAnalogous, current.rotated(by: 30))
                    harmonySwatch(L10n.Color.harmonyTriad, current.rotated(by: 120))
                }
            }
        }
        .padding(Layout.Spacing.m)
        .frame(width: Gauge.side, alignment: .leading)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
    }

    private func cardLabel(_ text: String) -> some View {
        Text(text)
            .font(Type.meta.weight(.medium))
            .foregroundStyle(Theme.secondaryText)
    }

    private func contrastLine(_ label: String, _ ratio: Double) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            Text(label)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
            Text(String(format: "%.2f:1", ratio))
                .font(Type.mono(.body))
                .foregroundStyle(Theme.rowText)
                .monospacedDigit()
        }
        .frame(height: 20)
    }

    private func harmonySwatch(_ label: String, _ value: ColorValue) -> some View {
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString)) } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(value.swiftUIColor)
                    .frame(width: 44, height: 44)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(label)
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help("\(label) \(value.hexString)")
        .contextMenu {
            Button(L10n.Color.save) { save(value) }
        }
    }

    // MARK: 中国色

    private var todayTerm: SolarTermInfo { SolarTermInfo.current() }

    private var chinaPage: some View {
        Group {
            if !filter.isEmpty {
                chinaSearch
            } else {
                HStack(alignment: .top, spacing: Gauge.columnGap) {
                    seasonIndex
                        .frame(width: Gauge.index, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .top)
                    termBoard
                }
            }
        }
    }

    /// 二十四节气索引：按四季分四块，每块两行×三列，端到端铺满整栏。
    /// 今天所在的节气不在这里做标记 —— 选中它时右栏标题旁会挂「今日」，格子上再点一个小点反而像顿号。
    private var seasonIndex: some View {
        let seasons = SolarTermInfo.Season.allCases
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(seasons.enumerated()), id: \.element) { offset, season in
                seasonBlock(season)
                if offset < seasons.count - 1 {
                    Spacer(minLength: Layout.Spacing.s)
                }
            }
        }
    }

    private func seasonBlock(_ season: SolarTermInfo.Season) -> some View {
        let terms = SolarTermInfo.all.filter { $0.season == season }
        return VStack(alignment: .leading, spacing: 6) {
            Text(season.name)
                .font(Type.meta.weight(.medium))
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, Layout.Spacing.s)
            LazyVGrid(columns: columns(3, spacing: Layout.Spacing.xs), spacing: Layout.Spacing.xs) {
                ForEach(terms) { term in
                    IndexCell(title: term.name,
                              isOn: term.name == termName,
                              height: Gauge.termRow) { select(term: term.name) }
                }
            }
        }
    }

    /// 选中节气的十六色。换节气时整块淡入，不做位移——色卡跳来跳去反而看不清。
    private var termBoard: some View {
        let colors = palette.china.first { $0.term == termName }?.colors ?? []
        return VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            boardHeader(termName,
                        badge: termName == todayTerm.name ? L10n.Color.todayHint : nil,
                        trailing: L10n.Color.count(colors.count))
            LazyVGrid(columns: columns(4), spacing: Layout.Spacing.s) {
                ForEach(colors) { swatchTile($0) }
            }
        }
        .id(termName)
        .transition(.opacity)
    }

    private var chinaSearch: some View {
        resultBoard(palette.search(filter).china.flatMap(\.colors), showsTerm: true)
    }

    // MARK: 日本色

    private var japanPage: some View {
        Group {
            if !filter.isEmpty {
                japanSearch
            } else {
                HStack(alignment: .top, spacing: Gauge.columnGap) {
                    kanaIndex
                        .frame(width: Gauge.index, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .top)
                    kanaBoard
                }
            }
        }
    }

    /// 五十音行索引：あ行→わ行，十行铺满整栏，与节气索引同一副骨架。
    private var kanaIndex: some View {
        VStack(spacing: Layout.Spacing.xs) {
            ForEach(palette.kanaRows) { row in
                IndexCell(title: row.name,
                          detail: L10n.Color.count(row.colors.count),
                          isOn: row.lead == selectedKanaRow.lead,
                          height: Gauge.kanaRow) { select(kana: row.lead) }
            }
        }
    }

    private var selectedKanaRow: KanaRow {
        palette.kanaRows.first { $0.lead == kanaLead } ?? palette.kanaRows[0]
    }

    private var kanaBoard: some View {
        let row = selectedKanaRow
        return VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            boardHeader(row.name, trailing: L10n.Color.count(row.colors.count))
            ScrollView {
                LazyVGrid(columns: columns(6), spacing: Layout.Spacing.s) {
                    ForEach(row.colors) { swatchTile($0) }
                }
            }
            .scrollIndicators(.hidden)
        }
        .id(row.lead)
        .transition(.opacity)
    }

    private var japanSearch: some View {
        resultBoard(palette.search(filter).japan)
    }

    // MARK: 色板公共件

    /// 检索时不分组：按名字/读音/色值全库命中，中国色的格子下方标出所属节气。
    private func resultBoard(_ items: [PaletteSwatch], showsTerm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            boardHeader(L10n.Color.count(items.count), trailing: nil)
            if items.isEmpty {
                maybeEmpty(true)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(6), spacing: Layout.Spacing.s) {
                        ForEach(items) { swatchTile($0, showsTerm: showsTerm) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func boardHeader(_ title: String, badge: String? = nil, trailing: String?) -> some View {
        HStack(alignment: .center, spacing: Layout.Spacing.s) {
            Text(title)
                .font(Type.panel.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            if let badge {
                Text(badge)
                    .font(Type.micro)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 6)
                    .frame(height: 17)
                    .background(Theme.chipFill, in: Capsule())
            }
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func columns(_ count: Int, spacing: CGFloat = Layout.Spacing.s) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    private func select(term name: String) {
        guard name != termName else { return }
        withAnimation(feedback) { termName = name }
    }

    private func select(kana lead: String) {
        guard lead != selectedKanaRow.lead else { return }
        withAnimation(feedback) { kanaLead = lead }
    }

    private func swatchTile(_ item: PaletteSwatch, showsTerm: Bool = false) -> some View {
        Button { pick(item) } label: {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(item.value.swiftUIColor)
                    .frame(height: Gauge.tileHeight)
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
            Button(L10n.Color.tabValue) {
                picked = item.value
                input = item.hex
                tab = .value
            }
            Button(L10n.Color.save) { save(item.value) }
        }
    }

    // MARK: 渐变

    private var gradientPage: some View {
        let result = palette.search(filter).gradients
        return ScrollView {
            LazyVGrid(columns: columns(3), spacing: Layout.Spacing.m) {
                ForEach(Array(result.enumerated()), id: \.offset) { _, stops in
                    gradientBar(stops)
                }
            }
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .topLeading) {
            maybeEmpty(result.isEmpty)
        }
    }

    private func gradientBar(_ stops: [ColorValue]) -> some View {
        Button { copy(Self.css(stops), toast: L10n.Color.copiedCSS) } label: {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: stops.map(\.swiftUIColor),
                                         startPoint: .leading,
                                         endPoint: .trailing))
                    .frame(height: 56)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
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
        .help(stops.map(\.hexString).joined(separator: " → "))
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
        Group {
            if store.favorites.isEmpty {
                Text(L10n.Color.emptyFavorite)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Layout.Spacing.s)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(6), spacing: Layout.Spacing.s) {
                        ForEach(store.favorites, id: \.hexString) { value in
                            favoriteTile(value)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func favoriteTile(_ value: ColorValue) -> some View {
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString)) } label: {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(value.swiftUIColor)
                    .frame(height: Gauge.tileHeight)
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
            Button(L10n.Color.tabValue) {
                picked = value
                input = value.hexString
                tab = .value
            }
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
        withAnimation(toastAnimation) { notice = text }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(toastAnimation) { notice = nil }
        }
    }

    @ViewBuilder
    private func maybeEmpty(_ isEmpty: Bool) -> some View {
        if isEmpty {
            Text(L10n.Launcher.noMatch)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .padding(.top, Layout.Spacing.s)
        }
    }

    private var toastAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.toast, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    /// 换节气、切五十音行这类"同一块地方换内容"的过渡：只走淡入，不做位移。
    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 索引栏里的一格：中国色的节气、日本色的假名行共用。选中填浅底，悬停给一层更淡的底。
private struct IndexCell: View {
    let title: String
    var detail: String?
    let isOn: Bool
    var height: CGFloat = 28
    let action: () -> Void

    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.Spacing.xs) {
                Text(title)
                    .font(Type.label.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Theme.rowText : Theme.textBody)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let detail {
                    Text(detail)
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Layout.Spacing.s)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(fill,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(feedback, value: hovering)
        .accessibilityLabel(detail.map { "\(title) \($0)" } ?? title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var fill: Color {
        if isOn { return Theme.chipFill }
        return hovering ? Theme.controlHoverFill : Color.clear
    }

    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 一行"标签 + 值"，点一下复制。标签占固定宽度，六个格式的数值左边缘对齐成一条线。
private struct CopyRow: View {
    let label: String
    let value: String
    let action: () -> Void

    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.Spacing.m) {
                Text(label)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 44, alignment: .leading)
                Text(value)
                    .font(Type.mono(.body))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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