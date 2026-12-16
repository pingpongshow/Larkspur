import Foundation
import Testing
@testable import LarkspurLanguage

/// The translation layer, with catalogs of its own. One at a time: the language is the program's.
@Suite(.serialized) struct LanguageTests {
    static let folder: String = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("larkspur-languages-\(getpid())")
        let catalogs: [String: [String: Any]] = [
            "de/LarkspurKit": [
                "Cancel": "Abbrechen",
                "Move “{0}” to the Trash?": "„{0}“ in den Papierkorb legen?",
                "{0} of {1}": "{1}: {0}",
                "{0} files": ["one": "Eine Datei", "other": "{0} Dateien"],
                "[state] Open": "Geöffnet",
                "Open": "Öffnen",
                "{{braces}} {0}": "{{Klammern}} {0}",
                "@note": "Notes are not translations.",
            ],
            "de/Elsewhere": ["Cancel": "Abbrechen (anders)", "Only here": "Nur hier"],
            "de/Helper": [
                "The disk is full.": "Das Laufwerk ist voll.",
                "“{0}” failed: {1}": "„{0}“ ist gescheitert: {1}",
                "{0} of {1} left": "{1}: {0} übrig",
                "{0} disks": ["one": "Ein Laufwerk", "other": "{0} Laufwerke"],
            ],
            "fr/LarkspurKit": [
                "{0} files": ["one": "{0} fichier", "many": "{0} de fichiers", "other": "{0} fichiers"],
                "{0} songs": ["one": "{0} morceau", "other": "{0} morceaux"],
            ],
            "es/LarkspurKit": ["{0} files": ["one": "{0} archivo", "many": "{0} de archivos", "other": "{0} archivos"]],
        ]
        for (name, entries) in catalogs {
            let url = root.appendingPathComponent(name + ".json")
            try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! JSONSerialization.data(withJSONObject: entries).write(to: url)
        }
        return root.path
    }()

    init() { Language.folder = Self.folder; Language.program = "TestProgram" }

    @Test func lookUp() {
        Language.use("de_DE.UTF-8")
        #expect(Language.code == "de")
        #expect(tr("Cancel") == "Abbrechen")
        #expect(tr("Open") == "Öffnen")
        #expect(tr("Open", context: "state") == "Geöffnet")
    }

    @Test func englishWhenMissing() {
        Language.use("de")
        #expect(tr("Not translated yet") == "Not translated yet")
        let name = "Notes"
        #expect(tr("Rename “\(name)”") == "Rename “Notes”")
        Language.use("en_US.UTF-8")
        #expect(tr("Cancel") == "Cancel")
        Language.use("ja_JP.UTF-8")
        #expect(Language.code == "en")
        #expect(tr("Cancel") == "Cancel")
    }

    @Test func placeholders() {
        Language.use("de")
        let name = "Brief.txt", a = 3, b = 7
        #expect(tr("Move “\(name)” to the Trash?") == "„Brief.txt“ in den Papierkorb legen?")
        // Another order than the English.
        #expect(tr("\(a) of \(b)") == "7: 3")
        #expect(tr("{braces} \(a)") == "{Klammern} 3")
        Language.use("en")
        #expect(tr("{braces} \(a)") == "{braces} 3")
    }

    @Test func messagesOfOtherPrograms() {
        Language.use("de")
        #expect(Language.translate(message: "The disk is full.", module: "Helper") == "Das Laufwerk ist voll.")
        #expect(Language.translate(message: "“mkfs” failed: no space: none", module: "Helper") == "„mkfs“ ist gescheitert: no space: none")
        #expect(Language.translate(message: "3 of 7 left", module: "Helper") == "7: 3 übrig")
        #expect(Language.translate(message: "1 disks", module: "Helper") == "Ein Laufwerk")
        #expect(Language.translate(message: "4 disks", module: "Helper") == "4 Laufwerke")
        #expect(Language.translate(message: "Something else.", module: "Helper") == "Something else.")
        #expect(Language.translate(message: "“” failed: x", module: "Helper") == "“” failed: x")
        #expect(Language.values(in: "a-b", after: "{0}-{1}") == ["a", "b"])
        #expect(Language.values(in: "-b", after: "{0}-{1}") == nil)
        Language.use("en")
        #expect(Language.translate(message: "The disk is full.", module: "Helper") == "The disk is full.")
    }

    @Test func keys() {
        let n = 5, name = "x"
        let text: LocalText = "Move “\(name)” {to} \(n)"
        #expect(text.key == "Move “{0}” {{to}} {1}")
        #expect(text.values == ["x", "5"])
    }

    @Test func plurals() {
        func files(_ n: Int) -> String { tr("\(n) files", one: "\(n) file", count: n) }
        Language.use("en")
        #expect(files(1) == "1 file")
        #expect(files(0) == "0 files")
        #expect(files(2) == "2 files")
        Language.use("de")
        #expect(files(1) == "Eine Datei")
        #expect(files(0) == "0 Dateien")
        #expect(files(21) == "21 Dateien")
        Language.use("fr")
        #expect(files(0) == "0 fichier")
        #expect(files(1) == "1 fichier")
        #expect(files(2) == "2 fichiers")
        #expect(files(2_000_000) == "2000000 de fichiers")
        // Without the form for many, the other one.
        #expect(tr("\(3_000_000) songs", one: "\(3_000_000) song", count: 3_000_000) == "3000000 morceaux")
        Language.use("es")
        #expect(files(1) == "1 archivo")
        #expect(files(0) == "0 archivos")
        #expect(files(1_000_000) == "1000000 de archivos")
    }

    @Test func pluralRules() {
        #expect(Language.pluralCategory(1, language: "de") == "one")
        #expect(Language.pluralCategory(0, language: "de") == "other")
        #expect(Language.pluralCategory(0, language: "fr") == "one")
        #expect(Language.pluralCategory(1_000_000, language: "fr") == "many")
        #expect(Language.pluralCategory(1_000_001, language: "fr") == "other")
        #expect(Language.pluralCategory(0, language: "es") == "other")
        #expect(Language.pluralCategory(-1, language: "en") == "other")
    }

    @Test func order() {
        Language.use("de")
        // The module's own catalog comes before the kit's.
        #expect(Language.translate(LocalText(stringLiteral: "Cancel"), context: nil, module: "Elsewhere") == "Abbrechen (anders)")
        #expect(Language.translate(LocalText(stringLiteral: "Only here"), context: nil, module: "Elsewhere") == "Nur hier")
        #expect(Language.translate(LocalText(stringLiteral: "Only here"), context: nil, module: "Third") == "Only here")
        // The program's before both.
        Language.program = "Elsewhere"
        #expect(tr("Cancel") == "Abbrechen (anders)")
        Language.program = "TestProgram"
    }

    @Test func english() {
        Language.use("de")
        #expect(tr("Cancel") == "Abbrechen")
        #expect(Language.english(of: "Abbrechen") == "Cancel")
        let name = "Brief.txt"
        #expect(Language.english(of: tr("Move “\(name)” to the Trash?")) == "Move “Brief.txt” to the Trash?")
        #expect(Language.english(of: "Unknown") == "Unknown")
    }

    @Test func environment() {
        #expect(Language.fromEnvironment(["LANG": "fr_CA.UTF-8"]) == "fr")
        #expect(Language.fromEnvironment(["LANG": "de_DE.UTF-8", "LC_MESSAGES": "es_ES.UTF-8"]) == "es")
        #expect(Language.fromEnvironment(["LANG": "de_DE.UTF-8", "LANGUAGE": "pt:es"]) == "es")
        #expect(Language.fromEnvironment(["LANG": "C.UTF-8", "LANGUAGE": "de"]) == "en")
        #expect(Language.fromEnvironment(["LANG": "nl_NL.UTF-8"]) == "en")
        #expect(Language.fromEnvironment([:]) == "en")
    }

    /// Foundation on Linux doesn't read the environment for its locale; ours does.
    @Test func localeForFormats() {
        #expect(Language.locale(language: "de", ["LANG": "de_DE.UTF-8"]).identifier == "de_DE")
        #expect(Language.locale(language: "de", ["LANG": "de_AT.UTF-8@euro"]).identifier == "de_AT")
        #expect(Language.locale(language: "en", ["LANG": "en_GB.UTF-8", "LC_TIME": "en_IE.UTF-8"]).identifier == "en_IE")
        #expect(Language.locale(language: "fr", ["LANG": "C.UTF-8"]).identifier == "fr")
        #expect(Language.locale(language: "en", ["LANG": "C.UTF-8"]) == Locale.current)
        let day = DateFormatter(); day.locale = Language.locale(language: "de", ["LANG": "de_DE.UTF-8"]); day.dateFormat = "EEEE"
        day.timeZone = TimeZone(identifier: "UTC"); #expect(day.string(from: Date(timeIntervalSince1970: 0)) == "Donnerstag")
    }

    @Test func format() {
        #expect(Language.format("{1}, {0}", ["a", "b"]) == "b, a")
        #expect(Language.format("{0} {5}", ["a"]) == "a ")
        #expect(Language.format("{{0}} {x}", ["a"]) == "{0} {x}")
    }
}
