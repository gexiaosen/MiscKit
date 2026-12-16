import MiscKitCore
import SwiftUI

/// 色典工作区。六页：色值 / 节气 / 传统色 / 日本色 / 渐变 / 收藏。
///
/// 排版规矩：
/// - 左边一条线：所有内容都从 `barTextInset` 起，与上面输入条里的文字对齐；
/// - 只有色块本身是彩色，界面其余部分仍是墨色；色名、色值一律写在色块外面，不压在色块上；
/// - 字阶只有四级：页签（ChipGroup 自带）/ 栏头 `Type.panel` 17 / 色名 `Type.body` 13 / 色值 `Type.mono(.micro)` 10；
/// - 节气：上面一条紧凑的节气带（四季四行），下面当前节气的十六色 —— 只装原书 24 节气那 384 色；
/// - 传统色：不在二十四节气里的那套中国古典色，五百二十六色平铺成整页；
/// - 日本色：四百六十五色平铺成整页，名字全部是简体中文。
struct ColorPane: View {
    static let contentHeight: CGFloat = 448

    enum Tab: String, CaseIterable, Identifiable {
        case value, solarTerms, traditional, japan, gradient, favorite
        var id: String { rawValue }
        var title: String {
            switch self {
            case .value: return L10n.Color.tabValue
            case .solarTerms: return L10n.Color.tabSolarTerms
            case .traditional: return L10n.Color.tabTraditional
            case .japan: return L10n.Color.tabJapan
            case .gradient: return L10n.Color.tabGradient
            case .favorite: return L10n.Color.tabFavorite
            }
        }
        var isSearchable: Bool {
            switch self {
            case .solarTerms, .traditional, .japan, .gradient: return true
            case .value, .favorite: return false
            }
        }
    }

    /// 整页骨架的固定尺寸。视图里不再出现散落的数字。
    private enum Gauge {
        static let swatch: CGFloat = 200
        static let side: CGFloat = 184
        static let columnGap = Layout.Spacing.xl
        static let tileHeight: CGFloat = 62
        static let bandRow: CGFloat = 28
    }

    /// 底部「已复制」提示：墨底反色的胶囊，色块信息带一颗对应颜色的小色点。
    fileprivate struct Notice: Equatable {
        let text: String
        var swatch: ColorValue?
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var store = ColorStore.shared

    @State private var tab: Tab = .value
    /// 默认落在今天所在的节气 —— 打开就是"当下这半个月的颜色"。
    @State private var termName = SolarTermInfo.current().name
    /// 节气 / 传统色 / 日本色 / 渐变的检索词
    @State private var filter = ""
    /// 色值页的输入。和 `filter` 分开：一页是"读一个色值"，另一页是"找一种颜色"，
    /// 合成一个框会让输入 `#3A7BD5` 时把色板过滤空。
    @State private var input = ""
    @State private var picked = ColorValue.systemBlue
    @State private var notice: Notice?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool

    init(seed: String = "") {
        let text = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = ColorValue(text: text) {
            _input = State(initialValue: text)
            _picked = State(initialValue: value)
        }
        #if DEBUG
        // 调试：直接落到某一页（value / solarTerms / traditional / japan / gradient / favorite），
        // 旧的 `china` 当节气页的别名。截图与对稿用。
        if let raw = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_COLOR_TAB"],
           let target = Tab(rawValue: raw == "china" ? "solarTerms" : raw) {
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
                ColorToast(notice: notice)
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
            switch tab {
            case .value:
                if inputIsInvalid {
                    Text(L10n.Color.invalidInput)
                        .font(Type.meta)
                        .foregroundStyle(Theme.errorText)
                        .lineLimit(1)
                }
                valueField
            case .solarTerms, .traditional, .japan, .gradient:
                chipField(placeholder: L10n.Color.searchPlaceholder)
                    .frame(width: 200)
            case .favorite:
                EmptyView()
            }
        }
        .frame(height: 26)
    }

    /// 色值页的输入框：就是其他页那个搜索框 —— 同样的放大镜、同样的宽高圆角、同样贴右。
    private var valueField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(Type.meta)
                .foregroundStyle(Theme.decorationOnly)
            TextField(L10n.Color.inputPlaceholder, text: $input)
                .textFieldStyle(.plain)
                .font(Type.label)
                .focused($inputFocused)
                .onSubmit { commitInput() }
        }
        .padding(.horizontal, 10)
        .frame(width: 200)
        .frame(height: 26)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            if inputIsInvalid {
                RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                    .strokeBorder(Theme.errorText, lineWidth: 1)
            }
        }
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
        case .solarTerms: solarTermsPage
        case .traditional: traditionalPage
        case .japan: japanPage
        case .gradient: gradientPage
        case .favorite: favoritePage
        }
    }

    // MARK: 色值

    private var valuePage: some View {
        HStack(alignment: .top, spacing: Gauge.columnGap) {
            swatchColumn
            conversionColumn
            sideCard
        }
    }

    private var swatchColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { copy(current.hexString, toast: L10n.Color.copied(current.hexString), swatch: current) } label: {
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

            HStack(spacing: Layout.Spacing.s) {
                Text(current.hexString)
                    .font(Type.mono(.panel).weight(.medium))
                    .foregroundStyle(Theme.rowText)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                PanelTextButton(title: isSaved ? L10n.Color.unsave : L10n.Color.save) { toggleFavorite() }
            }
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
        CopyRow(label: label, value: value) { copy(value, toast: L10n.Color.copied(value), swatch: current) }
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
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString), swatch: value) } label: {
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

    // MARK: 节气

    private var todayTerm: SolarTermInfo { SolarTermInfo.current() }

    private var solarTermsPage: some View {
        Group {
            if !filter.isEmpty {
                solarTermsSearch
            } else {
                VStack(alignment: .leading, spacing: Layout.Spacing.m) {
                    seasonBand
                    termBoard
                }
            }
        }
    }

    /// 二十四节气带：四季四行，一行六节气，贴紧排在上方。
    /// 今天所在的节气在格子里跟一个「今日」，打开时默认选中的也是它。
    private var seasonBand: some View {
        // 用一张 7 列的网格（左 1 列季节 + 右 6 列节气）而不是四行 HStack：
        // HStack 里带「今日」的那格内容更宽，会把它所在的一整行挤歪，列对不齐。
        let grid = [GridItem(.fixed(14), spacing: Layout.Spacing.s)]
            + Array(repeating: GridItem(.flexible(), spacing: Layout.Spacing.xs), count: 6)
        return LazyVGrid(columns: grid, alignment: .leading, spacing: Layout.Spacing.xs) {
            ForEach(SolarTermInfo.Season.allCases, id: \.self) { season in
                Text(season.name)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(SolarTermInfo.all.filter { $0.season == season }) { term in
                    IndexCell(title: term.name,
                              detail: term.name == todayTerm.name ? L10n.Color.todayHint : nil,
                              isOn: term.name == termName,
                              height: Gauge.bandRow) { select(term: term.name) }
                }
            }
        }
    }

    /// 选中节气的十六色：两行八列。换节气时整块淡入，不做位移。
    private var termBoard: some View {
        let colors = palette.china.first { $0.term == termName }?.colors ?? []
        return VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            boardHeader(termName,
                        badge: termName == todayTerm.name ? L10n.Color.todayHint : nil,
                        trailing: L10n.Color.count(colors.count))
            LazyVGrid(columns: columns(8), spacing: Layout.Spacing.s) {
                ForEach(colors) { swatchTile($0) }
            }
        }
        .id(termName)
        .transition(.opacity)
    }

    private var solarTermsSearch: some View {
        resultBoard(palette.search(filter).china.flatMap(\.colors), showsTerm: true)
    }

    // MARK: 传统色

    /// 不在二十四节气里的中国古典色，五百二十六色平铺：不分组、不标节气，滚到底就是全部。
    private var traditionalPage: some View {
        Group {
            if !filter.isEmpty {
                traditionalSearch
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(8), spacing: Layout.Spacing.s) {
                        ForEach(palette.traditional) { swatchTile($0) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var traditionalSearch: some View {
        resultBoard(palette.search(filter).traditional)
    }

    // MARK: 日本色

    /// 四百六十五色平铺：不分组、不带假名，名字都是简体中文，滚到底就是全部。
    private var japanPage: some View {
        Group {
            if !filter.isEmpty {
                japanSearch
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(8), spacing: Layout.Spacing.s) {
                        ForEach(palette.japan) { swatchTile($0) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var japanSearch: some View {
        resultBoard(palette.search(filter).japan)
    }

    // MARK: 色板公共件

    /// 检索时不分组：按名字/读音/色值全库命中，节气的格子下方标出所属节气。
    private func resultBoard(_ items: [PaletteSwatch], showsTerm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            boardHeader(L10n.Color.count(items.count), trailing: nil)
            if items.isEmpty {
                maybeEmpty(true)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns(8), spacing: Layout.Spacing.s) {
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

    /// 色卡：上面一块纯色，下面两行字（色名 / 色值）—— 文字统一用墨色，不压在色块里比黑白。
    private func swatchTile(_ item: PaletteSwatch, showsTerm: Bool = false) -> some View {
        Button { pick(item) } label: {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(item.value.swiftUIColor)
                    .frame(height: Gauge.tileHeight)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(item.name)
                    .font(Type.body.weight(.medium))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                    .padding(.top, 6)
                if showsTerm && !item.note.isEmpty {
                    Text(item.note)
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .padding(.top, 1)
                }
                Text(item.hex)
                    .font(Type.mono(.micro))
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(item.name) \(item.hex)")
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
                    .font(Type.mono(.micro))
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
                    LazyVGrid(columns: columns(8), spacing: Layout.Spacing.s) {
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
        Button { copy(value.hexString, toast: L10n.Color.copied(value.hexString), swatch: value) } label: {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(value.swiftUIColor)
                    .frame(height: Gauge.tileHeight)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                Text(value.hexString)
                    .font(Type.mono(.micro))
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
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
        copy(item.hex, toast: L10n.Color.copied("\(item.name) \(item.hex)"), swatch: item.value)
    }

    private func commitInput() {
        guard let value = ColorValue(text: input) else { return }
        picked = value
        input = value.hexString
    }

    private func save(_ value: ColorValue) {
        store.add(value)
        show(L10n.Color.saved(value.hexString), swatch: value)
    }

    private func toggleFavorite() {
        let value = current
        let added = store.toggle(value)
        show(added ? L10n.Color.saved(value.hexString) : L10n.Color.unsaved(value.hexString), swatch: value)
    }

    private func copy(_ text: String, toast: String, swatch: ColorValue? = nil) {
        guard ClipboardGuard.shared.write(text) else {
            show(L10n.Actions.clipboardFailed)
            return
        }
        show(toast, swatch: swatch)
    }

    private func show(_ text: String, swatch: ColorValue? = nil) {
        withAnimation(toastAnimation) { notice = Notice(text: text, swatch: swatch) }
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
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

    /// 换节气这类"同一块地方换内容"的过渡：只走淡入，不做位移。
    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 底部「已复制 / 已收藏」提示：墨底反色胶囊。复制的是具体颜色时，左边挂一颗该颜色的小色点。
private struct ColorToast: View {
    let notice: ColorPane.Notice

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            if let swatch = notice.swatch {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(swatch.swiftUIColor)
                    .frame(width: 14, height: 14)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
            } else {
                Image(systemName: "checkmark")
                    .font(Type.micro.weight(.bold))
            }
            Text(notice.text)
                .font(Type.label.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.inkInverted)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Theme.ink, in: Capsule())
        .shadow(color: Theme.chromeShadow, radius: 10, y: 3)
        .allowsHitTesting(false)
    }
}

/// 节气带里的一格：左是节气名，右可挂「今日」；选中填浅底，悬停给一层更淡的底。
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
                        .font(Type.micro)
                        .foregroundStyle(Theme.secondaryText)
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