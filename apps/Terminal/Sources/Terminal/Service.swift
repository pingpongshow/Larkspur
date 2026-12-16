import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What was asked for, on the command line or by another app.
struct Request: Equatable {
    var inBackground = false, opensWindow = false
    var folders: [String] = []
    /// What to run instead of a shell.
    var command: [String] = []

    /// Reads the words after the program's name. Other terminals use `-e` too,
    /// so programs know it.
    init(_ words: [String]) {
        var rest = words[...]
        while let word = rest.popFirst() {
            switch word {
            case "--background": inBackground = true
            case "--new-window": opensWindow = true
            case "-e", "-x", "--": command = Array(rest); rest = []
            case "--folder", "--working-directory": if let folder = rest.popFirst() { folders.append(folder) }
            case let word where word.hasPrefix("--working-directory="): folders.append(String(word.dropFirst(20)))
            case let word where word.hasPrefix("-"): break
            default: folders.append(word)
            }
        }
        // A single word may be a whole line for a shell.
        if command.count == 1, command[0].contains(" "), !FileManager.default.fileExists(atPath: command[0]) { command = ["/bin/sh", "-c", command[0]] }
    }
}

/// Lets other programs open windows here, also this one started again.
enum Service {
    /// If it runs already, that one takes over and this one ends.
    static func start(_ request: Request) {
        let here = FileManager.default.currentDirectoryPath, token = ProcessInfo.processInfo.environment["XDG_ACTIVATION_TOKEN"], platform = FilesApp.platform(token)
        let folders = request.folders.map { $0.hasPrefix("file:") ? $0 : URL(fileURLWithPath: $0, relativeTo: URL(fileURLWithPath: here)).absoluteString }
        let (member, arguments): (String, [BusValue])
        if request.inBackground { (member, arguments) = ("ActivateAction", [.string("wait"), .array("v", []), platform]) }
        else if !request.command.isEmpty {
            let folder = folders.first.flatMap(local) ?? here
            (member, arguments) = ("ActivateAction", [.string("run"), .array("v", ([folder] + request.command).map { .variant(.string($0)) }), platform])
        } else if !folders.isEmpty { (member, arguments) = ("Open", [.array("s", folders.map { .string($0) }), platform]) } // never shown
        else { (member, arguments) = request.opensWindow ? ("ActivateAction", [.string("new-window"), .array("v", []), platform]) : ("Activate", [platform]) } // Names on the bus, never shown.
        // It also stays after its last window was closed.
        app.staysWithoutWindows = true
        Bus.session.call(TerminalApp.id, TerminalApp.path, FilesApp.standard, member, arguments, starts: false) { result in
            if case .success = result { return app.quit() }
            Bus.session.serve(TerminalApp.id, TerminalApp.path) { call in call.interface == FilesApp.standard && handle(call.member, call.arguments) ? [] : nil }
            if !request.inBackground { _ = handle(member, arguments) }
        }
    }

    private static func local(_ address: String) -> String? {
        guard let url = URL(string: address), url.isFileURL else { return nil }
        let path = url.standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    private static func handle(_ member: String, _ arguments: [BusValue]) -> Bool {
        let token = arguments.last?.dictionary["activation-token"]?.string
        func open(_ job: Job) { TerminalWindow.open(job).window.activate(token: token) }
        switch member {
        case "Activate":
            if let front = TerminalWindow.front ?? TerminalWindow.all.last { front.window.activate(token: token) } else { open(Job()) }
        case "Open":
            for path in (arguments.first?.items ?? []).compactMap({ $0.string.flatMap(local) }) {
                // For a file, the folder it is in.
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else {
                    Alert(tr("“\((path as NSString).lastPathComponent)” can’t be found."), style: .warning).show()
                    continue
                }
                open(Job(folder: isFolder.boolValue ? path : (path as NSString).deletingLastPathComponent))
            }
        case "ActivateAction":
            switch arguments.first?.string {
            case "new-window": open(Job(folder: TerminalWindow.nextFolder))
            case "run":
                let words = arguments.dropFirst().first?.items.compactMap(\.string) ?? []
                guard words.count > 1 else { return false }
                open(Job(command: Array(words.dropFirst()), folder: words[0]))
            case "wait": return true
            default: return false
            }
        default: return false
        }
        return true
    }
}
