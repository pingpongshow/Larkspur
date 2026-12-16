import Foundation
import LarkspurKit

/// An app that is one folder, `Name.app`, which can be put anywhere and thrown
/// away again. It is laid out as app bundles are elsewhere; `docs/app-bundles.md` tells
/// what is in it.
public struct AppBundle: Equatable, Sendable {
    /// Documents that it opens.
    public struct Documents: Equatable, Sendable {
        public var name = "", endings: [String] = [], kinds: [String] = []
    }
    public enum Problem: Error, Equatable, Sendable { case forDarwin, otherProcessor, noProgram }

    public private(set) var path: String
    public private(set) var id = "", name = "", version = "", copyright = "", category = ""
    /// What its windows are known by.
    public private(set) var executable = ""
    /// The program for this computer, or why there is none.
    public private(set) var program: Result<String, Problem> = .failure(.noProgram)
    /// An app for Darwin on x86-64, which Darling runs: `program` starts it, and this is the Darwin program in it.
    public private(set) var darwinProgram: String?
    /// What opens Darwin apps, where Darling is installed: only on PCs, as Darling runs x86-64 programs.
    public static var darwinOpener: String? {
        guard processor == "x86_64", access("/usr/bin/darling", X_OK) == 0 else { return nil }
        let opener = "/usr/lib/larkspur/bin/darling-open"
        return access(opener, X_OK) == 0 ? opener : nil
    }
    /// The path of a picture.
    public private(set) var icon = ""
    public private(set) var documents: [Documents] = [], schemes: [String] = [], keywords: [String] = []
    public private(set) var needsTerminal = false

    #if arch(arm64)
    public static let processor = "aarch64"
    #else
    public static let processor = "x86_64"
    #endif

    /// Whether a folder is an app. Quick, as it is asked for every folder that is shown.
    public static func isBundle(_ path: String) -> Bool { path.hasSuffix(".app") && access(path + "/Contents/Info.plist", F_OK) == 0 }

    /// Nil if it is no app, or its description cannot be read.
    public init?(_ path: String) {
        guard Self.isBundle(path), let size = (try? FileManager.default.attributesOfItem(atPath: path + "/Contents/Info.plist"))?[.size] as? Int, size < 4_000_000,
              let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        self.path = path
        /// From a stranger, so nothing but one line of text, and not too long.
        func text(_ key: String, in values: [String: Any]) -> String { (values[key] as? String).map(Self.line) ?? "" }
        func list(_ key: String, in values: [String: Any]) -> [String] { ((values[key] as? [Any]) ?? []).prefix(200).compactMap { ($0 as? String).map(Self.line) }.filter { !$0.isEmpty } }

        let file = String((path as NSString).lastPathComponent.dropLast(4))
        name = [text("CFBundleDisplayName", in: info), text("CFBundleName", in: info), file].first { !$0.isEmpty } ?? file
        // Its own name in the user's language, where it has one.
        for language in DesktopEntry.languages where !language.isEmpty {
            guard let data = FileManager.default.contents(atPath: "\(path)/Contents/Resources/\(language).lproj/InfoPlist.strings"),
                  let strings = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { continue }
            if let own = [text("CFBundleDisplayName", in: strings), text("CFBundleName", in: strings)].first(where: { !$0.isEmpty }) { name = own; break }
        }
        version = text("CFBundleShortVersionString", in: info)
        if version.isEmpty { version = text("CFBundleVersion", in: info) }
        copyright = text("NSHumanReadableCopyright", in: info)
        category = text("LSApplicationCategoryType", in: info).replacingOccurrences(of: "public.app-category.", with: "")
        needsTerminal = info["LarkspurNeedsTerminal"] as? Bool ?? false
        keywords = list("LarkspurKeywords", in: info)

        // Both become names of files.
        let allowed = { (c: Character) in c.isASCII && (c.isLetter || c.isNumber || "._-".contains(c)) }
        let wanted = text("CFBundleIdentifier", in: info)
        id = !wanted.isEmpty && wanted.allSatisfy(allowed) && !wanted.hasPrefix(".") && wanted.count < 200 ? wanted : "app." + String(file.map { allowed($0) ? $0 : "-" })
        executable = text("CFBundleExecutable", in: info)
        if executable.isEmpty { executable = file }
        if !executable.contains("/"), executable != "..", executable != "." {
            let places = ["Linux-" + Self.processor, "Linux"].map { "\(path)/Contents/\($0)/\(executable)" }
            if let found = places.first(where: { access($0, X_OK) == 0 }) { program = .success(found) } else {
                let inside = (try? FileManager.default.contentsOfDirectory(atPath: path + "/Contents")) ?? []
                let darwin = "\(path)/Contents/MacOS/\(executable)"
                if !inside.contains(where: { $0.hasPrefix("Linux-") }), access(darwin, X_OK) == 0, let opener = Self.darwinOpener {
                    (program, darwinProgram) = (.success(opener), darwin)
                } else {
                    program = .failure(inside.contains { $0.hasPrefix("Linux-") } ? .otherProcessor : inside.contains("MacOS") ? .forDarwin : .noProgram)
                }
            }
        }

        let resources = path + "/Contents/Resources/", wantedIcon = text("CFBundleIconFile", in: info)
        if !wantedIcon.contains("/") {
            let names = (wantedIcon.isEmpty ? [] : [wantedIcon, wantedIcon + ".svg", wantedIcon + ".png"]) + ["Icon.svg", "Icon.png"]
            icon = names.lazy.filter { [".svg", ".png"].contains(where: $0.hasSuffix) }.map { resources + $0 }.first { access($0, R_OK) == 0 } ?? ""
        }
        documents = ((info["CFBundleDocumentTypes"] as? [Any]) ?? []).prefix(100).compactMap { $0 as? [String: Any] }.map { values in
            Documents(name: text("CFBundleTypeName", in: values),
                      endings: list("CFBundleTypeExtensions", in: values).map { $0.lowercased() }.filter { $0.count < 32 && $0.allSatisfy { $0.isLetter || $0.isNumber || "._-+".contains($0) } },
                      kinds: list("CFBundleTypeMIMETypes", in: values).filter(Self.isKind))
        }
        schemes = ((info["CFBundleURLTypes"] as? [Any]) ?? []).prefix(100).compactMap { $0 as? [String: Any] }.flatMap { list("CFBundleURLSchemes", in: $0) }
            .map { $0.lowercased() }.filter { $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) } }
    }
    private static func line(_ text: String) -> String {
        // Without line ends, and without signs that turn what follows around, which can hide what a name really is.
        let kept = text.prefix(300).unicodeScalars.map { c -> Unicode.Scalar in
            [.control, .lineSeparator, .paragraphSeparator].contains(c.properties.generalCategory) || (0x202A...0x202E).contains(c.value) || (0x2066...0x2069).contains(c.value) ? " " : c
        }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
    }
    private static func isKind(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-_".contains($0)) } }
    }

    /// The kind that a file has that only this app knows.
    func kind(ofEnding ending: String) -> String {
        "application/x-" + (id + "-" + ending).lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
    }
    /// Every kind that it opens. `known` finds the one that a file name stands for.
    func kinds(_ known: (String) -> String?) -> [String] {
        var out: [String] = []
        for documents in documents {
            for kind in documents.kinds + documents.endings.map({ ending in known("a." + ending) ?? documents.kinds.first ?? kind(ofEnding: ending) }) where !out.contains(kind) { out.append(kind) }
        }
        return out + schemes.map { "x-scheme-handler/" + $0 }
    }

    /// It in the form that all Linux desktops read.
    func desktopFile(_ known: (String) -> String?) -> String {
        func escaped(_ text: String) -> String { text.replacingOccurrences(of: "\\", with: "\\\\") }
        let program = (try? program.get()) ?? "", opens = kinds(known)
        // First the quotes of a command, then those of a line in such a file.
        let quoted = program.reduce(into: "") { if "\"`$\\".contains($1) { $0.append("\\") }; $0.append($1 == "%" ? "%%" : String($1)) }
        // A Darwin app is opened by what runs it, with the app.
        func argument(_ text: String) -> String { " \"" + escaped(text.reduce(into: "") { if "\"`$\\".contains($1) { $0.append("\\") }; $0.append($1 == "%" ? "%%" : String($1)) }) + "\"" }
        let bundle = darwinProgram == nil ? "" : " --executable" + argument(executable) + argument(path)
        var lines = ["[Desktop Entry]", "Type=Application", "Name=" + escaped(name), "Exec=\"\(escaped(quoted))\"" + bundle + (opens.isEmpty ? "" : schemes.isEmpty ? " %F" : " %U"),
                     "StartupWMClass=" + escaped(executable), "X-Larkspur-Bundle=" + escaped(path)]
        if !icon.isEmpty { lines.append("Icon=" + escaped(icon)) }
        if !keywords.isEmpty { lines.append("Keywords=" + keywords.map { escaped($0.replacingOccurrences(of: ";", with: " ")) }.joined(separator: ";") + ";") }
        if !opens.isEmpty { lines.append("MimeType=" + opens.joined(separator: ";") + ";") }
        if needsTerminal { lines.append("Terminal=true") }
        if program.isEmpty { lines.append("NoDisplay=true") }
        return lines.joined(separator: "\n") + "\n"
    }
    /// As everything that starts apps takes them.
    public var entry: DesktopEntry? { DesktopEntry.parse(desktopFile { _ in nil }, id: id) }

    /// Whether a program in it runs.
    public static func isRunning(_ path: String) -> Bool {
        let inside = URL(fileURLWithPath: path).resolvingSymlinksInPath().path + "/"
        return ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).contains { pid in
            pid.first?.isNumber == true && ((try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe")) ?? "").hasPrefix(inside)
        }
    }

    /// Why it cannot be opened, in words.
    public var trouble: String? {
        guard case .failure(let problem) = program else { return nil }
        return switch problem {
        case .forDarwin: Self.processor == "x86_64"
            ? tr("It was made for another system. Apps of this kind open with Darling, which is not installed. Some work with it; most don’t yet.")
            : tr("It was made for another system. Darling, which opens some of those, runs only on PCs with Intel or AMD processors.")
        case .otherProcessor: tr("It was made for another kind of processor.")
        case .noProgram: tr("It is damaged or incomplete.")
        }
    }
    /// Changes when the program does, but not when the app is moved. Nobody who
    /// makes an app can choose it, as with a date that comes with a download.
    var fingerprint: String? {
        var info = stat()
        // Of a Darwin app, its own program: what opens it is the same for all.
        guard case .success(let opener) = program, stat(darwinProgram ?? opener, &info) == 0 else { return nil }
        return "\(id) \(info.st_ino) \(info.st_size) \(info.st_ctim.tv_sec).\(info.st_ctim.tv_nsec)"
    }
}
