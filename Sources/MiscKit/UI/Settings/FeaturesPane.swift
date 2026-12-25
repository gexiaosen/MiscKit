import MiscKitCore
import SwiftUI

/// 功能清单只负责开关与入口；需要配置的项进入对应详情，不继续扩张侧栏。
struct FeaturesPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage
    @State private var route = SettingsRoute.shared

    private static let detailTools: Set<ToolID> = [.quicklink, .snippet, .reminder]

    private struct Row: Identifiable {
        let id: ToolID
        let title: String
        let symbol: String
        let summary: String
        let group: FeatureGroup
        let isOn: Bool
    }

    private var rows: [Row] {
        ToolRegistry.shared.tools.map { tool in
            Row(id: tool.id, title: tool.title, symbol: tool.symbol,
                summary: FeatureCatalog.summary(for: tool.id),
                group: FeatureCatalog.group(for: tool.id), isOn: settings.isEnabled(tool.id))
        }
    }

    var body: some View {
        let _ = appLanguage
        Group {
            if let id = route.featureDetail,
               let tool = ToolRegistry.shared.tools.first(where: { $0.id == id }),
               Self.detailTools.contains(id) {
                FeatureDetailContainer(title: tool.title, symbol: tool.symbol, toolID: id) {
                    detailContent(id)
                }
            } else {
                featureList
            }
        }
        .onAppear {
            if let id = route.featureDetail, !Self.detailTools.contains(id) {
                route.featureDetail = nil
            }
        }
    }

    private var featureList: some View {
        Form {
            ForEach(FeatureCatalog.order) { group in
                let members = rows.filter { $0.group == group }
                if !members.isEmpty {
                    Section {
                        ForEach(members) { row in featureRow(row) }
                    } header: {
                        HStack(spacing: Layout.Spacing.s) {
                            Text(group.title)
                            Spacer(minLength: 0)
                            Text("\(members.filter(\.isOn).count)/\(members.count)")
                                .monospacedDigit()
                        }
                        .font(Type.meta.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func detailContent(_ id: ToolID) -> some View {
        switch id {
        case .quicklink:
            QuickContentPane(initialMode: .links, showsModeSwitch: false)
        case .snippet:
            QuickContentPane(initialMode: .snippets, showsModeSwitch: false)
        case .reminder:
            ReminderSettingsPane(settings: settings)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func featureRow(_ row: Row) -> some View {
        HStack(alignment: .center, spacing: Layout.Spacing.m) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.toolTint(row.id))
                .frame(width: 26, height: 26)
                .overlay {
                    Image(systemName: row.symbol)
                        .font(Type.label.weight(.semibold))
                        .foregroundStyle(Theme.onTint)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                Text(row.title)
                    .font(Type.body.weight(.medium))
                    .foregroundStyle(Theme.rowText)
                if !row.summary.isEmpty {
                    Text(row.summary)
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Layout.Spacing.s)
            if Self.detailTools.contains(row.id) {
                Button(L10n.Features.manage) { route.showDetail(row.id) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.Features.manage(row.title))
            }
            Toggle(L10n.Common.enable, isOn: binding(for: row.id))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(row.title)
        }
        .padding(.vertical, Layout.Spacing.xs)
    }

    private func binding(for id: ToolID) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(id) }, set: { settings.setEnabled(id, $0) })
    }
}

/// 详情的统一头部；内部页面沿用各自的滚动表单，不嵌套第二张滚动视图。
private struct FeatureDetailContainer<Content: View>: View {
    let title: String
    let symbol: String
    let toolID: ToolID
    @State private var route = SettingsRoute.shared
    let content: Content

    init(title: String, symbol: String, toolID: ToolID, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.toolID = toolID
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Layout.Spacing.s) {
                Button { route.select(.tools) } label: {
                    Image(systemName: "chevron.backward")
                        .font(Type.body.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.Features.all)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.toolTint(toolID))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: symbol)
                            .font(Type.label.weight(.semibold))
                            .foregroundStyle(Theme.onTint)
                    }
                    .accessibilityHidden(true)
                Text(title).font(Type.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            // 抵消内容区为 grouped Form 预留的负内缩，让头部与列表左缘对齐。
            .padding(.horizontal, SettingsChrome.formInset)
            .padding(.top, SettingsChrome.contentEdge)
            .padding(.bottom, Layout.Spacing.s)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentMargins(.top, 0, for: .scrollContent)
        }
    }
}
