import Foundation
import Porting

// portkit SOURCE-FOLDER OUTPUT-FOLDER [--module NAME] [--appkit APPKIT-SOURCES] [--exclude PATH]...
//         [--library] [--uses MODULE=PORTED-FOLDER]...
// Rewrites every .swift file under SOURCE-FOLDER into OUTPUT-FOLDER, adds PortRegistry.swift,
// and copies .xib and .storyboard files to OUTPUT-FOLDER/Resources. Notes go to standard error.

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
var excluded: [String] = []
while let e = option("--exclude") { excluded.append(e) }
let module = option("--module")
// --library: the folder is a library the app uses. --uses MODULE=FOLDER: one ported before.
let isLibrary = args.contains("--library"); args.removeAll { $0 == "--library" }
var uses: [(module: String, sources: URL)] = []
while let u = option("--uses"), let eq = u.firstIndex(of: "=") { uses.append((String(u[..<eq]), URL(fileURLWithPath: String(u[u.index(after: eq)...])))) }
let appKitPath = option("--appkit") ?? {
    // Beside portkit in the repository.
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    var dir = exe.deletingLastPathComponent()
    for _ in 0..<6 {
        let candidate = dir.appendingPathComponent("AppKit/Sources/AppKit")
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate.path }
        dir = dir.deletingLastPathComponent()
    }
    return nil
}()
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage: portkit SOURCE-FOLDER OUTPUT-FOLDER [--module NAME] [--appkit DIR] [--exclude PATH]... [--library] [--uses MODULE=DIR]...\n".utf8))
    exit(2)
}
let source = URL(fileURLWithPath: args[0]).standardizedFileURL, output = URL(fileURLWithPath: args[1])
let fm = FileManager.default
var swift: [URL] = [], interface: [URL] = []
if let walker = fm.enumerator(at: source, includingPropertiesForKeys: nil) {
    for case let url as URL in walker {
        let rel = String(url.standardizedFileURL.path.dropFirst(source.path.count + 1))
        if excluded.contains(where: { rel.hasPrefix($0) }) { walker.skipDescendants(); continue }
        switch url.pathExtension {
        case "swift" where !rel.contains("Tests/") && !rel.hasSuffix("Package.swift"): swift.append(url)
        case "xib", "storyboard": interface.append(url)
        default: break
        }
    }
}
var port = AppPort(sources: swift.sorted { $0.path < $1.path }, interfaceFiles: interface,
                appKit: appKitPath.map { URL(fileURLWithPath: $0) }, module: module ?? source.lastPathComponent)
port.isLibrary = isLibrary
// A framework's umbrella header (Module.h) importing Cocoa or AppKit.
if let headers = fm.enumerator(at: source, includingPropertiesForKeys: nil) {
    for case let h as URL in headers where h.pathExtension == "h" {
        let text = (try? String(contentsOf: h, encoding: .utf8)) ?? ""
        if text.contains("<Cocoa/Cocoa.h>") || text.contains("<AppKit/AppKit.h>") || text.contains("@import Cocoa") || text.contains("@import AppKit") { port.importsAppKitImplicitly = true }
    }
}
port.uses = uses
do {
    let result = try port.run()
    try fm.createDirectory(at: output, withIntermediateDirectories: true)
    for (name, text) in result.files { try text.write(to: output.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    try result.registry.write(to: output.appendingPathComponent("PortRegistry.swift"), atomically: true, encoding: .utf8)
    let resources = output.appendingPathComponent("Resources")
    for file in interface {
        // Keep Base.lproj and the like, where the bundle looks.
        let parent = file.deletingLastPathComponent().lastPathComponent
        let dest = parent.hasSuffix(".lproj") ? resources.appendingPathComponent(parent) : resources
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let to = dest.appendingPathComponent(file.lastPathComponent)
        try? fm.removeItem(at: to)
        try fm.copyItem(at: file, to: to)
    }
    for note in result.notes { FileHandle.standardError.write(Data("note: \(note)\n".utf8)) }
    print("portkit: \(result.files.count) files, \(interface.count) interface files")
} catch {
    FileHandle.standardError.write(Data("portkit: \(error)\n".utf8))
    exit(1)
}
