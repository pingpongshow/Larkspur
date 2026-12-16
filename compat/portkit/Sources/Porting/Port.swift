import Foundation
import SwiftSyntax
import SwiftParser

/// Ports a folder of an AppKit app's Swift: every file rewritten into `output`, with
/// `PortRegistry.swift` beside them, and notes on what needs a hand.
public struct AppPort {
    public var sources: [URL]
    public var interfaceFiles: [URL]
    public var appKit: URL?
    public var module: String
    /// A library the app uses (a framework of its own, or one from Carthage or CocoaPods),
    /// ported on its own: its registry is a public function the app's calls first.
    public var isLibrary = false
    /// Libraries ported before this, by module name and source folder: read for their classes,
    /// and registered when the app starts.
    public var uses: [(module: String, sources: URL)] = []
    /// A framework's umbrella header that imports Cocoa makes AppKit visible in all its Swift
    /// files without an import; here each file gets one.
    public var importsAppKitImplicitly = false

    public init(sources: [URL], interfaceFiles: [URL], appKit: URL?, module: String) {
        (self.sources, self.interfaceFiles, self.appKit, self.module) = (sources, interfaceFiles, appKit, module)
    }

    public struct Result {
        public var files: [(name: String, text: String)]
        public var registry: String
        public var notes: [String]
    }

    /// Selectors and outlets that nibs and storyboards name.
    static func interfaceNames(_ text: String) -> Set<String> {
        var out: Set<String> = []
        let action = try! NSRegularExpression(pattern: #"<action selector="([^"]+)""#)
        let outlet = try! NSRegularExpression(pattern: #"<outlet property="([^"]+)""#)
        let range = NSRange(text.startIndex..., in: text)
        for m in action.matches(in: text, range: range) { out.insert((text as NSString).substring(with: m.range(at: 1))) }
        for m in outlet.matches(in: text, range: range) { out.insert("outlet:" + (text as NSString).substring(with: m.range(at: 1))) }
        return out
    }

    public func run() throws -> Result {
        let index = Index()
        if let appKit {
            for file in try FileManager.default.contentsOfDirectory(at: appKit, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
                index.add(source: try String(contentsOf: file, encoding: .utf8), fromApp: false)
            }
        }
        for use in uses {
            guard let walker = FileManager.default.enumerator(at: use.sources, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in walker where file.pathExtension == "swift" {
                index.add(source: try String(contentsOf: file, encoding: .utf8), fromApp: false)
            }
        }
        var texts: [(URL, String, SourceFileSyntax)] = []
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            texts.append((file, text, Parser.parse(source: text)))
            index.add(source: text, fromApp: true)
        }
        for file in interfaceFiles { index.nibSelectors.formUnion(AppPort.interfaceNames(try String(contentsOf: file, encoding: .utf8))) }
        for (_, _, tree) in texts {
            let finder = SelectorFinder(index)
            finder.walk(tree)
            index.codeSelectors.formUnion(finder.found)
        }
        let registry = Registry(index: index, module: module)

        var out: [(String, String)] = []
        var notes: [String] = []
        var mainType: String?
        var hasMainFile = false
        for (url, text, tree) in texts {
            let r = Rewriter(index: index, plan: registry, file: url.lastPathComponent, tree: tree)
            r.walk(tree)
            var result = text.applying(r.edits)
            if !r.defaults.isEmpty { result += "\n\n// Defaults for what were optional requirements, added by portkit.\n" + r.defaults.joined(separator: "\n\n") + "\n" }
            notes += r.notes
            // `@main` on a class: the registry gives it a `main` that registers first.
            let reparsed = Parser.parse(source: result)
            for stmt in reparsed.statements {
                if let c = stmt.item.as(ClassDeclSyntax.self), c.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "main" }) {
                    mainType = c.name.text
                }
            }
            if url.lastPathComponent == "main.swift", !isLibrary {
                hasMainFile = true
                result = "_portkitRegister()\n" + result
            }
            if importsAppKitImplicitly, !result.contains("import AppKit"), !result.contains("import Cocoa") { result = "import AppKit\n" + result }
            notes += AppPort.lint(result, file: url.lastPathComponent)
            out.append((url.lastPathComponent, result))
        }
        // Two files may share a name in different folders.
        var seen: [String: Int] = [:]
        out = out.map { name, text in
            let n = seen[name, default: 0]
            seen[name] = n + 1
            return (n == 0 ? name : (name as NSString).deletingPathExtension + "_\(n + 1).swift", text)
        }
        return Result(files: out, registry: registry.source(mainType: hasMainFile || isLibrary ? nil : mainType, library: isLibrary, uses: uses.map(\.module)), notes: notes)
    }

    /// What portkit cannot change and a port must look at.
    static func lint(_ text: String, file: String) -> [String] {
        var notes: [String] = []
        let checks: [(String, String)] = [
            (".observe(\\", "key-value observing is not on Linux; use a didSet or a notification"),
            ("addObserver(self, forKeyPath", "key-value observing is not on Linux"),
            ("NSKeyedArchiver", "NSKeyedArchiver on Linux only encodes Foundation's own classes"),
            ("bind(", "Cocoa bindings are not on Linux; set values in code"),
            ("NSAppleScript", "AppleScript is not on Linux"),
            ("SecKeychain", "the Keychain is not on Linux"),
            ("IOKit", "IOKit is not on Linux"),
            ("import Combine", "Combine is not on Linux; OpenCombine is a stand-in"),
            ("import SwiftUI", "SwiftUI is not on Linux"),
        ]
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            for (needle, why) in checks where line.contains(needle) && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                notes.append("\(file):\(i + 1): \(why)")
            }
        }
        return notes
    }
}
