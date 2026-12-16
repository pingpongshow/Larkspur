import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One style of a typeface, such as "Bold".
struct Face: Equatable, Sendable {
    var family: String, style: String, name: String, path: String, index: Int, weight: Double, isSlanted: Bool, isFixed: Bool, languages: Set<String>
}
struct Family: Equatable, Sendable {
    var name: String, faces: [Face], isOff = false
    /// Put there by the user, who may take it away again.
    var isOwn: Bool { faces.allSatisfy { $0.path.hasPrefix(Library.folder + "/") } }
    /// The system writes with these.
    var isNeeded: Bool { Library.needed.contains(name) }
    var isFixed: Bool { faces.contains(where: \.isFixed) }
    /// The one that stands for all: upright and neither thin nor bold.
    var main: Face { faces.min { ($0.isSlanted ? 1 : 0, abs($0.weight - 80)) < ($1.isSlanted ? 1 : 0, abs($1.weight - 80)) }! }
    var languages: Set<String> { faces.reduce(into: []) { $0.formUnion($1.languages) } }
}

/// Languages with letters of their own, each known by one that fontconfig names.
enum Script: String, CaseIterable {
    case latin = "en", greek = "el", cyrillic = "ru", arabic = "ar", hebrew = "he", devanagari = "hi", bengali = "bn", tamil = "ta", thai = "th", georgian = "ka", armenian = "hy", chinese = "zh-cn", japanese = "ja", korean = "ko"
    var title: String {
        switch self {
        case .latin: tr("Latin", context: "script")
        case .greek: tr("Greek", context: "script")
        case .cyrillic: tr("Cyrillic", context: "script")
        case .arabic: tr("Arabic", context: "script")
        case .hebrew: tr("Hebrew", context: "script")
        case .devanagari: tr("Devanagari", context: "script")
        case .bengali: tr("Bengali", context: "script")
        case .tamil: tr("Tamil", context: "script")
        case .thai: tr("Thai", context: "script")
        case .georgian: tr("Georgian", context: "script")
        case .armenian: tr("Armenian", context: "script")
        case .chinese: tr("Chinese", context: "script")
        case .japanese: tr("Japanese", context: "script")
        case .korean: tr("Korean", context: "script")
        }
    }
    /// A sentence, and a letter or two that show the style.
    var sample: (sentence: String, letters: String) {
        switch self {
        case .latin: (tr("The quick brown fox jumps over the lazy dog", context: "sample"), "Ag")
        case .greek: ("Ξεσκεπάζω την ψυχοφθόρα βδελυγμία", "Αγ")
        case .cyrillic: ("Съешь же ещё этих мягких французских булок", "Аф")
        case .arabic: ("نص حكيم له سر قاطع وذو شأن عظيم", "أب")
        case .hebrew: ("דג סקרן שט בים מאוכזב ולפתע מצא חברה", "אב")
        case .devanagari: ("ऋषियों को सताने वाले दुष्ट राक्षसों के राजा", "अक")
        case .bengali: ("আমার সোনার বাংলা আমি তোমায় ভালোবাসি", "অক")
        case .tamil: ("யாதும் ஊரே யாவரும் கேளிர்", "அக")
        case .thai: ("เป็นมนุษย์สุดประเสริฐเลิศคุณค่า", "กข")
        case .georgian: ("ვეფხისტყაოსანი შოთა რუსთაველი", "აბ")
        case .armenian: ("Բել դղյակի ձախ ժամն օֆ ազգությանը", "Աբ")
        case .chinese: ("天地玄黄 宇宙洪荒 日月盈昃", "永字")
        case .japanese: ("いろはにほへと ちりぬるを", "あ永")
        case .korean: ("키스의 고유조건은 입술끼리 만나야 하고", "가한")
        }
    }
}

/// All typefaces of the computer, as fontconfig knows them, and which are off.
enum Library {
    /// Where those of the user are.
    static let folder = (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/fonts"
    private static let rules = (ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config") + "/fontconfig/conf.d/60-larkspur-off.conf"
    static let needed: Set = ["Inter", "JetBrains Mono", "Noto Sans", "Noto Serif", "Noto Color Emoji"]
    static let endings = ["ttf", "otf", "ttc", "otc"]

    static let fields = ["%{family[0]}", "%{style[0]}", "%{fullname[0]}", "%{file}", "%{index}", "%{variable}", "%{weight}", "%{slant}", "%{spacing}", "%{lang}"].joined(separator: "\t") + "\n"
    private static func ask(_ program: String, _ words: [String]) -> String {
        let process = Process(), output = Pipe(), empty = NSTemporaryDirectory() + "larkspur-no-rules"
        (process.executableURL, process.arguments, process.standardOutput, process.standardError) = (URL(fileURLWithPath: "/usr/bin/" + program), words, output, FileHandle.nullDevice)
        // Without the rules of the user, as those that are off are to be shown too.
        process.environment = ProcessInfo.processInfo.environment.merging(["XDG_CONFIG_HOME": empty, "LC_ALL": "C.UTF-8"]) { $1 }
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
    /// Takes a moment; not for the main thread.
    static func all() -> [Family] { families(read(ask("fc-list", ["--format", fields])), off: off()) }
    /// What is in a file that may not be installed.
    static func faces(in path: String) -> [Face] { read(ask("fc-scan", ["--format", fields, path])) }

    static func read(_ text: String) -> [Face] {
        var variable: [Face] = [], out: [Face] = []
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 10, !f[0].isEmpty, endings.contains((f[3] as NSString).pathExtension.lowercased()), let index = Int(f[4]) else { continue }
            // A range of weights instead of one is the variable font as a whole.
            let face = Face(family: f[0], style: f[1].isEmpty ? "Regular" : f[1], name: f[2].isEmpty ? f[0] : f[2], path: f[3], index: index, weight: Double(f[6]) ?? 80, isSlanted: (Double(f[7]) ?? 0) > 0, isFixed: (Int(f[8]) ?? 0) >= 100, languages: Set(f[9].split(separator: "|").map(String.init)))
            if f[5] == "True" { variable.append(face) } else { out.append(face) }
        }
        // Its named styles are what people choose.
        for var face in variable where !out.contains(where: { $0.path == face.path && $0.index & 0xFFFF == face.index & 0xFFFF }) { face.index &= 0xFFFF; out.append(face) }
        return out
    }
    static func families(_ faces: [Face], off: Set<String>) -> [Family] {
        var groups: [String: [Face]] = [:]
        for face in faces where !groups[face.family, default: []].contains(where: { $0.style == face.style && $0.weight == face.weight && $0.isSlanted == face.isSlanted }) { groups[face.family, default: []].append(face) }
        return groups.map { name, faces in Family(name: name, faces: faces.sorted { ($0.weight, $0.isSlanted ? 1 : 0, $0.style) < ($1.weight, $1.isSlanted ? 1 : 0, $1.style) }, isOff: off.contains(name)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Turning off

    static func off() -> Set<String> { ((try? String(contentsOfFile: rules, encoding: .utf8)).map(names)) ?? [] }
    static func rule(_ names: Set<String>) -> String {
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        return """
            <?xml version="1.0"?>
            <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
            <!-- Typefaces that were turned off in the app Fonts, which writes this file. -->
            <fontconfig>
              <selectfont>
            \(names.sorted().map { "    <rejectfont><pattern><patelt name=\"family\"><string>\(safe($0))</string></patelt></pattern></rejectfont>\n" }.joined())  </selectfont>
            </fontconfig>

            """
    }
    static func names(_ rule: String) -> Set<String> {
        Set(rule.components(separatedBy: "<string>").dropFirst().compactMap { $0.components(separatedBy: "</string>").first }
            .map { $0.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&") })
    }
    static func turn(_ family: String, off isOff: Bool) -> String? {
        var names = off()
        if isOff { if needed.contains(family) { return nil }; names.insert(family) } else { names.remove(family) }
        do {
            if names.isEmpty { try? FileManager.default.removeItem(atPath: rules); return nil }
            try FileManager.default.createDirectory(atPath: (rules as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try rule(names).write(toFile: rules, atomically: true, encoding: .utf8)
        } catch { return error.localizedDescription }
        return nil
    }

    // MARK: Installing

    enum Problem: Error, Equatable { case damaged, already(String), other(String) }
    /// Copies a file to the others; not for the main thread.
    static func install(_ path: String, into folder: String = folder, known: [Family]) -> Result<String, Problem> {
        guard endings.contains((path as NSString).pathExtension.lowercased()), FontFile(path) != nil, let face = faces(in: path).first else { return .failure(.damaged) }
        if let family = known.first(where: { $0.name == face.family }), family.faces.contains(where: { $0.style == face.style }) { return .failure(.already(face.name)) }
        do {
            let goal = folder + "/" + (path as NSString).lastPathComponent
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: path, toPath: FileManager.default.fileExists(atPath: goal) ? FileWork.free(goal) : goal)
        } catch { return .failure(.other(error.localizedDescription)) }
        return .success(face.family)
    }
}

/// The texts in the table "name" of a font.
struct FontNames {
    enum Item: Int { case copyright = 0, version = 5, postscript = 6, trademark = 7, maker = 8, designer = 9, about = 10, makerAddress = 11, license = 13, licenseAddress = 14 }
    private var texts: [Int: String] = [:]
    init(_ table: [UInt8]) {
        func number(_ at: Int) -> Int { at + 1 < table.count ? Int(table[at]) << 8 | Int(table[at + 1]) : 0 }
        let count = number(2), start = number(4)
        var ranks: [Int: Int] = [:]
        for i in 0..<count {
            let at = 6 + i * 12
            guard at + 12 <= table.count else { break }
            let platform = number(at), language = number(at + 4), item = number(at + 6), length = number(at + 8), from = start + number(at + 10)
            guard length > 0, from + length <= table.count else { continue }
            // English of Windows first, then any other, then that of the oldest platform (1).
            let rank = platform == 3 && language == 0x409 ? 3 : platform == 3 || platform == 0 ? 2 : language == 0 ? 1 : 0
            guard rank > ranks[item, default: 0] else { continue }
            let bytes = table[from..<(from + length)]
            let text = platform == 1 ? String(bytes: bytes, encoding: .macOSRoman) : String(bytes: bytes, encoding: .utf16BigEndian)
            if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { (texts[item], ranks[item]) = (text, rank) }
        }
    }
    subscript(_ item: Item) -> String? { texts[item.rawValue] }
}
