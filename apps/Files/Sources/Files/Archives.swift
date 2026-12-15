import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Work that can be watched and stopped.
protocol Worker: AnyObject {
    var progress: FileWork.Progress { get }
    func stop()
}
extension FileWork: Worker {}

/// Packs files into one, or unpacks such a file. bsdtar does it, as it knows
/// all the usual kinds and lets nothing out of the folder that it unpacks into.
///
/// A password goes to it through its input, never among its words, where other
/// programs could read it. With no terminal it reads it from there; `setsid`
/// makes sure there is none. Archives are encrypted with AES-256.
final class ArchiveWork: Worker, @unchecked Sendable { // `lock` guards what both sides use.
    enum Task { case pack([String], to: String), unpack(String) }
    /// `needsPassword`: it is protected; `wasWrong` when one was given.
    enum Outcome { case made(String), failed(String), needsPassword(wasWrong: Bool), stopped }
    private let task: Task, password: String?, lock = NSLock()
    private var process: Process?, isStopped = false
    /// Grows while it works.
    private var growing: String

    static var program: String? { Launcher.find("bsdtar") }
    private static let endings = [".zip", ".tar", ".tgz", ".tbz", ".tbz2", ".txz", ".tzst", ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz4", ".7z", ".rar", ".cab", ".cpio", ".xar"]
    static func canUnpack(_ name: String) -> Bool { ending(of: name) != nil && program != nil }
    /// The longest one that fits, so that `a.tar.gz` becomes `a`.
    static func ending(of name: String) -> String? {
        let name = name.lowercased()
        return endings.filter { name.hasSuffix($0) && name.count > $0.count }.max { $0.count < $1.count }
    }

    init(_ task: Task, password: String? = nil) {
        (self.task, self.password) = (task, password?.isEmpty == false ? password : nil)
        let mark = ".larkspur-" + UUID().uuidString.prefix(8)
        switch task {
        case .pack(_, let to): growing = (to as NSString).deletingLastPathComponent + "/" + mark
        case .unpack(let file): growing = (file as NSString).deletingLastPathComponent + "/" + mark
        }
    }

    var progress: FileWork.Progress {
        var out = FileWork.Progress()
        out.isPreparing = false
        // How large it gets is not known before.
        out.current = tr("Working…")
        if case .pack = task, let size = FileEntry(growing)?.size, size > 0 { out.current = tr("\(FileSize.text(size)) so far") }
        return out
    }
    func stop() { lock.withLock { isStopped = true; process?.terminate() } }

    /// Not for the main thread.
    func run() -> Outcome {
        guard let program = Self.program else { return .failed(tr("“bsdtar” is not installed.")) }
        switch task {
        case .pack(let files, let to):
            var words = ["--format", "zip", "--no-xattrs", "--no-acls", "-c", "-f", growing, "-s", ",^\\./,,S"]
            if password != nil { words += ["--options", "zip:encryption=aes256"] }
            for file in files { words += ["-C", (file as NSString).deletingLastPathComponent, "./" + (file as NSString).lastPathComponent] }
            if let problem = call(program, words) { unlink(growing); return problem }
            let path = FileManager.default.fileExists(atPath: to) ? FileWork.free(to) : to
            guard rename(growing, path) == 0 else { let reason = Self.reason(); unlink(growing); return .failed(reason) }
            return .made(path)
        case .unpack(let file):
            guard mkdir(growing, 0o700) == 0 else { return .failed(Self.reason()) }
            func clear() { try? FileManager.default.removeItem(atPath: growing) }
            if let problem = call(program, ["-x", "-f", file, "-C", growing]) { clear(); return problem }
            // Notes of other systems that mean nothing here.
            try? FileManager.default.removeItem(atPath: growing + "/__MACOSX")
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: growing)) ?? []).filter { $0 != ".DS_Store" }
            guard !names.isEmpty else { clear(); return .failed(tr("There is nothing in it.")) }
            let folder = (file as NSString).deletingLastPathComponent, own = (file as NSString).lastPathComponent
            // One thing comes out as it is, several in a folder with the name of the archive.
            let from = names.count == 1 ? growing + "/" + names[0] : growing
            let wanted = folder + "/" + (names.count == 1 ? names[0] : String(own.dropLast(Self.ending(of: own)?.count ?? 0)))
            chmod(growing, 0o755)
            let path = FileManager.default.fileExists(atPath: wanted) ? FileWork.free(wanted) : wanted
            guard rename(from, path) == 0 else { let reason = Self.reason(); clear(); return .failed(reason) }
            if from != growing { clear() }
            return .made(path)
        }
    }
    private static func reason() -> String { errno == EACCES || errno == EPERM || errno == EROFS ? tr("You are not allowed to change this folder.") : String(cString: strerror(errno)) + "." }

    /// Returns what went wrong, if anything did.
    private func call(_ program: String, _ words: [String]) -> Outcome? {
        guard let setsid = Launcher.find("setsid") else { return .failed(tr("“setsid” is not installed.")) }
        let process = Process(), errors = Pipe(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: setsid)
        process.arguments = ["-w", program] + words
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
        (process.standardInput, process.standardOutput, process.standardError) = (input, FileHandle.nullDevice, errors)
        let hasStarted: Bool = lock.withLock {
            guard !isStopped, (try? process.run()) != nil else { return false }
            self.process = process
            return true
        }
        guard hasStarted else { return lock.withLock { isStopped } ? .stopped : .failed(tr("“bsdtar” could not be started.")) }
        // Asked for once, or not at all; with none it finds it empty and gives up.
        if let password { try? input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8)) }
        try? input.fileHandleForWriting.close()
        // It asks many times before it gives up, so this is read as it comes.
        var tail = Data()
        while let piece = try? errors.fileHandleForReading.read(upToCount: 65536), !piece.isEmpty { tail = (tail + piece).suffix(8192) }
        let text = String(decoding: tail, as: UTF8.self).replacingOccurrences(of: "Enter passphrase:", with: "")
        process.waitUntilExit()
        if lock.withLock({ isStopped }) { return .stopped }
        guard process.terminationStatus != 0 else { return nil }
        let words = text.lowercased()
        if words.contains("passphrase") || words.contains("decryption") { return .needsPassword(wasWrong: password != nil) }
        if words.contains("encrypt") { return .failed(tr("It is encrypted in a way that is not supported.")) }
        if words.contains("no space") { return .failed(tr("There is not enough room on the disk.")) }
        if words.contains("permission denied") { return .failed(tr("You are not allowed to read all of it, or to change this folder.")) }
        return .failed(tr("It is damaged, or not of a known kind."))
    }
}
