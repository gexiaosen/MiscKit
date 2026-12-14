import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI
import Vision
import MiscKitCore

/// 从当前屏幕选一个二维码。只截一次屏、只在内存里识别，退出后不保留截图。
/// 需要「屏幕录制」权限；这是用户主动点按钮才会走的路径，不做后台截屏。
enum OTPScreenQRPicker {
    enum PickError: LocalizedError, Equatable {
        case permissionDenied
        case captureFailed
        case noBarcode
        case cancelled

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return L10n.OTP.QR.permissionDenied
            case .captureFailed: return L10n.OTP.QR.captureFailed
            case .noBarcode: return L10n.OTP.QR.noBarcode
            case .cancelled: return nil
            }
        }
    }

    fileprivate struct DetectedCode: Identifiable {
        let id = UUID()
        let payload: String
        /// 屏幕坐标系里的矩形（顶层为原点左上，和 SwiftUI 的 `.position` 一致）。
        let rect: CGRect
    }

    fileprivate struct Target {
        let frame: CGRect
        let image: NSImage
        let codes: [DetectedCode]
    }

    @MainActor
    static func pick() async throws -> String {
        if !CGPreflightScreenCaptureAccess() {
            let granted = CGRequestScreenCaptureAccess()
            PermissionCenter.shared.refresh()
            guard granted else { throw PickError.permissionDenied }
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false,
                                                                         onScreenWindowsOnly: true)
        } catch {
            throw PickError.captureFailed
        }
        guard !content.displays.isEmpty else { throw PickError.captureFailed }

        var targets: [Target] = []
        var captured = 0
        for display in content.displays {
            do {
                let image = try await capture(display)
                captured += 1
                targets.append(Target(frame: display.frame,
                                      image: NSImage(cgImage: image, size: display.frame.size),
                                      codes: detect(in: image, frame: display.frame)))
            } catch {
                continue
            }
        }
        guard captured > 0 else { throw PickError.captureFailed }
        guard targets.contains(where: { !$0.codes.isEmpty }) else { throw PickError.noBarcode }

        return try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<String, Error>) in
            let session = ScreenQRSelectionSession(targets: targets, continuation: continuation)
            session.start()
        }
    }

    private static func capture(_ display: SCDisplay) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                          configuration: configuration)
    }

    private static func detect(in image: CGImage, frame: CGRect) -> [DetectedCode] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
            let box = observation.boundingBox
            // Vision 的原点在左下、归一化到 0...1；SwiftUI 原点在左上。
            let rect = CGRect(x: box.minX * frame.width,
                              y: (1 - box.maxY) * frame.height,
                              width: box.width * frame.width,
                              height: box.height * frame.height)
            return DetectedCode(payload: payload, rect: rect)
        }
    }
}

@MainActor
private final class ScreenQRSelectionSession {
    /// 必须由静态变量持有整段会话；否则 `pick()` 返回后窗口会被释放。
    private static var active: ScreenQRSelectionSession?

    private let targets: [OTPScreenQRPicker.Target]
    private let continuation: CheckedContinuation<String, Error>
    private var windows: [NSWindow] = []
    private var keyMonitor: Any?
    private var finished = false

    init(targets: [OTPScreenQRPicker.Target],
         continuation: CheckedContinuation<String, Error>) {
        self.targets = targets
        self.continuation = continuation
    }

    func start() {
        Self.active = self
        for target in targets {
            let panel = ScreenQRPanel(contentRect: target.frame,
                                      styleMask: [.borderless],
                                      backing: .buffered,
                                      defer: false)
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isOpaque = false
            panel.backgroundColor = NSColor.clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.isReleasedWhenClosed = false

            let root = ScreenQRSelectionView(
                frame: target.frame,
                image: target.image,
                codes: target.codes,
                onPick: { [weak self] code in self?.finish(.success(code.payload)) },
                onCancel: { [weak self] in self?.cancel() }
            )
            panel.contentView = NSHostingView(rootView: root)
            panel.setFrame(target.frame, display: true)
            panel.orderFrontRegardless()
            windows.append(panel)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            }
            return event
        }
    }

    private func cancel() {
        finish(.failure(OTPScreenQRPicker.PickError.cancelled))
    }

    private func finish(_ result: Result<String, Error>) {
        guard !finished else { return }
        finished = true
        Self.active = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        continuation.resume(with: result)
    }
}

private final class ScreenQRPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct ScreenQRSelectionView: View {
    let frame: CGRect
    let image: NSImage
    let codes: [OTPScreenQRPicker.DetectedCode]
    let onPick: (OTPScreenQRPicker.DetectedCode) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: image)
                .resizable()
                .frame(width: frame.width, height: frame.height)
            Color.black.opacity(0.55)
                .frame(width: frame.width, height: frame.height)

            ForEach(codes) { code in
                Button {
                    onPick(code)
                } label: {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        )
                        .frame(width: max(44, code.rect.width + 16),
                               height: max(44, code.rect.height + 16))
                }
                .buttonStyle(.plain)
                .position(x: code.rect.midX, y: code.rect.midY)
                .help(L10n.OTP.QR.screenPick)
            }

            VStack(spacing: Layout.Spacing.s) {
                Text(L10n.OTP.QR.screenInstruction)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, Layout.Spacing.l)
                    .padding(.vertical, Layout.Spacing.s)
                    .background(.black.opacity(0.55), in: Capsule())
                Button(L10n.Common.cancel) { onCancel() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 36)
            .allowsHitTesting(true)
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(Rectangle())
        .onExitCommand(perform: onCancel)
    }
}
