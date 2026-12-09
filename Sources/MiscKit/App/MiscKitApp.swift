import AppKit
import SwiftUI

/// App 协议要求至少有一个 Scene，而真正的界面全部由 AppDelegate 用 AppKit 自建。
/// Settings 只是个占位场景；关键是别让它被系统当成"第一个场景"在冷启动时弹出来——
/// 否则会出现一个 900×450 的空白「MiscKit 设置」窗（2026-12-09 实测）。
/// macOS 15 起才有 `defaultLaunchBehavior`，所以按可用性拆成两个 App 壳，只跑其中一个；
/// 14 没有抑制 API，用 SettingsSceneCloser 在窗口一挂上就把它藏掉关掉。
@main
struct MiscKitApp {
    static func main() {
        if #available(macOS 15.0, *) {
            ModernApp.main()
        } else {
            LegacyApp.main()
        }
    }
}

@available(macOS 15.0, *)
private struct ModernApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { SettingsSceneCloser() }
            .defaultLaunchBehavior(.suppressed)
            .commands {
                // 设置入口只留状态栏菜单里那一个（AppKit 自建窗口）。
                // 删掉系统自动生成的 Settings 菜单项，⌘, 就不会打开这个空壳场景。
                CommandGroup(replacing: .appSettings) {}
            }
    }
}

private struct LegacyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { SettingsSceneCloser() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
            }
    }
}

/// Settings 场景的窗口壳：没有内容，挂到窗口上就立刻隐藏并关掉。
/// 正常路径下这个场景根本不会被呈现（15+ 被抑制、14 不自动弹）；
/// 这里只是兜底，保证任何情况下都不会留下一个空白设置窗。
private struct SettingsSceneCloser: View {
    var body: some View {
        SettingsShellCloser()
            .frame(width: 1, height: 1)
    }
}

private struct SettingsShellCloser: NSViewRepresentable {
    func makeNSView(context: Context) -> SettingsShellCloserView {
        SettingsShellCloserView(frame: .zero)
    }

    func updateNSView(_ nsView: SettingsShellCloserView, context: Context) {}
}

private final class SettingsShellCloserView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.alphaValue = 0
        DispatchQueue.main.async { [weak window] in
            window?.orderOut(nil)
            window?.close()
        }
    }
}
