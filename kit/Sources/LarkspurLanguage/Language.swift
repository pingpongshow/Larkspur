import Foundation

// Translations. Text that people see is written in English in the source and marked
// with `tr`; the English is the key into one catalog per language and per module, in
// /usr/share/larkspur/languages/<language>/<Module>.json. See docs/languages.md.
//
//     tr("Cancel")
//     tr("Move “\(name)” to the Trash?")             key: "Move “{0}” to the Trash?"
//     tr("\(n) files", one: "\(n) file", count: n)    key: "{0} files", with plural forms
//     tr("Open", context: "state")                    key: "[state] Open"
//
// What is interpolated becomes {0}, {1}… in the order of the English, so that a
// translation can put the values in another order.

/// English text to be translated, with the values put into it.
public struct LocalText: ExpressibleByStringInterpolation, Sendable {
    /// The English with {0}, {1}… for the values, and braces doubled.
    public let key: String
    public let values: [String]

    public init(stringLiteral value: String) { key = Self.escape(value); values = [] }
    public init(stringInterpolation: Interpolation) { key = stringInterpolation.key; values = stringInterpolation.values }

    static func escape(_ text: String) -> String {
        guard text.contains(where: { $0 == "{" || $0 == "}" }) else { return text }
        return text.replacingOccurrences(of: "{", with: "{{").replacingOccurrences(of: "}", with: "}}")
    }

    public struct Interpolation: StringInterpolationProtocol, Sendable {
        var key = "", values: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + 3 * interpolationCount) }
        public mutating func appendLiteral(_ literal: String) { key += LocalText.escape(literal) }
        public mutating func appendInterpolation<T>(_ value: T) { add(String(describing: value)) }
        public mutating func appendInterpolation(_ value: String) { add(value) }
        private mutating func add(_ value: String) { key += "{\(values.count)}"; values.append(value) }
    }
}

/// The translation of `text` into the language of the app.
public func tr(_ text: LocalText, context: String? = nil, file: StaticString = #fileID) -> String {
    Language.translate(text, context: context, module: Language.module(of: file))
}

/// The translation of `other`, or of the form that the language uses for `count`.
/// English has two forms, `one` for 1 and `other` for the rest; other languages may have more.
public func tr(_ other: LocalText, one: LocalText, count: Int, context: String? = nil, file: StaticString = #fileID) -> String {
    Language.translate(other, one: one, count: count, context: context, module: Language.module(of: file))
}

public enum Language {
    /// The languages that Larkspur is translated into. English is the source.
    public static let supported = ["en", "de", "fr", "es"]

    /// The language that text appears in, such as "de".
    public static var code: String { lock.withLock { chosen } }

    /// Changes the language for text from now on, as the installer does when somebody
    /// chooses one. Takes a code or a locale such as "fr_CA.UTF-8".
    public static func use(_ language: String) {
        let code = self.code(for: language) ?? "en"
        lock.withLock { chosen = code }
    }

    /// The supported language that a locale such as "de_AT.UTF-8" or "es" asks for.
    public static func code(for locale: String) -> String? {
        let plain = locale.prefix { $0 != "_" && $0 != "-" && $0 != "." && $0 != "@" }.lowercased()
        if plain == "c" || plain == "posix" { return "en" }
        return supported.contains(plain) ? plain : nil
    }

    /// The locale for dates, times and numbers: the language in use, with the region of the
    /// environment (LC_ALL, LC_TIME or LANG, as "de_AT.UTF-8" gives AT). Foundation on Linux reads
    /// neither, so `Locale.current` is always "en_001"; that stays only for English without a region.
    public static var locale: Locale { locale(language: code) }
    static func locale(language: String, _ environment: [String: String] = ProcessInfo.processInfo.environment) -> Locale {
        let raw = ["LC_ALL", "LC_TIME", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        let name = raw.prefix { $0 != "." && $0 != "@" }
        let region = name.split(separator: "_").dropFirst().first.map(String.init).flatMap { $0.count == 2 || $0.count == 3 ? $0 : nil }
        if region == nil && language == "en" { return .current }
        return Locale(identifier: language + (region.map { "_" + $0.uppercased() } ?? ""))
    }

    /// From the environment, as gettext does: LANGUAGE first, unless the locale is C, then
    /// LC_ALL, LC_MESSAGES and LANG.
    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        let isPlain = locale.isEmpty || locale.hasPrefix("C.") || locale == "C" || locale == "POSIX"
        let list = isPlain ? [] : (environment["LANGUAGE"] ?? "").split(separator: ":").map(String.init)
        return (list + [locale]).lazy.compactMap { code(for: $0) }.first ?? "en"
    }

    /// Where the catalogs are: LARKSPUR_LANGUAGES, the system's, or, while developing,
    /// the `languages` folder of the source next to which the program was built.
    public static var folder: String = {
        if let set = ProcessInfo.processInfo.environment["LARKSPUR_LANGUAGES"], !set.isEmpty { return set }
        let system = "/usr/share/larkspur/languages"
        if FileManager.default.fileExists(atPath: system) { return system }
        var url = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath()
        for _ in 0..<7 {
            url.deleteLastPathComponent()
            let near = url.appendingPathComponent("languages/de").path
            if FileManager.default.fileExists(atPath: near) { return url.appendingPathComponent("languages").path }
        }
        return system
    }() {
        didSet { lock.withLock { catalogs = [:] } }
    }

    /// The catalog of the program, looked in before the module's: an app may say a
    /// standard text in its own way, such as "About {0}" with its name in French.
    public static var program: String = {
        let name = URL(fileURLWithPath: CommandLine.arguments.first ?? "").lastPathComponent
        return name.replacingOccurrences(of: "-", with: "_")
    }()

    // MARK: Looking up

    private static let lock = NSLock()
    nonisolated(unsafe) private static var chosen = fromEnvironment()
    /// By language, then by module.
    nonisolated(unsafe) private static var catalogs: [String: [String: Catalog]] = [:]
    nonisolated(unsafe) private static var originals: [String: String] = [:]

    /// "Settings" for "Settings/Pages/TimePages.swift".
    static func module(of file: StaticString) -> String {
        file.withUTF8Buffer { buffer in
            let slash = buffer.firstIndex(of: UInt8(ascii: "/")) ?? buffer.endIndex
            return String(decoding: UnsafeBufferPointer(rebasing: buffer[..<slash]), as: UTF8.self)
        }
    }

    static func translate(_ text: LocalText, context: String?, module: String) -> String {
        let key = context.map { "[\($0)] " + text.key } ?? text.key
        let language = code
        guard language != "en", let found = entry(key, module: module, language: language) else { return format(text.key, text.values) }
        let out: String
        switch found {
        case .text(let pattern): out = format(pattern, text.values)
        case .plural(let forms): out = format(forms["other"] ?? text.key, text.values)
        }
        return remember(out, english: text)
    }

    static func translate(_ other: LocalText, one: LocalText, count: Int, context: String?, module: String) -> String {
        let key = context.map { "[\($0)] " + other.key } ?? other.key
        let language = code
        let english = count == 1 ? one : other
        guard language != "en", let found = entry(key, module: module, language: language) else { return format(english.key, english.values) }
        // The forms of a translation may use any of the values of either English form.
        let values = other.values.count >= one.values.count ? other.values : one.values
        let out: String
        switch found {
        case .text(let pattern): out = format(pattern, values)
        case .plural(let forms): out = format(forms[pluralCategory(count, language: language)] ?? forms["other"] ?? other.key, values)
        }
        return remember(out, english: english)
    }

    /// The English of a text that was translated in this program, such as "Save As…" for
    /// "Sichern unter …": for what goes by the English, as the drawings beside menu items.
    public static func english(of text: String) -> String { lock.withLock { originals[text] } ?? text }

    private static func remember(_ shown: String, english: LocalText) -> String {
        let source = format(english.key, english.values)
        if shown != source {
            lock.withLock {
                // Texts with the names of files in them would pile up.
                if originals.count > 4000 { originals = [:] }
                originals[shown] = source
            }
        }
        return shown
    }

    /// A translation that the source cannot name with a literal, such as a name that is
    /// read from a table. Used sparingly; the check cannot find such keys.
    public static func translate(key: String, module: String = "LarkspurKit") -> String {
        let language = code
        guard language != "en", let found = entry(key, module: module, language: language) else { return key }
        if case .text(let pattern) = found { return format(pattern, []) }
        return key
    }

    /// A message that another program wrote in English, such as a helper with the
    /// administrator's rights, which knows nothing of the language of the one that shows it.
    /// The other program marks its texts with `tr` as usual, so that they are in the catalog
    /// of `module`; values that it put in are found again and kept.
    public static func translate(message: String, module: String) -> String {
        let language = code
        guard language != "en", !message.isEmpty, let catalog = catalog(module, language) else { return message }
        if let found = catalog.entries[message] {
            switch found {
            case .text(let pattern): return format(pattern, [])
            case .plural(let forms): return format(forms["other"] ?? message, [])
            }
        }
        for (key, found) in catalog.entries where key.contains("{") && !key.hasPrefix("[") {
            guard let values = values(in: message, after: key) else { continue }
            switch found {
            case .text(let pattern): return format(pattern, values)
            case .plural(let forms):
                let count = values.lazy.compactMap { Int($0) }.first ?? 2
                return format(forms[pluralCategory(count, language: language)] ?? forms["other"] ?? key, values)
            }
        }
        return message
    }

    /// The values of {0}, {1}… if `text` is made after `pattern`, in their order.
    static func values(in text: String, after pattern: String) -> [String]? {
        // Literal pieces between the placeholders, which appear in their order in a key.
        var pieces: [String] = [], piece = "", chars = Array(pattern), i = 0
        while i < chars.count {
            if chars[i] == "{", let close = chars[(i + 1)...].firstIndex(of: "}"), Int(String(chars[(i + 1)..<close])) != nil {
                pieces.append(piece); piece = ""; i = close + 1; continue
            }
            piece.append(chars[i]); i += 1
        }
        pieces.append(piece)
        guard pieces.count > 1, text.hasPrefix(pieces[0]), text.hasSuffix(pieces[pieces.count - 1]),
              text.count >= pieces[0].count + pieces[pieces.count - 1].count else { return nil }
        var rest = Substring(text.dropFirst(pieces[0].count).dropLast(pieces[pieces.count - 1].count)), values: [String] = []
        for middle in pieces.dropFirst().dropLast() {
            guard !middle.isEmpty, let range = rest.range(of: middle), range.lowerBound > rest.startIndex else { return nil }
            values.append(String(rest[..<range.lowerBound]))
            rest = rest[range.upperBound...]
        }
        guard !rest.isEmpty else { return nil }
        return values + [String(rest)]
    }

    private static func entry(_ key: String, module: String, language: String) -> Catalog.Entry? {
        var order = [program, module, "LarkspurKit"]
        if order[0] == module { order.removeFirst() }
        for name in order {
            if let found = catalog(name, language)?.entries[key] { return found }
        }
        return nil
    }

    private static func catalog(_ module: String, _ language: String) -> Catalog? {
        lock.withLock {
            if let known = catalogs[language]?[module] { return known }
            let read = Catalog(path: "\(folder)/\(language)/\(module).json") ?? Catalog(entries: [:])
            catalogs[language, default: [:]][module] = read
            return read
        }
    }

    // MARK: Forms

    /// Puts the values in for {0}, {1}…; "{{" and "}}" are braces.
    public static func format(_ pattern: String, _ values: [String]) -> String {
        guard pattern.contains(where: { $0 == "{" || $0 == "}" }) else { return pattern }
        var out = "", chars = Array(pattern), i = 0
        out.reserveCapacity(pattern.utf8.count)
        while i < chars.count {
            let c = chars[i]
            if c == "{", i + 1 < chars.count, chars[i + 1] == "{" { out.append("{"); i += 2; continue }
            if c == "}", i + 1 < chars.count, chars[i + 1] == "}" { out.append("}"); i += 2; continue }
            if c == "{", let close = chars[(i + 1)...].firstIndex(of: "}"), let n = Int(String(chars[(i + 1)..<close])) {
                if n < values.count { out += values[n] }
                i = close + 1; continue
            }
            out.append(c); i += 1
        }
        return out
    }

    /// The plural category of a whole number, after the rules of the Unicode CLDR:
    /// "one", "many" or "other".
    public static func pluralCategory(_ n: Int, language: String) -> String {
        let i = n.magnitude
        switch language {
        case "fr": return i == 0 || i == 1 ? "one" : i % 1_000_000 == 0 ? "many" : "other"
        case "es": return i == 1 ? "one" : i % 1_000_000 == 0 && i != 0 ? "many" : "other"
        default: return n == 1 ? "one" : "other"
        }
    }
}

/// The translations of one module into one language.
struct Catalog {
    enum Entry { case text(String), plural([String: String]) }
    var entries: [String: Entry]

    init(entries: [String: Entry]) { self.entries = entries }

    /// A JSON object: the English as the key, and the translation, or an object with its
    /// plural forms ("one", "many", "other"). Keys that start with "@" are notes.
    init?(path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        self.init(data: data)
    }
    init?(data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var entries: [String: Entry] = [:]
        entries.reserveCapacity(object.count)
        for (key, value) in object where !key.hasPrefix("@") {
            if let text = value as? String { entries[key] = .text(text) }
            else if let forms = value as? [String: String], forms["other"] != nil { entries[key] = .plural(forms) }
        }
        self.entries = entries
    }
}
