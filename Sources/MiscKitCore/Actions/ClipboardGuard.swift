import AppKit
import Foundation

/// 全 App 唯一的剪贴板**写入口**，并且负责验证码复制后自动清出剪贴板。
///
/// 只在"剪贴板还是我们写的那一份"时才清：用户中途复制了别的东西就不该被我们抹掉，
/// 所以记 changeCount 而不是记内容。
///
/// `lastOwnChangeCount` 还服务另一件事：唤起面板时会自动带入刚复制的内容
/// （`ClipboardPrefill`），而**我们自己刚复制的验证码/会议号绝不能被带进搜索框**——
/// 那会把密钥摊在一个 22pt 的输入条上。收成一个写入口，这条排除才是结构事实而不是约定。
@MainActor
public final class ClipboardGuard {
    public static let shared = ClipboardGuard()

    /// 清剪贴板前的停留秒数（普通密钥的兜底上限）
    public var lifetime: TimeInterval = 60

    /// 让剪贴板管理器跳过这一条的约定类型。Safay 用同一组 UTI；
    /// 不认这套约定的工具会照常记录，所以它只是"尽量"，不是保证。
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// 最后一次由本 App 写入时的 changeCount；`ClipboardWatch` 用它识别"这份是我们自己复制的"。
    public private(set) var lastOwnChangeCount: Int?

    private var task: Task<Void, Never>?
    /// 单测注入一块**私有命名板**：动 `general` 会把用户真剪贴板抹掉，
    /// 而且任何别的 App 中途复制一下，这条用例就红了（实测偶发失败过一次）。
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// 普通写入（路径、会议号、整张稿纸）。
    @discardableResult
    public func write(_ text: String) -> Bool {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return false }
        lastOwnChangeCount = pasteboard.changeCount
        return true
    }

    /// 密钥：写完登记为敏感/临时内容，并起自动清出。
    /// `validFor` 传当前验证码的剩余秒数：周期已经走完的码没有留在板上的意义，
    /// 实际停留取 min(lifetime, validFor)，最少 1 秒（立刻清会让粘贴来不及）。
    @discardableResult
    public func copySecret(_ text: String, validFor: TimeInterval? = nil) -> Bool {
        guard writeSecret(text) else { return false }
        let seconds: TimeInterval
        if let validFor {
            seconds = min(lifetime, max(1, validFor))
        } else {
            seconds = lifetime
        }
        scheduleClear(after: seconds)
        return true
    }

    private func writeSecret(_ text: String) -> Bool {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return false }
        // 只放空数据、不放内容：这两个类型是给剪贴板管理器看的标记，不是可粘贴的数据。
        _ = pasteboard.setData(Data(), forType: Self.concealedType)
        _ = pasteboard.setData(Data(), forType: Self.transientType)
        lastOwnChangeCount = pasteboard.changeCount
        return true
    }

    /// 复制**文件本身**：写进去的是文件引用而不是文字，访达/微信/Word 粘贴时按各自规则取文件。
    /// `clearContents` 不能省：实测 `writeObjects` 不顶掉旧内容，上一段文字还留在板上，
    /// 粘贴方完全可能拿到那段文字而不是这些文件。changeCount 也要登记 —— 少了那一行，
    /// 面板会把「刚自己复制的文件」当成外部新复制的内容带进搜索框。
    @discardableResult
    public func copyFiles(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(urls as [NSURL]) else { return false }
        lastOwnChangeCount = pasteboard.changeCount
        return true
    }

    private func scheduleClear(after seconds: TimeInterval) {
        task?.cancel()
        let expected = pasteboard.changeCount
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.clearIfStillOurs(expected)
        }
    }

    private func clearIfStillOurs(_ expected: Int) {
        guard pasteboard.changeCount == expected else { return }
        pasteboard.clearContents()
        // 清空也是"我们动的手"，一并登记，免得面板把空剪贴板当成刚复制的内容
        lastOwnChangeCount = pasteboard.changeCount
    }

#if DEBUG
    /// 测试等待真正的清理任务收尾，避免主 actor 繁忙时固定睡眠先于定时器恢复。
    func waitForScheduledClear() async {
        await task?.value
    }

    /// 先取回已排期任务，再调用正式取消入口；测试可据此验证取消后的最终状态。
    func cancelPendingClearAndWait() async {
        let pending = task
        cancelPendingClear()
        await pending?.value
    }
#endif

    /// 面板关掉/切走时不取消：60 秒到了还是该清。只有显式撤销才停。
    public func cancelPendingClear() {
        task?.cancel()
        task = nil
    }
}
