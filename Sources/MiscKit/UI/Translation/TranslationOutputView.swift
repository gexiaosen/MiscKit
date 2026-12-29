import AppKit
import MiscKitCore
import SwiftUI

/// 译文输出区：只用一块固定宽度的 NSTextView 承载流式/最终译文。
///
/// 不用 SwiftUI `Text` 逐 token 重排，原因有两个：
/// 1. 滚动条出现/消失会改变 `Text` 可用宽度，已输出的行会被整体重新折行，看起来就是文字在跳；
/// 2. 每次把整段文字重新设一遍会丢布局状态，已经排好的行也要重算。
///
/// 这里把滚动条固定为 overlay，宽度始终不变；流式增量只向 `NSTextStorage` 末尾追加，
/// 已输出的段落不会被重新排版；收尾成功时若文本一致则完全不重写。
struct TranslationOutputView: NSViewRepresentable {
    let text: String
    let isStreaming: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = TranslationOutputScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.focusRingType = .none
        scrollView.contentView.drawsBackground = false

        let textView = NSTextView(frame: .zero)
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesFindBar = false
        textView.focusRingType = .none
        textView.textContainerInset = NSSize(
            width: TranslationOutputMetrics.horizontalInset,
            height: TranslationOutputMetrics.verticalInset)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.defaultLow, for: .vertical)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.apply(text: text, isStreaming: isStreaming,
                                  to: textView, in: scrollView)
    }

    @MainActor
    final class Coordinator {
        private var renderedText: String?
        private var wasStreaming = false

        private lazy var textAttributes: [NSAttributedString.Key: Any] = {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = TranslationOutputMetrics.lineSpacing
            paragraph.paragraphSpacing = TranslationOutputMetrics.paragraphSpacing
            paragraph.hyphenationFactor = 0
            return [
                .font: NSFont.preferredFont(forTextStyle: .body),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        }()

        func apply(text: String, isStreaming: Bool,
                   to textView: NSTextView, in scrollView: NSScrollView) {
            let previous = renderedText ?? ""
            guard text != previous else {
                // 流式最后一块与最终结果完全一致时没有内容变化，只结束跟随状态，
                // 不重设整段文字，避免收尾时闪一下或跳回顶部。
                wasStreaming = isStreaming
                return
            }

            let wasAtBottom = isNearBottom(textView, in: scrollView)
            let canAppend = isStreaming && wasStreaming && !previous.isEmpty
                && text.hasPrefix(previous)

            textView.textStorage?.beginEditing()
            if canAppend, let storage = textView.textStorage {
                let suffix = String(text.dropFirst(previous.count))
                storage.append(NSAttributedString(string: suffix, attributes: textAttributes))
            } else {
                textView.textStorage?.setAttributedString(
                    NSAttributedString(string: text, attributes: textAttributes))
            }
            textView.textStorage?.endEditing()

            renderedText = text
            if isStreaming {
                if wasAtBottom {
                    scrollToBottom(textView, in: scrollView)
                }
            } else if wasStreaming && wasAtBottom {
                scrollToBottom(textView, in: scrollView)
            }
            wasStreaming = isStreaming
        }

        private func isNearBottom(_ textView: NSTextView, in scrollView: NSScrollView) -> Bool {
            let visible = textView.visibleRect
            return visible.maxY >= textView.bounds.height - TranslationOutputMetrics.bottomFollowSlack
        }

        /// 流式阶段只跟随到底部；用户往上翻看时不再抢滚动位置。
        private func scrollToBottom(_ textView: NSTextView, in scrollView: NSScrollView) {
            guard let storage = textView.textStorage else { return }
            textView.scrollRangeToVisible(
                NSRange(location: max(0, storage.length - 1), length: 0))
        }
    }
}

enum TranslationOutputMetrics {
    static let horizontalInset: CGFloat = Layout.Spacing.m + 2
    static let verticalInset: CGFloat = Layout.Spacing.m
    static let lineSpacing: CGFloat = 5
    static let paragraphSpacing: CGFloat = 6
    static let bottomFollowSlack: CGFloat = 36
}

/// 固定文档宽度等于可见区宽度：窗口或面板缩放时只改折行，滚动条永远不会挤窄文字。
private final class TranslationOutputScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        let width = contentSize.width
        guard width > 0, abs(textView.frame.width - width) > 0.5 else { return }
        var frame = textView.frame
        frame.origin.x = 0
        frame.size.width = width
        textView.frame = frame
    }
}
