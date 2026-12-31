import AppKit
import MiscKitCore

/// 菜单栏图标右侧要展示的数据块：由数据源产出，统一协调器负责和 MiscKit 图标合成同一张模板图。
struct MenuBarBadge {
    enum Content {
        case text(String)
        case image(NSImage, width: CGFloat)
    }

    let content: Content
    let tooltip: String?
    let accessibilityLabel: String
}

/// 菜单栏数据的统一契约：功能只注册数据源，不再各自创建 `NSStatusItem`。
/// 新功能想上菜单栏，只需注册一个 provider：它会自动出现在右键菜单的展示选项里（按注册顺序）。
@MainActor
protocol MenuBarDataProvider: AnyObject {
    var kind: MenuBarData { get }
    /// 右键菜单里展示的名字；由数据源自己提供，支持随语言变化重读。
    var title: String { get }
    /// 功能开着并且当前确实有可展示的数据（例如提醒计划已启用）。
    var isAvailable: Bool { get }
    /// 数据或可用性变化时通知协调器；协调器注册时注入。
    var onUpdate: (() -> Void)? { get set }
    func currentBadge() -> MenuBarBadge?
}

/// 右键菜单里的一个展示选项：只收录当前可用的数据源。
struct MenuBarOption {
    let data: MenuBarData
    let title: String
}

/// 全应用唯一的菜单栏附加数据协调器：主状态项仍是 AppDelegate 里的那一个，
/// 这里只负责按 `AppSettings.menuBarData` 选中的数据源重画「Logo + 数据」组合图。
@MainActor
final class MenuBarCoordinator {
    private weak var button: NSStatusBarButton?
    private var mark: NSImage?
    /// 按注册顺序保存：菜单里的排列顺序就是这里的注册顺序。
    private var providers: [MenuBarDataProvider] = []
    /// 已安装状态项后又有新数据源注册时通知 App 重建菜单。
    var onOptionsChanged: (() -> Void)?

    init() {}

    func attach(button: NSStatusBarButton?, mark: NSImage?) {
        self.button = button
        self.mark = mark
        refresh()
    }

    func detach(button: NSStatusBarButton?) {
        guard self.button === button else { return }
        self.button = nil
        self.mark = nil
    }

    func register(_ provider: MenuBarDataProvider) {
        if let index = providers.firstIndex(where: { $0.kind == provider.kind }) {
            providers[index].onUpdate = nil
            providers[index] = provider
        } else {
            providers.append(provider)
        }
        let kind = provider.kind
        provider.onUpdate = { [weak self] in self?.providerDidUpdate(kind) }
        refresh()
        onOptionsChanged?()
    }

    func unregister(_ kind: MenuBarData) {
        guard let index = providers.firstIndex(where: { $0.kind == kind }) else { return }
        providers[index].onUpdate = nil
        providers.remove(at: index)
        refresh()
    }

    /// 右键菜单的可选条目：固定以「仅图标」开头，后面只列当前可用的数据源。
    /// 功能没开、或提醒计划没启用时对应条目不出现在菜单里，而不是灰着占位。
    var menuOptions: [MenuBarOption] {
        var options = [MenuBarOption(data: .none, title: L10n.Menu.menuBarNone)]
        options.append(contentsOf: providers.filter(\.isAvailable).map {
            MenuBarOption(data: $0.kind, title: $0.title)
        })
        return options
    }

    /// 实际生效的展示选项：选中的数据源暂时不可用时按「仅图标」呈现；
    /// 但设置里保存的选择不改，功能重新打开后可自动恢复。
    var effectiveSelection: MenuBarData {
        let selection = AppSettings.shared.menuBarData
        return isAvailable(selection) ? selection : .none
    }

    /// 右键菜单里判断某个选项是否可选；「仅图标」永远可选。
    func isAvailable(_ kind: MenuBarData) -> Bool {
        if kind == .none { return true }
        return providers.first(where: { $0.kind == kind })?.isAvailable ?? false
    }

    /// 只有当前选中的数据源才需要重画，其他功能的实时回调不会碰状态项。
    func providerDidUpdate(_ kind: MenuBarData) {
        guard AppSettings.shared.menuBarData == kind else { return }
        refresh()
    }

    func refresh() {
        guard let button, let mark else { return }
        let selection = effectiveSelection
        let badge: MenuBarBadge?
        if selection != .none,
           let provider = providers.first(where: { $0.kind == selection }),
           provider.isAvailable {
            badge = provider.currentBadge()
        } else {
            badge = nil
        }
        guard let badge else {
            button.title = ""
            button.image = mark
            button.imagePosition = .imageOnly
            button.toolTip = "MiscKit"
            button.setAccessibilityLabel("MiscKit")
            return
        }
        button.title = ""
        button.image = Self.compose(mark: mark, badge: badge) ?? mark
        button.imagePosition = .imageOnly
        button.toolTip = badge.tooltip
        button.setAccessibilityLabel(badge.accessibilityLabel)
    }

    private static func compose(mark: NSImage, badge: MenuBarBadge) -> NSImage? {
        let thickness = NSStatusBar.system.thickness
        let markWidth: CGFloat = 20
        let markHeight: CGFloat = 14
        let gap: CGFloat = 4

        let text: String?
        let badgeImage: NSImage?
        let badgeWidth: CGFloat
        var textAttributes: [NSAttributedString.Key: Any] = [:]
        switch badge.content {
        case .text(let value):
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            textAttributes = [.font: font, .foregroundColor: NSColor.black]
            text = value
            badgeImage = nil
            badgeWidth = ceil((value as NSString).size(withAttributes: textAttributes).width)
        case .image(let image, let width):
            text = nil
            badgeImage = image
            badgeWidth = width
        }
        guard badgeWidth > 0 else { return nil }

        let totalWidth = markWidth + gap + badgeWidth
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let pw = Int((totalWidth * scale).rounded(.up))
        let ph = Int((thickness * scale).rounded(.up))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: totalWidth, height: thickness)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        mark.draw(in: NSRect(x: 0, y: (thickness - markHeight) / 2, width: markWidth, height: markHeight))
        let badgeX = markWidth + gap
        if let badgeImage {
            badgeImage.draw(in: NSRect(x: badgeX, y: 0, width: badgeWidth, height: thickness))
        } else if let text {
            let size = (text as NSString).size(withAttributes: textAttributes)
            (text as NSString).draw(at: NSPoint(x: badgeX, y: (thickness - size.height) / 2),
                                    withAttributes: textAttributes)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
