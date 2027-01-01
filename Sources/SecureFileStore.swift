import Darwin
import Foundation

/// 安全的本機檔案讀寫工具：
/// - 目錄強制 0700
/// - 拒絕 symlink（以 lstat + O_NOFOLLOW 防護）
/// - 建立暫存檔當下即為 0600，寫完再 atomic rename，消除先寫再 chmod 的空窗
/// - 讀取前檢查檔案大小上限
enum SecureFileStore {
    static let maxFileSize: UInt64 = 5 * 1024 * 1024 // 5 MB

    static func saturatingAdd(_ lhs: Int, _ rhs: Int, cap: Int = 1_000_000) -> Int {
        if rhs <= 0 { return max(0, min(cap, lhs)) }
        if lhs >= cap { return cap }
        let remaining = cap - lhs
        return rhs >= remaining ? cap : lhs + rhs
    }

    static func sanitizeOutput(_ text: String, maxLength: Int = 2_000) -> String {
        var result = ""
        result.reserveCapacity(min(text.count, maxLength))
        var scalarCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // 過濾 C0(0x00–0x1F)、DEL(0x7F)、C1(0x80–0x9F)、行段分隔(2028/2029)、全部 bidi 控制碼
            if v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F)
                || v == 0x061C || v == 0x200E || v == 0x200F
                || v == 0x2028 || v == 0x2029
                || (v >= 0x202A && v <= 0x202E) || (v >= 0x2066 && v <= 0x2069) {
                continue
            }
            if scalarCount >= maxLength { break }
            result.append(Character(scalar))
            scalarCount += 1
        }
        return result
    }

    static func ensurePrivateDirectory(_ dir: URL) -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                return false
            }
        }
        var st = stat()
        guard lstat(dir.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == getuid() else {
            return false
        }
        return chmod(dir.path, 0o700) == 0
    }

    static func readData(from url: URL, maxBytes: UInt64 = maxFileSize) -> Data? {
        let dir = url.deletingLastPathComponent()
        var dst = stat()
        guard lstat(dir.path, &dst) == 0, (dst.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }

        // 先以 O_NOFOLLOW | O_NONBLOCK 開檔再用 fstat 檢查，消除 lstat -> open TOCTOU 與 FIFO 阻塞
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid(),
              st.st_size >= 0 && UInt64(st.st_size) <= maxBytes else {
            return nil
        }

        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        return try? handle.read(upToCount: Int(maxBytes))
    }

    @discardableResult
    static func writeAtomically(_ data: Data, to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        guard ensurePrivateDirectory(dir) else { return false }

        // 若目標已存在，拒絕 symlink
        var targetStat = stat()
        if lstat(url.path, &targetStat) == 0 && (targetStat.st_mode & S_IFMT) != S_IFREG {
            return false
        }

        let tmpURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }

        let written: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let n = write(fd, base.advanced(by: offset), remaining)
                if n <= 0 { return false }
                offset += n
                remaining -= n
            }
            return true
        }
        close(fd)

        guard written else {
            unlink(tmpURL.path)
            return false
        }
        if rename(tmpURL.path, url.path) != 0 {
            unlink(tmpURL.path)
            return false
        }
        return true
    }

    static func removeFile(at url: URL) {
        let dir = url.deletingLastPathComponent()
        var dst = stat()
        guard lstat(dir.path, &dst) == 0, (dst.st_mode & S_IFMT) == S_IFDIR else { return }
        var st = stat()
        if lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
            unlink(url.path)
        }
    }

    static func removeStaleTempFiles(in dir: URL) {
        var dst = stat()
        guard lstat(dir.path, &dst) == 0, (dst.st_mode & S_IFMT) == S_IFDIR else { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names where name.hasPrefix(".") && name.contains(".tmp.") {
            removeFile(at: dir.appendingPathComponent(name))
        }
    }
}
