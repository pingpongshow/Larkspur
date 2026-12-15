import Foundation
import LarkspurLanguage
import InstallWork

// Fetches newer versions of the system and looks after their first start. docs/updates.md explains how.
//   larkspur-update check | install | automatic | started    started by systemd (image/session/update)
//   larkspur-update-look     Settings wants to know whether there is a newer one. Everybody may ask.
//   larkspur-update-change   Settings has a request, as JSON. For administrators.
signal(SIGPIPE, SIG_IGN)
// The app that shows what this says translates it (Trouble.translated).
Language.use("en")
umask(0o022)
setvbuf(stdout, nil, _IOLBF, 0)
let files = FileManager.default, isAsked = ProcessInfo.processInfo.environment["PKEXEC_UID"] != nil
func write(_ s: UpdateState, _ path: String) {
    try? files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    guard let d = try? JSONEncoder().encode(s), files.createFile(atPath: path + ".new", contents: d, attributes: [.posixPermissions: 0o644]) else { return }
    rename(path + ".new", path)
}
func keep(_ change: (inout UpdateState) -> Void) { var s = UpdateState.read() ?? UpdateState(); change(&s); write(s, UpdateState.path); unlink(UpdateState.working) }
func start(_ unit: String) throws { try Tool.run(["systemctl", "start", "--no-block", unit]) }
/// Where a person said that an update lies. Only for the next installation.
let chosen = "/run/larkspur/update-from"

func check(isAlone: Bool = true) -> UpdateList? {
    let updater = Updater()
    defer { updater.close() }
    do {
        let list = try updater.look(UpdateSettings.now.address), isNewer = UpdateList.isNewer(list.version, than: Updater.version)
        keep { s in
            (s.checked, s.problem) = (Date().timeIntervalSince1970, "")
            // What waits for the next start stays, unless there is something newer still.
            if s.kind == .ready, !UpdateList.isNewer(list.version, than: s.version) { return }
            (s.kind, s.version, s.notes, s.size) = isNewer ? (.available, list.version, list.notes, list.size) : (.current, "", "", 0)
        }
        return isNewer ? list : nil
    } catch {
        // By itself it says nothing: a computer is often without a network.
        if isAlone { keep { $0.problem = (error as? Trouble)?.message ?? "\(error)" } }
        return nil
    }
}
func install(from base: String, isAutomatic: Bool = false) {
    var state = UpdateState.read() ?? UpdateState()
    (state.kind, state.part, state.problem) = (.working, 0, "")
    write(state, UpdateState.working)
    let updater = Updater { part in state.part = part; write(state, UpdateState.working) }
    defer { updater.close() }
    do {
        let list = try updater.look(base)
        (state.version, state.notes, state.size) = (list.version, list.notes, list.size)
        // One that did not start is not tried again and again.
        if isAutomatic, list.version == state.returned { return keep { _ in } }
        write(state, UpdateState.working)
        try updater.install(list, from: base)
        keep { s in (s.kind, s.version, s.notes, s.size, s.problem, s.returned, s.other) = (.ready, list.version, list.notes, list.size, "", "", "") }
    } catch {
        let text = (error as? Trouble)?.message ?? "\(error)"
        fputs(text + "\n", stderr)
        keep { $0.problem = text; if $0.kind == .ready || $0.kind == .working { $0.kind = .current } }
    }
}

/// The desktop or the login screen is there, and stays.
func isUp() -> Bool {
    func running() -> Set<Int> {
        let wanted: Set = ["larkspur-shell", "Login", "Installer"]
        return Set(((try? files.contentsOfDirectory(atPath: "/proc")) ?? []).compactMap(Int.init).filter { id in
            guard let path = try? files.destinationOfSymbolicLink(atPath: "/proc/\(id)/exe") else { return false }
            return wanted.contains((path as NSString).lastPathComponent)
        })
    }
    for _ in 0..<60 {
        let some = running()
        sleep(some.isEmpty ? 3 : 15)
        if !some.isEmpty, !some.isDisjoint(with: running()) { return true }
    }
    return false
}

guard getuid() == 0 else { fputs("This needs the administrator’s rights.\n", stderr); exit(1) }
guard Updater.isPossible else { fputs("This Larkspur does not run from a drive that it was installed on.\n", stderr); exit(3) }
do {
    switch (CommandLine.arguments[0] as NSString).lastPathComponent {
    case "larkspur-update-look": try start("larkspur-update-check.service")
    case "larkspur-update-change":
        guard let d = try FileHandle.standardInput.read(upToCount: 100_000), let r = try? JSONDecoder().decode(UpdateRequest.self, from: d) else { throw Trouble(tr("The request could not be read.")) }
        switch r {
        case .install(let folder):
            try? files.removeItem(atPath: chosen)
            if let folder {
                guard folder.hasPrefix("/"), files.fileExists(atPath: folder) else { throw Trouble(tr("The folder is not there.")) }
                try files.createDirectory(atPath: "/run/larkspur", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
                guard files.createFile(atPath: chosen, contents: Data(folder.utf8), attributes: [.posixPermissions: 0o600]) else { throw Trouble(tr("There is no memory left.")) }
            }
            var s = UpdateState.read() ?? UpdateState()
            (s.kind, s.part, s.problem) = (.working, 0, "")
            write(s, UpdateState.working)
            try start("larkspur-update-install.service")
        case .settings(var new):
            // The address stays what it is. It is no question for a dialog.
            new.address = UpdateSettings.now.address
            try files.createDirectory(atPath: "/etc/larkspur", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try JSONEncoder().encode(new).write(to: URL(fileURLWithPath: "/etc/larkspur/updates.json"), options: .atomic)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: "/etc/larkspur/updates.json")
        case .goBack:
            let updater = Updater()
            defer { updater.close() }
            _ = try updater.goBack()
        case .recover:
            let updater = Updater()
            defer { updater.close() }
            try updater.recover()
        }
    default:
        guard !isAsked else { exit(2) }
        switch CommandLine.arguments.dropFirst().first {
        case "check": _ = check()
        case "install":
            let folder = files.contents(atPath: chosen).map { String(decoding: $0, as: UTF8.self) }
            try? files.removeItem(atPath: chosen)
            install(from: folder ?? UpdateSettings.now.address)
        case "automatic":
            let s = UpdateSettings.now
            guard s.checks, s.isSafe, !s.address.isEmpty else { break }
            if let new = check(isAlone: false), s.installs, UpdateState.read()?.kind == .available, UpdateState.read()?.returned != new.version { install(from: s.address, isAutomatic: true) }
        case "started":
            let updater = Updater()
            defer { updater.close() }
            unlink(UpdateState.working)
            var found = try updater.started(isGood: false)
            if found.isFirst {
                updater.close()
                guard isUp() else {
                    fputs("The desktop did not come up, so this start does not count.\n", stderr)
                    try Tool.run(["systemctl", "reboot"])
                    exit(1)
                }
                found = try updater.started(isGood: true)
                print("Larkspur \(Updater.version) works.")
            }
            keep { s in
                (s.returned, s.other) = (found.returned, found.other)
                if s.kind == .working { s.kind = .current }
                if s.kind == .ready, found.waiting.isEmpty { (s.kind, s.version, s.notes, s.size) = (.current, "", "", 0) }
                if s.kind == .available, !UpdateList.isNewer(s.version, than: Updater.version) { (s.kind, s.version, s.notes, s.size) = (.current, "", "", 0) }
            }
        default: fputs("larkspur-update check | install | automatic | started\n", stderr); exit(2)
        }
    }
} catch {
    fputs(((error as? Trouble)?.message ?? "\(error)") + "\n", stderr)
    exit(1)
}
