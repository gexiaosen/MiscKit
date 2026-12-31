import MiscKitCore
import AppKit
import Observation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, launcher, tools, data, about

    /// 关于作为最后一个普通分类紧跟数据与权限；功能详情不再扩张侧栏。
    static let primary: [SettingsTab] = [.general, .launcher, .tools, .data, .about]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.Settings.Tab.general
        case .launcher: return L10n.Settings.Tab.launcher
        case .tools: return L10n.Settings.Tab.tools
        case .data: return L10n.Settings.Tab.data
        case .about: return L10n.Settings.Tab.about
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .launcher: return "menubar.rectangle"
        case .tools: return "square.grid.2x2"
        case .data: return "externaldrive"
        case .about: return "info.circle"
        }
    }
}

/// 面板里点「打开设置…」时要落到哪个页签，由这里转一手：
/// 设置窗口是复用的，直接改路由比让 AppDelegate 认识每个调用方干净。
@MainActor
@Observable
final class SettingsRoute {
    static let shared = SettingsRoute()

    var tab: SettingsTab = .general
    var featureDetail: ToolID?

    func select(_ tab: SettingsTab) {
        self.tab = tab
        featureDetail = nil
    }

    func showDetail(_ id: ToolID) {
        tab = .tools
        featureDetail = id
    }

    func openFeature(_ id: ToolID) {
        tab = .tools
        featureDetail = id
        applyDebugOverride()
        NotificationCenter.default.post(name: .misckitOpenSettings, object: nil)
    }

    func open(_ tab: SettingsTab) {
        select(tab)
        applyDebugOverride()
        NotificationCenter.default.post(name: .misckitOpenSettings, object: nil)
    }

    /// 旧截图／调试参数继续可用：quicklinks、reminders、permissions 映射到新归属。
    func applyDebugOverride() {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_SETTINGS_TAB"] else { return }
        switch raw {
        case "quicklinks": showDetail(.quicklink)
        case "snippets": showDetail(.snippet)
        case "reminders": showDetail(.reminder)
        case "otp": showDetail(.otp)
        case "permissions": select(.data)
        default:
            if let debugTab = SettingsTab(rawValue: raw) { select(debugTab) }
        }
        #endif
    }
}

extension Notification.Name {
    static let misckitOpenSettings = Notification.Name("app.misckit.openSettings")
}

/// 设置窗口尺寸：SwiftUI 的固定 frame 和 AppKit 的 setContentSize 必须同一个来源，
/// 否则一边改了另一边不跟。全部由 `SettingsChrome` 推导，不留第二处常量。
/// 验收长列表时用 `MISCKIT_DEBUG_SETTINGS_HEIGHT` 临时加高。
@MainActor
enum SettingsWindowSize {
    static let width: CGFloat = SettingsChrome.width
    static var height: CGFloat {
        #if DEBUG
        ProcessInfo.processInfo.environment["MISCKIT_DEBUG_SETTINGS_HEIGHT"]
            .flatMap(Double.init).map { CGFloat($0) } ?? SettingsChrome.height
        #else
        SettingsChrome.height
        #endif
    }
}

struct SettingsRootView: View {
    @State private var settings = AppSettings.shared
    @State private var route = SettingsRoute.shared
    @State private var hovered: SettingsTab?
    @State private var a11y = AccessibilityPreferences.shared
    /// 静默更新检查发现新版时，侧栏「关于」行点亮红点（见 UpdateCenter 的静默策略）
    @State private var updates = UpdateCenter.shared
    /// 选中描边跨行滑动用：整栏只有一个选中项，几何配对天然唯一
    @Namespace private var tabPill

    init() {
        SettingsRoute.shared.applyDebugOverride()
    }

    var body: some View {
        let _ = settings.language
        HStack(alignment: .top, spacing: SettingsChrome.contentGutter) {
            sidebar
            contentArea
        }
        // 顶部不留白：内容区自己用滚动边距管上下
        // 左侧用 tabLeading：pill 左缘 10 + 内缩 8 = 图标与红绿灯圆点同在 18 这条线
        .padding(EdgeInsets(top: 0, leading: SettingsChrome.tabLeading,
                            bottom: 0, trailing: SettingsChrome.inset))
        // 铺满窗口，而不是报一个固定尺寸让 AppKit 去撑窗口：
        // 固定 frame 会把窗口顶成"内容 + 标题栏"，玻璃就少了一条。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 标题栏那条顶部安全区会把整块内容往下顶 32pt：窗口高度对，玻璃却铺不满，
        // 顶上就剩一条透明的、红绿灯落在玻璃外面。外框要占满整窗，红绿灯才压在玻璃上。
        .chromeGlass()
        .preferredColorScheme(colorScheme)
        .environment(\.appLanguage, settings.language)
        .environment(\.locale, settings.language.locale)
        // 必须挂在整条链的最外层：挂在内层时标题栏那 32pt 安全区仍然把外框夹住
        .ignoresSafeArea(.container, edges: .top)
        .background(ChromeProbe())
    }

    // MARK: 左栏标签：默认 / 悬浮 / 选中三态

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: SettingsChrome.tabGap) {
            ForEach(SettingsTab.primary) { tab in
                tabRow(tab)
            }
        }
        .frame(width: SettingsChrome.sidebarWidth, alignment: .leading)
        // 外层顶部不留白，所以这里自己让开红绿灯那一整行
        .padding(.top, SettingsChrome.sidebarTop)
        .padding(.bottom, SettingsChrome.inset)
    }

    private func tabRow(_ tab: SettingsTab) -> some View {
        let state = SettingsChrome.state(selected: route.tab == tab, hovered: hovered == tab)
        let shape = RoundedRectangle(cornerRadius: SettingsChrome.tabRadius, style: .continuous)
        return Button {
            // matchedGeometryEffect 的"飞行"只在 withAnimation 事务里触发；
            // 挂 .animation(value:) 只会让颜色渐变，描边不会跨行移动。
            withAnimation(tabAnimation) { route.select(tab) }
        } label: {
            // 单色符号不加底色；保留 22pt 点击槽位，让文字基线和行高稳定。
            HStack(spacing: Layout.Spacing.s) {
                Image(systemName: tab.symbol)
                    .font(Type.label.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text(tab.title)
                    .font(Type.body)
                    .fontWeight(SettingsChrome.labelWeight(state))
                    .foregroundStyle(Theme.rowText)
                Spacer(minLength: 0)
                // 静默渠道发现新版：只在「关于」行点红点，不弹窗不打扰；
                // 点进去后 AboutPane 有具体版本号与「检查更新…」按钮。
                if tab == .about, let newVersion = updates.availableVersion {
                    Circle()
                        .fill(Theme.errorText)
                        .frame(width: 8, height: 8)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel(L10n.About.newVersion(newVersion))
                }
            }
            .padding(.horizontal, SettingsChrome.tabContentInset)
            .frame(height: SettingsChrome.tabHeight)
            .frame(maxWidth: .infinity)
            .contentShape(shape)
            // 静默发现新版时红点不要“啪”地出现：整行跟着版本值做一次短促的 scale+fade。
            .animation(statusAnimation, value: updates.availableVersion)
        }
        .buttonStyle(.plain)
        .background(tabHoverFill(state), in: shape)
        // 选中 = 一整块会滑动的浅灰高亮（底 + 描边，无玻璃）：整栏同时只有一个，跟着选中项移动
        .background {
            if SettingsChrome.showsGlassPill(state) {
                SlidingRowHighlight(namespace: tabPill, cornerRadius: SettingsChrome.tabRadius)
            }
        }
        .onHover { inside in
            if inside { hovered = tab } else if hovered == tab { hovered = nil }
        }
        .accessibilityAddTraits(route.tab == tab ? .isSelected : [])
    }

    /// 侧栏行底色只负责悬浮档；选中档由滑动高亮层负责（底色要在同一层里跟着飞）。
    private func tabHoverFill(_ state: SettingsChrome.TabState) -> Color {
        state == .hover ? Theme.sidebarHoverFill : .clear
    }

    // MARK: 右栏：内容直接放在底衬上（没有白卡、没有表头标题）

    private var contentArea: some View {
        content
            // 换页签时新旧两页短暂共存，只做交叉淡入淡出——上浮位移放在设置页不好看
            .id("\(route.tab.rawValue):\(route.featureDetail?.rawValue ?? "list")")
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // 上下同一个数：两端留白物理上不可能再不一致
            .contentMargins([.top, .bottom], SettingsChrome.contentEdge, for: .scrollContent)
            // 抵掉 grouped Form 自带的分组框内缩：分组框左边缘与内容区左边缘齐平
            .padding(.horizontal, -SettingsChrome.formInset)
            .animation(tabAnimation, value: route.tab)
            .animation(tabAnimation, value: route.featureDetail)
    }

    /// 页签节拍：走减少动态效果出口，归零时新旧页直接替换。
    private var tabAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.tabSwitch)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    /// 静默新版本红点的出现节拍，与关于页状态槽同一档。
    private var statusAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.statusReveal)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    @ViewBuilder
    private var content: some View {
        switch route.tab {
        case .general:
            GeneralPane(settings: settings)
        case .launcher:
            LauncherPane(settings: settings)
        case .tools:
            FeaturesPane(settings: settings)
        case .data:
            DataSettingsPane()
        case .about:
            AboutPane()
        }
    }

    private var colorScheme: ColorScheme? {
        switch settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct GeneralPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage

    var body: some View {
        // 语言切换后整页要跟着重算：自绘下拉没有 Picker 的 .id(picker-…) 重挂技巧，
        // 改为在 body 里显式读一次当前语言，建立依赖。
        let _ = appLanguage
        Form {
            LabeledContent(L10n.Settings.languageLabel) {
                MKDropdown(items: AppLanguage.allCases,
                           title: { $0.label },
                           selection: $settings.language,
                           label: L10n.Settings.languageLabel)
                    .frame(width: Layout.ControlMetrics.menuIdealWidth)
            }
            LabeledContent(L10n.Settings.Appearance.label) {
                MKDropdown(items: AppearanceMode.allCases,
                           title: { $0.label },
                           selection: $settings.appearance,
                           label: L10n.Settings.Appearance.label)
                    .frame(width: Layout.ControlMetrics.menuIdealWidth)
            }
            Toggle(L10n.Settings.showMenuBar, isOn: $settings.showMenuBarItem)
                .toggleStyle(.inkSwitch)
            Toggle(L10n.Settings.launchAtLogin, isOn: $settings.launchAtLogin)
                .toggleStyle(.inkSwitch)
            if let error = settings.loginItemError {
                Text(error).font(Type.label).foregroundStyle(Theme.errorText)
            }
            Section(L10n.Shortcuts.Section.summon) {
                SummonSettingsSection(settings: settings)
            }
            Section(L10n.Settings.Focus.section) {
                FocusScheduleSettings(settings: settings)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct AboutPane: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var updates = UpdateCenter.shared
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    private let iconSide: CGFloat = 88

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
    }

    private var appIconImage: NSImage {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApplication.shared.applicationIconImage
    }

    var body: some View {
        let _ = appLanguage
        VStack(spacing: Layout.Spacing.l) {
            Spacer()
            // 直接读取当前 bundle 的 AppIcon.icns，避免 ditto 覆盖安装后 IconServices 缓存返回旧图标；
            // 新矢量母版已内建 3.3px hairline 与投影，降到 88pt 依然清晰，不再手写 overlay 描边。
            Image(nsImage: appIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: iconSide, height: iconSide)
            Text("MiscKit")
                .font(Type.display.weight(.semibold))
            Text(L10n.About.version(version))
                .font(Type.label)
                .foregroundStyle(Theme.secondaryText)
            Text(L10n.About.platform)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
            Text(L10n.About.license)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
            // 静默检查发现的新版：给出可见提示 + 手动入口；不自动弹窗（见 QuietUserDriver）。
            // 固定高度状态槽：没有新版时也占位，出现时只淡入，不把下面的按钮顶一下。
            // 槽与按钮收成一组（xs 间距），按钮相对旧布局上移约 12pt。
            VStack(spacing: Layout.Spacing.xs) {
                ZStack {
                    if let newVersion = updates.availableVersion {
                        Text(L10n.About.newVersion(newVersion))
                            .font(Type.label.weight(.medium))
                            .foregroundStyle(Theme.errorText)
                            .lineLimit(1)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .frame(height: Layout.Spacing.l)
                .animation(statusAnimation, value: updates.availableVersion)
                MKButton(title: L10n.Menu.checkUpdates, kind: .secondary) {
                    UpdateCenter.shared.checkForUpdates()
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var statusAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.statusReveal)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}
