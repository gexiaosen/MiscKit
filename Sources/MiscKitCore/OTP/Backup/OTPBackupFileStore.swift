import Darwin
import Foundation

/// 备份文件的落盘层。只负责字节和文件系统安全属性，不碰加密。
///
/// 写路径固定为：同目录临时文件 → 写 0600 → fsync → rename 覆盖。
/// 这样崩溃时最多丢新文件，不会留下半截快照；当前文件被替换前，旧文件会先复制到
/// `last-good`，给误操作留一份回退。
public struct OTPBackupFileStore: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL = OTPBackupFileStore.defaultDirectory) {
        self.directoryURL = directoryURL
    }

    public static var defaultDirectory: URL {
        FeatureStorage.standard(for: .otp, legacyDirectoryName: "OTP").directory
            .appendingPathComponent("Backups", isDirectory: true)
    }

    public var snapshotURL: URL {
        directoryURL.appendingPathComponent("otp-snapshot.mkbak", isDirectory: false)
    }

    public var lastGoodURL: URL {
        directoryURL.appendingPathComponent("otp-snapshot.last-good.mkbak", isDirectory: false)
    }

    public func conflictURL(now: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: now)
        return directoryURL.appendingPathComponent("otp-snapshot.conflict-\(stamp).mkbak",
                                                  isDirectory: false)
    }

    /// 用户选择导出位置时的默认文件名。只带日期，不带设备名/账户名。
    public func exportFileName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "MiscKit-OTP-\(formatter.string(from: now)).mkbak"
    }

    // MARK: 读

    public func read(_ url: URL) throws -> Data {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { throw OTPBackupError.invalidEnvelope }
        guard let size = values?.fileSize, size > 0, size <= OTPBackupFormat.maxFileBytes else {
            throw OTPBackupError.fileTooLarge
        }
        do {
            return try Data(contentsOf: url, options: [.uncached])
        } catch {
            throw OTPBackupError.invalidEnvelope
        }
    }

    // MARK: 写

    public enum SnapshotWrite: Sendable, Equatable {
        case written(URL)
        case writtenWithConflictCopy(URL, conflict: URL)

        public var url: URL {
            switch self {
            case .written(let url): return url
            case .writtenWithConflictCopy(let url, _): return url
            }
        }

        public var conflict: URL? {
            switch self {
            case .written: return nil
            case .writtenWithConflictCopy(_, let conflict): return conflict
            }
        }
    }

    /// 写本地快照。`previousUnreadable` 为 true 时先给旧文件留冲突副本，再写新文件；
    /// 绝不在“旧文件打不开”时直接覆盖——那可能是更值钱的旧钥匙。
    public func writeSnapshot(_ data: Data, previousUnreadable: Bool,
                              now: Date = Date()) throws -> SnapshotWrite {
        try ensureDirectory()
        var conflict: URL?
        if FileManager.default.fileExists(atPath: snapshotURL.path) {
            if previousUnreadable {
                let copyURL = conflictURL(now: now)
                do {
                    try FileManager.default.copyItem(at: snapshotURL, to: copyURL)
                } catch {
                    throw OTPBackupError.writeFailed
                }
                conflict = copyURL
            } else {
                let old = try read(snapshotURL)
                try write(old, to: lastGoodURL)
            }
        }
        try write(data, to: snapshotURL)
        if let conflict {
            return .writtenWithConflictCopy(snapshotURL, conflict: conflict)
        }
        return .written(snapshotURL)
    }

    /// 写导出文件。目标位置由用户选择，父目录必须已存在。
    public func writeExport(_ data: Data, to url: URL) throws {
        try write(data, to: url)
    }

    public func ensureDirectory() throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { throw OTPBackupError.writeFailed }
        } else {
            do {
                try FileManager.default.createDirectory(at: directoryURL,
                                                        withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                throw OTPBackupError.writeFailed
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: directoryURL.path)
    }

    /// 原子写：临时文件 → 0600 → fsync → rename。调用方不需要自己处理临时文件。
    public func write(_ data: Data, to url: URL) throws {
        guard data.count <= OTPBackupFormat.maxFileBytes else { throw OTPBackupError.fileTooLarge }
        let parent = url.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw OTPBackupError.writeFailed
        }

        let temp = parent.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            guard FileManager.default.createFile(atPath: temp.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw OTPBackupError.writeFailed
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                  ofItemAtPath: temp.path)
            let handle = try FileHandle(forWritingTo: temp)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()

            // rename 在同一目录内是原子的；目标已存在时直接替换。
            let result = temp.path.withCString { oldPath in
                url.path.withCString { newPath in
                    rename(oldPath, newPath)
                }
            }
            guard result == 0 else { throw OTPBackupError.writeFailed }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                   ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if error is OTPBackupError { throw error }
            throw OTPBackupError.writeFailed
        }
    }
}
