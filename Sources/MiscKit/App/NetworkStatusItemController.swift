import AppKit
import MiscKitCore

/// 菜单栏速率状态项：上下两行（上传在上、下载在下），点一下打开启动器里的流量监控工作区。
/// 与 AppDelegate 里那个主菜单状态项相互独立；功能关闭或偏好关掉时由 AppDelegate 移除。
@MainActor
final class NetworkStatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var renderer: NetworkRatesRenderer
    private var lastText = ""
    private var lastRates: (up: Double, down: Double) = (0, 0)

    /// 点击状态项：由 AppDelegate 打开面板并切到流量监控工作区。
    var onOpen: (() -> Void)?

    init(showArrows: Bool) {
        renderer = NetworkRatesRenderer(showArrows: showArrows)
        super.init()
        statusItem.length = renderer.width + 8
        if let button = statusItem.button {
            button.image = renderer.image(up: 0, down: 0)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel(L10n.NetworkMonitor.MenuBar.accessibility)
        }
    }

    /// 设置里切换「显示箭头」：换画法、改宽度、立刻重画。
    func setShowArrows(_ show: Bool) {
        renderer = NetworkRatesRenderer(showArrows: show)
        statusItem.length = renderer.width + 8
        lastText = ""
        update(up: lastRates.up, down: lastRates.down)
    }

    /// 每秒一帧的读数（up = 上传 / tx，down = 下载 / rx）。
    /// 显示文本没变就不换图：每换一次图，系统要给菜单栏重拍一张快照。
    func update(up: Double, down: Double) {
        lastRates = (up, down)
        let tip = L10n.NetworkMonitor.MenuBar.tooltip(down: TrafficFormat.rate(down),
                                                      up: TrafficFormat.rate(up))
        statusItem.button?.toolTip = tip
        statusItem.button?.setAccessibilityLabel("\(L10n.NetworkMonitor.MenuBar.accessibility) \(tip)")
        let text = TrafficFormat.rate(up) + "|" + TrafficFormat.rate(down)
        guard text != lastText else { return }
        lastText = text
        statusItem.button?.image = renderer.image(up: up, down: down)
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func handleClick(_ sender: Any?) {
        onOpen?()
    }
}

/// 画菜单栏那张两行速率的模板图。
/// 三列对齐：箭头靠左、数字靠右、单位靠左；宽度固定，数字跳动时不挤动旁边的图标。
@MainActor
final class NetworkRatesRenderer {
    private let font: NSFont
    private let showArrows: Bool
    private let arrowWidth: CGFloat
    private let numberWidth: CGFloat
    private let unitWidth: CGFloat
    private let gap1: CGFloat
    private let gap2: CGFloat = 2.5
    let width: CGFloat

    init(showArrows: Bool) {
        self.showArrows = showArrows
        font = Self.makeFont()
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        func w(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: attrs).width) }
        arrowWidth = showArrows ? max(w("↑"), w("↓")) : 0
        gap1 = showArrows ? 2 : 0
        numberWidth = ["999", "99.9", "9.99"].map(w).max() ?? 20
        unitWidth = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s"].map(w).max() ?? 24
        width = arrowWidth + gap1 + numberWidth + gap2 + unitWidth
    }

    /// monospacedDigitSystemFont 偶发返回 nil（声明是非空，Swift 不检查）；建一次缓存，拿到 nil 用系统字体顶。
    private static func makeFont() -> NSFont {
        let f = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        if unsafeBitCast(f, to: UnsafeRawPointer?.self) == nil {
            return NSFont.systemFont(ofSize: 9.5, weight: .medium)
        }
        return f
    }

    /// 先把字画进位图：系统给菜单栏拍快照时只是贴图，不再重新排版文字。
    func image(up: Double, down: Double) -> NSImage {
        let height = NSStatusBar.system.thickness
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let pw = Int((width * scale).rounded(.up)), ph = Int((height * scale).rounded(.up))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return NSImage() }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let lineH: CGFloat = 10.5
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let blockY = (height - lineH * 2) / 2 - 1
        func row(_ arrow: String, _ parts: (value: String, unit: String), y: CGFloat) {
            if showArrows {
                (arrow as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attrs)
            }
            let n = parts.value as NSString
            let nWidth = n.size(withAttributes: attrs).width
            n.draw(at: NSPoint(x: arrowWidth + gap1 + numberWidth - nWidth, y: y), withAttributes: attrs)
            ((parts.unit + "/s") as NSString).draw(
                at: NSPoint(x: arrowWidth + gap1 + numberWidth + gap2, y: y),
                withAttributes: attrs)
        }
        row("↑", TrafficFormat.parts(up), y: blockY + lineH)
        row("↓", TrafficFormat.parts(down), y: blockY)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}