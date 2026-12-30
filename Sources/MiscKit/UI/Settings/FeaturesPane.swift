import MiscKitCore
import SwiftUI

/// 功能目录只负责「找功能、开关功能、进入该功能自己的管理页」。
/// 功能专属配置一律留在对应详情里，不再平铺到功能主页或「数据与权限」等全局页。
struct FeaturesPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage
    @State private var route = SettingsRoute.shared
    @State private var query = ""
    @State private var filter: FeatureFilter = .all

    private let gridColumns = [
        GridItem(.flexible(minimum: 180), spacing: Layout.Spacing.s, alignment: .leading),
        GridItem(.flexible(minimum: 180), spacing: Layout.Spacing.s, alignment: .leading)
    ]

    private var rows: [FeatureItem] {
        ToolRegistry.shared.tools.map { tool in
            FeatureItem(id: tool.id, title: tool.title, symbol: tool.symbol,
                        summary: FeatureCatalog.summary(for: tool.id),
                        group: FeatureCatalog.group(for: tool.id),
                        isOn: settings.isEnabled(tool.id))
        }
    }

    private var visibleRows: [FeatureItem] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rows.filter { row in
            guard filter.includes(row.isOn) else { return false }
            guard !keyword.isEmpty else { return true }
            return row.title.lowercased().contains(keyword)
                || row.summary.lowercased().contains(keyword)
                || row.id.rawValue.lowercased().contains(keyword)
        }
    }

    var body: some View {
        let _ = appLanguage
        Group {
            if let id = route.featureDetail,
               let tool = ToolRegistry.shared.tools.first(where: { $0.id == id }) {
                FeatureDetailContainer(
                    title: tool.title,
                    symbol: tool.symbol,
                    summary: FeatureCatalog.summary(for: id),
                    toolID: id,
                    isEnabled: binding(for: id)
                ) {
                    detailContent(id)
                }
            } else {
                featureList
            }
        }
    }

    private var featureList: some View {
        let items = visibleRows
        let enabledCount = rows.filter(\.isOn).count
        return VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            toolbar(enabledCount: enabledCount)
                .padding(.horizontal, SettingsChrome.formInset)

            if items.isEmpty {
                emptyState
                    .padding(.horizontal, SettingsChrome.formInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.Spacing.m) {
                        ForEach(FeatureCatalog.order) { group in
                            let members = items.filter { $0.group == group }
                            if !members.isEmpty {
                                groupSection(group, members: members)
                            }
                        }
                    }
                    .padding(.horizontal, SettingsChrome.formInset)
                    .padding(.bottom, Layout.Spacing.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentMargins(.top, 0, for: .scrollContent)
            }
        }
        .padding(.top, SettingsChrome.contentEdge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func toolbar(enabledCount: Int) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubSearchField(placeholder: L10n.Features.searchPlaceholder, text: $query)
                .frame(minWidth: 140, idealWidth: 240, maxWidth: 260)
            ForEach(FeatureFilter.allCases) { option in
                GitHubPillButton(title: option.title, isOn: filter == option) {
                    filter = option
                }
            }
            Spacer(minLength: Layout.Spacing.xs)
            Text(L10n.Features.summary(enabled: enabledCount, total: rows.count))
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func groupSection(_ group: FeatureGroup, members: [FeatureItem]) -> some View {
        let allMembers = rows.filter { $0.group == group }
        return VStack(alignment: .leading, spacing: Layout.Spacing.xs + 2) {
            HStack(spacing: Layout.Spacing.s) {
                Text(group.title)
                Spacer(minLength: 0)
                Text("\(allMembers.filter(\.isOn).count)/\(allMembers.count)")
                    .monospacedDigit()
            }
            .font(Type.meta.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 2)

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: Layout.Spacing.s) {
                ForEach(members) { row in
                    FeatureCard(
                        item: row,
                        isOn: binding(for: row.id),
                        onOpen: { route.showDetail(row.id) }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Layout.Spacing.s) {
            Image(systemName: "magnifyingglass")
                .font(Type.panel)
                .foregroundStyle(Theme.decorationOnly)
            Text(L10n.Features.noMatch)
                .font(Type.label)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func detailContent(_ id: ToolID) -> some View {
        switch id {
        case .quicklink:
            QuickContentPane(initialMode: .links, showsModeSwitch: false)
        case .snippet:
            QuickContentPane(initialMode: .snippets, showsModeSwitch: false)
        case .reminder:
            let settings = ReminderPreferences.shared
            ReminderSettingsPane(settings: settings)
        case .otp:
            OTPSettingsPane(settings: settings)
        case .translate:
            TranslateSettingsPane(settings: TranslationPreferences.shared)
        case .networkMonitor:
            NetworkMonitorSettingsPane()
        default:
            FeatureKeywordDetailPane(toolID: id)
        }
    }

    private func binding(for id: ToolID) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(id) }, set: { enabled in
            settings.setEnabled(id, enabled)
            if id == .translate, !enabled {
                LocalModelRuntime.shared.unload()
            }
        })
    }
}

// MARK: - 筛选状态

private enum FeatureFilter: String, CaseIterable, Identifiable {
    case all, enabled, disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.Features.Filter.all
        case .enabled: return L10n.Features.Filter.enabled
        case .disabled: return L10n.Features.Filter.disabled
        }
    }

    func includes(_ isOn: Bool) -> Bool {
        switch self {
        case .all: return true
        case .enabled: return isOn
        case .disabled: return !isOn
        }
    }
}

private struct FeatureItem: Identifiable {
    let id: ToolID
    let title: String
    let symbol: String
    let summary: String
    let group: FeatureGroup
    let isOn: Bool
}

// MARK: - 卡片

/// 两列紧凑卡片：图标、名称、箭头与开关；整张卡片（除开关）可点进详情，常驻说明不再占第二行。
private struct FeatureCard: View {
    let item: FeatureItem
    @Binding var isOn: Bool
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
    }

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            Button(action: onOpen) {
                HStack(spacing: Layout.Spacing.s) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.toolTint(item.id))
                        .frame(width: 26, height: 26)
                        .overlay {
                            Image(systemName: item.symbol)
                                .font(Type.label.weight(.semibold))
                                .foregroundStyle(Theme.onTint)
                        }
                        .accessibilityHidden(true)

                    Text(item.title)
                        .font(Type.body.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.9)
                        .layoutPriority(1)

                    Spacer(minLength: Layout.Spacing.xs)

                    Image(systemName: "chevron.right")
                        .font(Type.micro.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .offset(x: hovering ? 2 : 0)
                        .accessibilityHidden(true)
                }
                .padding(.leading, Layout.Spacing.m)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Features.manage(item.title))

            Toggle(L10n.Common.enable, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(item.title)
                .padding(.trailing, Layout.Spacing.m)
        }
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .background(hovering ? Theme.multiSelectionFill : Theme.contentWell(for: scheme), in: shape)
        .overlay {
            shape.strokeBorder(Theme.hairline.opacity(hovering ? 0.9 : 0.6), lineWidth: 0.5)
        }
        .contentShape(shape)
        .help(helpText)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }

    private var helpText: String {
        item.summary.isEmpty ? item.title : "\(item.title)\n\(item.summary)"
    }
}

private struct FeatureBackButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.backward")
                .font(Type.label.weight(.semibold))
                .foregroundStyle(Theme.rowText)
                .frame(width: 24, height: 24)
                .background(hovering ? Theme.controlHoverFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .accessibilityLabel(L10n.Features.all)
        .help(L10n.Features.all)
    }
}

// MARK: - 详情统一头部

/// 详情的统一头部：返回、功能图标与名称（附一句说明）、右侧总开关；
/// 头部下方按固定模板给出「功能说明」：两条要点 + 一条输入/结果示例，再进入各功能自己的表单或列表。
/// 内部页面沿用各自的滚动表单，不嵌套第二张滚动视图。
private struct FeatureDetailContainer<Content: View>: View {
    let title: String
    let symbol: String
    let summary: String
    let toolID: ToolID
    @Binding var isEnabled: Bool
    @State private var route = SettingsRoute.shared
    let content: Content

    init(title: String, symbol: String, summary: String, toolID: ToolID,
         isEnabled: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.summary = summary
        self.toolID = toolID
        self._isEnabled = isEnabled
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Layout.Spacing.s) {
                FeatureBackButton { route.select(.tools) }
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.toolTint(toolID))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: symbol)
                            .font(Type.label.weight(.semibold))
                            .foregroundStyle(Theme.onTint)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(Type.body.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(Type.meta)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .help(summary)
                    }
                }
                Spacer(minLength: Layout.Spacing.s)
                Toggle(L10n.Common.enable, isOn: $isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel(title)
            }
            // 抵消内容区为 grouped Form 预留的负内缩，让头部与列表左缘对齐。
            .padding(.horizontal, SettingsChrome.formInset)
            .padding(.top, SettingsChrome.contentEdge)
            .padding(.bottom, Layout.Spacing.l)

            FeatureGuideSection(toolID: toolID)
                .padding(.horizontal, SettingsChrome.formInset)
                .padding(.bottom, Layout.Spacing.l)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentMargins(.top, 0, for: .scrollContent)
        }
    }
}

/// 功能详情固定模板：小标题 + 两条要点 + 一条输入/结果示例。
/// 不铺底色、不加卡片边框，只用留白与字阶建立层级，避免在玻璃上再叠一层底。
private struct FeatureGuideSection: View {
    let toolID: ToolID
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let guide = FeatureCatalog.guide(for: toolID), !guide.points.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.Features.Guide.title)
                    .font(Type.meta.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.bottom, Layout.Spacing.xs + 2)

                VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                    ForEach(Array(guide.points.enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .top, spacing: Layout.Spacing.s) {
                            Circle()
                                .fill(Theme.toolTint(toolID))
                                .frame(width: 4, height: 4)
                                .padding(.top, 7)
                                .accessibilityHidden(true)
                            Text(point)
                                .font(Type.body)
                                .foregroundStyle(Theme.textBody)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.bottom, Layout.Spacing.s + 2)

                HStack(alignment: .center, spacing: Layout.Spacing.s) {
                    Text(L10n.Features.Guide.example)
                        .font(Type.meta.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize()

                    Text(guide.example.input)
                        .font(Type.mono(.label))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                        .padding(.horizontal, Layout.Spacing.s)
                        .frame(height: 24)
                        .background(Theme.editWell(for: scheme),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
                        }

                    Image(systemName: "arrow.right")
                        .font(Type.micro.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)

                    Text(guide.example.result)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}
