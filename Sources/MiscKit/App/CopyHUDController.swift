import AppKit
import MiscKitCore
import SwiftUI

/// 面板收起后的短暂「已复制」轻提示。
/// 是一块不抢焦点的无边框浮层：不接收鼠标、不参与窗口切换，约 1.4 秒后自动淡出。
@MainActor
final class CopyHUDController {
    static let shared = CopyHUDController()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var generation = 0

    private init() {}

    func showCopied() {
        show(L10n.Common.copied)
    }

    func show(_ text: String) {
        let hosting = NSHostingView(rootView: CopyHUDView(text: text))
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return }

        let panel = self.panel ?? makePanel()
        panel.contentView = hosting
        panel.setContentSize(size)
        position(panel, size: size)
        self.panel = panel

        dismissTask?.cancel()
        generation += 1
        let currentGeneration = generation

        let settings = AppSettings.shared
        let a11y = AccessibilityPreferences.shared
        let fadeIn = a11y.motionDuration(Layout.Motion.toast, scale: settings.motionScale)

        panel.alphaValue = fadeIn > 0 ? 0 : 1
        panel.orderFrontRegardless()
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MISCKIT_DEBUG_CAPTURE_COPY_HUD"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak panel] in
                guard let view = panel?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: path))
                }
            }
        }
        #endif
        if fadeIn > 0 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeIn
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }

        dismissTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled, let self, let panel,
                  currentGeneration == self.generation else { return }
            let fadeOut = a11y.motionDuration(Layout.Motion.toast, scale: settings.motionScale)
            if fadeOut > 0 {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = fadeOut
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 0
                }
            } else {
                panel.alphaValue = 0
            }
            guard !Task.isCancelled, currentGeneration == self.generation else { return }
            panel.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        return panel
    }

    /// 和启动器同一条定位规则：默认在屏幕上方同一锚点，屏幕居中模式则落在屏幕正中。
    private func position(_ panel: NSPanel, size: CGSize) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let x = visible.midX - size.width / 2
        let y: CGFloat
        if AppSettings.shared.position == .screenCenter {
            y = visible.midY - size.height / 2
        } else {
            y = visible.maxY - visible.height * Layout.Metric.topInsetRatio - size.height
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

/// 墨底反色的胶囊，与面板里的「已复制」提示同一套语言；外圈留透明边给投影。
private struct CopyHUDView: View {
    let text: String

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            Image(systemName: "checkmark")
                .font(Type.micro.weight(.bold))
            Text(text)
                .font(Type.label.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.inkInverted)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Theme.ink, in: Capsule())
        .shadow(color: Theme.chromeShadow, radius: 10, y: 3)
        .padding(12)
        .fixedSize()
    }
}
