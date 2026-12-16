import Foundation
import InstallWork
import LarkspurLanguage
import SnapshotWork

// Keeps how the home folders were. docs/snapshots.md explains how.
//   larkspur-snapshots hourly      started by systemd, and when a backup disk is plugged in
//   larkspur-snapshots-ask         the app wants one now, or opens the backup disk. Everybody may.
//   larkspur-snapshots-change      the app changes what is kept, and where. For administrators.
signal(SIGPIPE, SIG_IGN)
umask(0o022)
// It answers in English; the app translates what it says.
Language.use("en")
func answer(_ trouble: String?) -> Never {
    if let d = try? JSONEncoder().encode(SnapshotAnswer(trouble)) { print(String(decoding: d, as: UTF8.self)) }
    exit(trouble == nil ? 0 : 1)
}
guard getuid() == 0 else { answer(tr("This needs the administrator’s rights.")) }
let name = (CommandLine.arguments[0] as NSString).lastPathComponent
do {
    if name == "larkspur-snapshots" {
        guard ProcessInfo.processInfo.environment["PKEXEC_UID"] == nil, CommandLine.arguments.dropFirst().first == "hourly" else { exit(2) }
        try Keeper().run()
        exit(0)
    }
    guard let d = try FileHandle.standardInput.read(upToCount: 100_000), let request = try? JSONDecoder().decode(SnapshotRequest.self, from: d) else { answer(tr("The request could not be read.")) }
    guard request.isHarmless || name == "larkspur-snapshots-change" else { answer(tr("Only an administrator can change that.")) }
    try Keeper().answer(request)
    answer(nil)
} catch {
    let text = (error as? Trouble)?.message ?? error.localizedDescription
    fputs(text + "\n", stderr)
    if name == "larkspur-snapshots" { exit(1) }
    answer(text)
}
