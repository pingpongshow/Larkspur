import CWayland
import Foundation
@_spi(Shell) import LarkspurKit

/// Starts programs as apps of their own, which go on when the shell ends.
public enum Launcher {
    /// What opens in another way than by starting a program, by its name.
    @_spi(Shell) nonisolated(unsafe) public static var special: [String: () -> Void] = [:]
    public struct Failure: Error { public var message: String }

    /// Starts an app, for one of its actions if given. `ended` runs when the
    /// process it was started with is gone, which may be at once for an app that
    /// passes the request on to another process.
    public static func open(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil, files: [String] = [],
                     started: @escaping (Result<pid_t, Failure>) -> Void = { _ in }, ended: @escaping () -> Void = {}) {
        if let special = special[entry.id] { special(); started(.success(0)); return ended() }
        if let stranger = KnownApps.stranger(entry), !KnownApps.store.settings.trusted.contains(stranger) {
            return ask(about: entry) { isWanted in
                guard isWanted else { started(.success(0)); return ended() }
                KnownApps.trust(stranger, entry)
                open(entry, action: action, files: files, started: started, ended: ended)
            }
        }
        guard var words = entry.arguments(action?.command, files: files) else {
            return started(.failure(Failure(message: tr("Its description is damaged."))))
        }
        if entry.needsTerminal {
            guard let terminal = TerminalApp.program ?? ["x-terminal-emulator", "xterm", "foot"].lazy.compactMap(find).first else {
                return started(.failure(Failure(message: tr("It needs a terminal, and none is installed."))))
            }
            words = [terminal, "-e"] + words
        }
        Application.shared.activationToken(for: entry.id) { token in
            var extra: [String: String] = [:]
            if let token { (extra["XDG_ACTIVATION_TOKEN"], extra["DESKTOP_STARTUP_ID"]) = (token, token) }
            started(run(words, in: entry.folder, extra, ended: ended))
        }
    }

    /// Before an app runs for the first time that neither the system nor a store vouches for.
    /// Its signature is checked first: who made it, and that nothing was changed since.
    private static func ask(about entry: DesktopEntry, _ answered: @escaping (Bool) -> Void) {
        let file = (entry.bundle.isEmpty ? entry.path : entry.bundle) as NSString
        let place = tr("It is “\(file.lastPathComponent)” in “\(FileEntry.place(file.deletingLastPathComponent))”.")
        let id = entry.bundle.isEmpty ? "" : AppBundle(entry.bundle)?.id ?? ""
        Application.shared.loop.inBackground({ entry.bundle.isEmpty ? AppSeal.unsigned : AppSeal.check(entry.bundle, id: id) }) { seal in
            switch seal {
            case .signed(let developer):
                Alert(tr("“\(entry.name)” is an app from “\(developer)”. Are you sure you want to open it?"),
                      message: tr("You open it for the first time. Larkspur checked that it comes from this developer and was not changed since. \(place)"))
                    .button(tr("Cancel"), role: .cancel) { answered(false) }
                    .button(tr("Open")) { answered(true) }.show()
            case .unsigned:
                Alert(tr("Are you sure you want to open “\(entry.name)”?"),
                      message: tr("You open this app for the first time, and Larkspur can’t tell who made it. \(place) Apps can read and change all your files, so open it only if you trust where you got it."), style: .warning)
                    .button(tr("Cancel"), role: .cancel) { answered(false) }
                    .button(tr("Open")) { answered(true) }.show()
            case .broken(let reason):
                // It may have been changed by someone who wants it to do harm.
                Alert(tr("“\(entry.name)” can’t be opened."), message: tr("\(reason) \(place) Move it to the Trash, and get it again from its developer."), style: .warning)
                    .button(tr("OK"), role: .cancel) { answered(false) }.show()
            }
        }
    }

    /// Opens files with the app for their kind.
    public static func openFiles(_ files: [String]) {
        FileApps.open(files) { Alert($0, message: $1, style: .warning).show() }
    }

    public static func find(_ program: String) -> String? {
        if program.contains("/") { return access(program, X_OK) == 0 ? program : nil }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin"
        return path.split(separator: ":").lazy.map { "\($0)/\(program)" }.first { access($0, X_OK) == 0 }
    }

    @discardableResult
    public static func run(_ words: [String], in folder: String = "", _ extra: [String: String] = [:], ended: @escaping () -> Void = {}) -> Result<pid_t, Failure> {
        guard let program = find(words[0]) else { return .failure(Failure(message: tr("“\(words[0])” is not installed."))) }
        var attributes = posix_spawnattr_t(), actions = posix_spawn_file_actions_t()
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawnattr_destroy(&attributes); posix_spawn_file_actions_destroy(&actions) }
        // We ignore writes to closed pipes; other programs expect to end then.
        var signals = sigset_t()
        sigemptyset(&signals)
        sigaddset(&signals, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        // Nothing is held back either, whoever started us.
        sigemptyset(&signals)
        posix_spawnattr_setsigmask(&attributes, &signals)
        let newSession: Int16 = 0x80 // POSIX_SPAWN_SETSID
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK) | newSession)
        var isFolder: ObjCBool = false
        let exists = !folder.isEmpty && FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue
        posix_spawn_file_actions_addchdir_np(&actions, exists ? folder : NSHomeDirectory())
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)

        let environment = ProcessInfo.processInfo.environment
            .filter { $0.key != "LARKSPUR_SHELL" && $0.key != "XDG_ACTIVATION_TOKEN" && $0.key != "DESKTOP_STARTUP_ID" }
            .merging(extra) { $1 }
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        var variables: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in arguments + variables { free(p) } }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, program, &actions, &attributes, &arguments, &variables)
        guard result == 0 else { return .failure(Failure(message: String(cString: strerror(result)))) }
        // Becomes readable when the process ends. It must be collected then.
        let watch = cwl_process_watch(pid)
        if watch >= 0 {
            let loop = Application.shared.loop
            loop.whenReadable(watch) {
                loop.stopReading(watch)
                close(watch)
                var status: Int32 = 0
                waitpid(pid, &status, WNOHANG)
                ended()
            }
        }
        return .success(pid)
    }
}
