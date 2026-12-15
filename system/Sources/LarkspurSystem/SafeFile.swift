import CFiles
import Foundation
import LarkspurKit
import Glibc

/// Saving that loses nothing.
public enum SafeFile {
    /// All of a file that the kernel writes while it is read. Those come in pieces and say that they are empty,
    /// and Foundation stops after the first piece.
    public static func whole(_ path: String) -> String? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var out: [UInt8] = [], piece = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = read(file, &piece, piece.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            guard count > 0 else { return String(decoding: out, as: UTF8.self) }
            out += piece[..<count]
        }
    }
    public struct Problem: Error {
        public var title: String, message: String
        public init(title: String, message: String) { (self.title, self.message) = (title, message) }
    }

    /// Replaces a file in one step, so that nothing is lost if this goes wrong
    /// halfway. It keeps its rights, its owner, and the links that lead to it.
    public static func write(_ data: Data, to path: String) throws {
        // A link stays one; what it leads to changes.
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path, name = (path as NSString).lastPathComponent, folder = (path as NSString).deletingLastPathComponent
        func fail() -> Problem {
            let code = errno
            let why = switch code {
            case EACCES, EPERM: tr("You don’t have permission to change it.")
            case EROFS: tr("The disk can only be read.")
            case ENOSPC, EDQUOT: tr("The disk is full.")
            case ENOENT: tr("The folder “\((folder as NSString).lastPathComponent)” can’t be found.")
            default: String(cString: strerror(code)) + "."
            }
            return Problem(title: tr("“\(name)” can’t be saved."), message: why)
        }
        func put(_ fd: Int32) -> Bool {
            let done = data.withUnsafeBytes { bytes in
                var at = 0
                while at < bytes.count {
                    let n = Glibc.write(fd, bytes.baseAddress! + at, bytes.count - at)
                    if n < 0 { if errno == EINTR { continue }; return false }
                    at += n
                }
                return true
            }
            return done && fsync(fd) == 0
        }
        var old = stat()
        let exists = stat(path, &old) == 0
        if exists, access(path, W_OK) != 0 { throw fail() }
        let temporary = folder + "/.\(name.prefix(60)).\(UInt32.random(in: 0 ... .max))"
        // Another name for the same file, or another owner, would be lost by replacing it.
        if !exists || old.st_nlink == 1 && old.st_uid == getuid() {
            let fd = Glibc.open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
            if fd >= 0 {
                if exists { fchmod(fd, old.st_mode & 0o7777); _ = fchown(fd, uid_t.max, old.st_gid); cf_copy_attributes(path, fd) }
                let done = put(fd), problem = errno
                close(fd)
                if done, rename(temporary, path) == 0 { return }
                if done == false { errno = problem }
                let failure = fail()
                unlink(temporary)
                throw failure
            }
            // One may change a file in a folder where one may add none.
            if !exists { throw fail() }
        }
        let fd = Glibc.open(path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        guard fd >= 0 else { throw fail() }
        defer { close(fd) }
        if !put(fd) { throw fail() }
    }
}
