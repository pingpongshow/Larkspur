import Foundation
import InstallWork
import LarkspurKit
import SnapshotWork
import LarkspurSystem

/// One file or folder as it was, next to how it is.
struct PastFile: Equatable {
    enum Since { case same, changed, deleted }
    var file: FileEntry, since: Since
    var note: String { switch since { case .same: ""; case .changed: tr("Changed since"); case .deleted: tr("Not there any more") } }
}
/// A moment that can be looked at: here, on the backup disk, or on both.
struct Moment: Equatable {
    var snapshot: Snapshot, root: String, isOnDisk: Bool, isHere: Bool
}

/// Reads snapshots as the user who sits here. Everybody only sees what is theirs.
enum Past {
    private static let given = ProcessInfo.processInfo.environment
    /// Tests have folders of their own.
    static let here = given["LARKSPUR_SNAPSHOTS"] ?? SnapshotPlace.here, disk = given["LARKSPUR_SNAPSHOTS_DISK"] ?? SnapshotPlace.backup
    static let base = given["LARKSPUR_SNAPSHOTS_BASE"] ?? "/home", home = given["LARKSPUR_SNAPSHOTS_BASE"].map { $0 + "/me" } ?? NSHomeDirectory()
    static var isPossible: Bool { FileManager.default.fileExists(atPath: here) || FileManager.default.fileExists(atPath: "/.snapshots") }

    static func moments() -> [Moment] {
        var out = Snapshot.all(in: here).map { Moment(snapshot: $0, root: here + "/" + $0.name, isOnDisk: false, isHere: true) }
        for s in Snapshot.all(in: disk) {
            if let i = out.firstIndex(where: { $0.snapshot == s }) { out[i].isOnDisk = true } else { out.append(Moment(snapshot: s, root: disk + "/" + s.name, isOnDisk: true, isHere: false)) }
        }
        return out.sorted { $0.snapshot.date > $1.snapshot.date }
    }
    /// `folder` is where it is now. Nil if it was not there at that time.
    static func place(of path: String, in moment: Moment) -> String? {
        guard path == base || path.hasPrefix(base + "/") else { return nil }
        return moment.root + path.dropFirst(base.count)
    }
    static func files(of folder: String, in moment: Moment, showsHidden: Bool) -> [PastFile]? {
        guard let place = place(of: folder, in: moment), let names = try? FileManager.default.contentsOfDirectory(atPath: place) else { return nil }
        return names.compactMap { name in
            guard let file = FileEntry(place + "/" + name), showsHidden || !file.isHidden else { return nil }
            return PastFile(file: file, since: since(file, now: folder + "/" + name))
        }.sorted { $0.file.title.localizedStandardCompare($1.file.title) == .orderedAscending }
    }
    /// Folders are only looked into when somebody opens them.
    private static func since(_ old: FileEntry, now path: String) -> PastFile.Since {
        guard let new = FileEntry(path) else { return .deleted }
        if old.isFolder != new.isFolder || old.isLink != new.isLink { return .changed }
        return old.isFolder || old.size == new.size && abs(old.modified - new.modified) < 1 ? .same : .changed
    }
    /// Where `path` was different: so that nobody has to open twenty snapshots that are all the same.
    static func versions(of path: String, in moments: [Moment]) -> [Moment] {
        var out: [Moment] = [], last: (Int64, Double)?
        for m in moments.reversed() {
            guard let place = place(of: path, in: m), let f = FileEntry(place) else { last = nil; continue }
            if let last, last == (f.size, f.modified) { continue }
            last = (f.size, f.modified)
            out.append(m)
        }
        return out.reversed()
    }
}

/// The part with the administrator's rights.
enum KeeperTool {
    private static let test = ProcessInfo.processInfo.environment["LARKSPUR_SNAPSHOTS_TOOL"]
    /// What it says is in English, as it has no language of its own: this says it in the one of the app.
    static func translated(_ message: String) -> String {
        for module in ["SnapshotWork", "larkspur_snapshots"] {
            let out = Language.translate(message: message, module: module)
            if out != message { return out }
        }
        return Trouble.translated(message)
    }
    static func ask(_ request: SnapshotRequest) -> String? {
        let name = request.isHarmless ? "larkspur-snapshots-ask" : "larkspur-snapshots-change"
        let words = test.map { [$0, name] } ?? ["/usr/bin/pkexec", "/usr/lib/larkspur/bin/" + name]
        let process = Process(), input = Pipe(), output = Pipe()
        (process.executableURL, process.arguments) = (URL(fileURLWithPath: words[0]), Array(words.dropFirst()))
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        do {
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request))
            try input.fileHandleForWriting.close()
        } catch { return tr("This computer has no program for it.") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // The user changed their mind about the password.
        if process.terminationStatus == 126 { return "" }
        guard let answer = try? JSONDecoder().decode(SnapshotAnswer.self, from: data) else { return tr("The system did not answer.") }
        return answer.trouble
    }
}
