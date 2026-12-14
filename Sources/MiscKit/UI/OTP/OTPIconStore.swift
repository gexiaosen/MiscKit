import AppKit
import CryptoKit
import Foundation
import MiscKitCore

/// 站点图标仓库：只负责“按域名取一张图标并缓存”，不参与 OTP 出码。
///
/// 网络面刻意做窄：只允许 https、只请求裸域名根部的 favicon，或页面里声明的
/// `rel=icon` 地址；不经过 Google/DuckDuckGo 等第三方图标服务。默认关闭由
/// `AppSettings.otpSiteBadgesEnabled` 控制，关闭时这个仓库不会被调用。
@MainActor
final class OTPIconStore {
    static let shared = OTPIconStore()

    private let directoryURL: URL
    private let session: URLSession
    private var memory: [String: NSImage] = [:]
    private var negative: Set<String> = []
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    static var defaultDirectory: URL {
        AppStoragePaths.subdirectory("OTP").appendingPathComponent("Icons", isDirectory: true)
    }

    init(directoryURL: URL = OTPIconStore.defaultDirectory) {
        self.directoryURL = directoryURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.httpAdditionalHeaders = [
            "User-Agent": "MiscKit/1.2 OTPIconFetcher (macOS)",
        ]
        self.session = URLSession(configuration: config)
    }

    /// 同步读内存/磁盘缓存，给列表首帧用；没有就返回 nil，继续显示字母标。
    func cachedImage(for domain: String) -> NSImage? {
        if let image = memory[domain] { return image }
        guard let image = readFromDisk(domain: domain) else { return nil }
        memory[domain] = image
        return image
    }

    /// 先查缓存，再发起一次请求。失败会记在本进程的 negative 集合里，
    /// 避免每次滚动都重复打同一个 404；下次启动会重试。
    func image(for domain: String) async -> NSImage? {
        if let image = memory[domain] { return image }
        if let image = readFromDisk(domain: domain) {
            memory[domain] = image
            return image
        }
        if negative.contains(domain) { return nil }
        if let task = inFlight[domain] { return await task.value }

        let task = Task { @MainActor [weak self] in
            await self?.loadFromNetwork(domain: domain)
        }
        inFlight[domain] = task
        let result = await task.value
        inFlight[domain] = nil
        if let result {
            memory[domain] = result
        } else {
            negative.insert(domain)
        }
        return result
    }

    func clearMemory() {
        memory.removeAll()
        negative.removeAll()
    }

    /// 关闭「站点图标」时连磁盘缓存一起清掉，避免关掉之后还留着服务域名痕迹。
    func clearCache() {
        clearMemory()
        try? FileManager.default.removeItem(at: directoryURL)
    }

    private func loadFromNetwork(domain: String) async -> NSImage? {
        // 首页声明通常比根目录的 16/32px favicon.ico 清晰，先解析它。
        if let html = await fetchHTML(domain: domain),
           let href = iconHref(in: html),
           let base = URL(string: "https://\(domain)/"),
           let url = URL(string: href, relativeTo: base)?.absoluteURL,
           let icon = await fetchImage(url.absoluteString) {
            saveToDisk(icon, domain: domain)
            return icon
        }
        if let icon = await fetchImage("https://\(domain)/apple-touch-icon.png") {
            saveToDisk(icon, domain: domain)
            return icon
        }
        if let icon = await fetchImage("https://\(domain)/favicon.ico") {
            saveToDisk(icon, domain: domain)
            return icon
        }
        return nil
    }

    private func fetchImage(_ raw: String) async -> NSImage? {
        guard var components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https" else { return nil }
        components.scheme = "https"
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 8)
        request.setValue("image/avif,image/webp,image/png,image/x-icon,image/*;q=0.8,*/*;q=0.5",
                         forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count <= 1_500_000,
              let image = NSImage(data: data),
              image.size.width >= 8,
              image.size.height >= 8 else { return nil }
        return image
    }

    private func fetchHTML(domain: String) async -> String? {
        guard let url = URL(string: "https://\(domain)/") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 8)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count <= 512_000 else { return nil }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    private func iconHref(in html: String) -> String? {
        let regex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive])
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex?.matches(in: html, options: [], range: range) ?? []
        var best: (score: Int, href: String)?
        for match in matches {
            guard let tagRange = Range(match.range, in: html) else { continue }
            let tag = String(html[tagRange])
            guard let rel = attribute("rel", in: tag)?.lowercased(),
                  rel.contains("icon"),
                  !rel.contains("mask-icon"),
                  let href = attribute("href", in: tag),
                  !href.isEmpty else { continue }

            // 优先 apple-touch-icon / 大尺寸；没有 sizes 的普通 icon 给中间分。
            var score = 50
            if rel.contains("apple-touch-icon") { score = 90 }
            if let sizes = attribute("sizes", in: tag)?.lowercased() {
                if sizes == "any" {
                    score = 80
                } else {
                    let largest = sizes.split(separator: " ").compactMap { token -> Int? in
                        guard let x = token.split(separator: "x").first else { return nil }
                        return Int(x)
                    }.max() ?? 0
                    score = max(score, min(100, 40 + largest / 2))
                }
            }
            let decoded = href.replacingOccurrences(of: "&amp;", with: "&")
            if score > (best?.score ?? -1) { best = (score, decoded) }
        }
        return best?.href
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\(name)\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, options: [],
                                           range: NSRange(tag.startIndex..<tag.endIndex, in: tag)),
              let valueRange = Range(match.range(at: 1), in: tag) else { return nil }
        return String(tag[valueRange])
    }

    private func fileURL(for domain: String) -> URL {
        let digest = SHA256.hash(data: Data(domain.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".png"
        return directoryURL.appendingPathComponent(name, isDirectory: false)
    }

    private func readFromDisk(domain: String) -> NSImage? {
        let url = fileURL(for: domain)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= 2_000_000,
              let image = NSImage(contentsOf: url),
              image.size.width >= 8, image.size.height >= 8 else { return nil }
        return image
    }

    private func saveToDisk(_ image: NSImage, domain: String) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let url = fileURL(for: domain)
            try png.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: url.path)
        } catch {
            // 缓存失败不影响这次显示；下次还会重新拉。
        }
    }
}
