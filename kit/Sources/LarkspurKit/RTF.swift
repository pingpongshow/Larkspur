import Foundation

/// Rich Text Format, as TextEdit, Word and LibreOffice write it: fonts, sizes, colours,
/// bold and the like, alignment, line spacing, lists and links.
extension RichText {
    /// Reads RTF; nil if it is not RTF at all.
    public init?(rtf data: Data) {
        guard data.starts(with: Array("{\\rtf".utf8)) else { return nil }
        var reader = RTFReader(Array(data))
        reader.run()
        self = reader.finish()
    }

    /// Writes the text as RTF. Paragraphs without a family or size of their own get
    /// `family` and `size`; headings are larger and bold, as they are shown.
    public func rtf(family: String = Font().family, size: Double = 12) -> Data {
        var writer = RTFWriter(self, family: family, size: size)
        return writer.write()
    }
}

// MARK: - Reading

private struct RTFReader {
    struct State {
        var style = RichText.Style()
        var destination = Destination.text
        var skipsUnicode = 1
        /// Of the font in use, for bytes written with \'hh.
        var codepage: Int?
    }
    enum Destination { case text, skip, fontTable, colorTable, fieldInstruction, listText }
    struct Field { var instruction = "", depth: Int }

    let bytes: [UInt8]
    var i = 0
    var stack: [State] = [State()]
    var state: State { get { stack[stack.count - 1] } set { stack[stack.count - 1] = newValue } }
    var codepage = 1252
    /// Characters still to leave out after \u.
    var skipping = 0
    /// \* came before the control word: what it starts may be left out.
    var ignorable = false
    var pendingBytes: [UInt8] = [], pendingHigh: UInt16?

    // The fonts and colours, by number.
    var fonts: [Int: (name: String, codepage: Int?)] = [:], fontNumber = 0, fontName = "", fontCodepage: Int?
    var defaultFont = 0
    var colors: [UInt32?] = [], red = 0, green = 0, blue = 0, hasColor = false
    var fields: [Field] = []

    // What comes out.
    var text = "", parts: [(length: Int, style: RichText.Style)] = [], paragraphs: [RichText.Paragraph] = []
    var paragraph = RichText.Paragraph(), listText = "", listLevel = 0, inList = false
    /// Twips: how far in, and the line spacing.
    var leftIndent = 0, lineSpacing = 0, spacingIsMultiple = false

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func run() {
        while i < bytes.count {
            let b = bytes[i]
            switch b {
            case UInt8(ascii: "{"):
                flush()
                stack.append(state)
                i += 1
            case UInt8(ascii: "}"):
                flush()
                close()
                if stack.count > 1 { stack.removeLast() }
                i += 1
                // A field ends with the group that began it.
                if let f = fields.last, f.depth > stack.count { fields.removeLast() }
            case UInt8(ascii: "\\"):
                i += 1
                control()
            case 10, 13: i += 1
            default:
                i += 1
                if skipping > 0 { skipping -= 1; continue }
                pendingBytes.append(b)
            }
        }
        flush()
        endParagraph()
    }

    /// What a group was for ends with it.
    mutating func close() {
        switch state.destination {
        case .fontTable where !fontName.isEmpty: addFont()
        case .colorTable: break
        default: break
        }
    }

    mutating func control() {
        guard i < bytes.count else { return }
        let c = bytes[i]
        if isLetter(c) {
            var word = ""
            while i < bytes.count, isLetter(bytes[i]) { word.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
            var number: Int?
            var sign = 1
            if i < bytes.count, bytes[i] == UInt8(ascii: "-") { sign = -1; i += 1 }
            var digits = 0
            while i < bytes.count, bytes[i] >= 48, bytes[i] <= 57 { digits = digits * 10 + Int(bytes[i] - 48); number = digits; i += 1; if digits > 10_000_000 { break } }
            number = number.map { $0 * sign }
            if i < bytes.count, bytes[i] == 32 { i += 1 }
            command(word, number)
            ignorable = false
            return
        }
        i += 1
        switch c {
        case UInt8(ascii: "'"):
            guard i + 1 < bytes.count, let v = UInt8(String(bytes: bytes[i...i + 1], encoding: .ascii) ?? "", radix: 16) else { return }
            i += 2
            if skipping > 0 { skipping -= 1; return }
            pendingBytes.append(v)
        case UInt8(ascii: "\\"), UInt8(ascii: "{"), UInt8(ascii: "}"):
            if skipping > 0 { skipping -= 1; return }
            pendingBytes.append(c)
        case 10, 13: flush(); breakParagraph()
        case UInt8(ascii: "~"): add("\u{00A0}")
        case UInt8(ascii: "_"): add("\u{2011}")
        case UInt8(ascii: "*"): ignorable = true
        case UInt8(ascii: "\t"): add("\t")
        default: break
        }
    }

    mutating func command(_ word: String, _ n: Int?) {
        // Letters before it belong to what was before.
        flush()
        // Parts that are not text, and those it does not know when \* says they may be left out.
        let skipped: Set<String> = ["stylesheet", "info", "pict", "object", "header", "footer", "headerl", "headerr", "headerf", "footerl", "footerr", "footerf", "footnote",
                                    "listtable", "listoverridetable", "generator", "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "rsidtbl",
                                    "mmathPr", "pgdsctbl", "expandedcolortbl", "revtbl", "filetbl", "nonshppict", "shp", "bkmkstart", "bkmkend", "annotation", "atnid", "atnauthor"]
        if skipped.contains(word) { flush(); state.destination = .skip; return }
        switch word {
        case "fonttbl": flush(); state.destination = .fontTable; return
        case "colortbl": flush(); state.destination = .colorTable; colors = []; return
        case "field": flush(); fields.append(Field(depth: stack.count)); return
        case "fldinst": flush(); state.destination = .fieldInstruction; return
        case "fldrslt":
            flush()
            if let f = fields.last, let url = Self.hyperlink(f.instruction) { state.style.link = url }
            state.destination = .text
            return
        case "listtext": flush(); state.destination = .listText; listText = ""; return
        default: break
        }
        if ignorable, state.destination != .skip, !Self.known.contains(word) { flush(); state.destination = .skip; return }
        switch state.destination {
        case .skip: return
        case .fontTable:
            switch word {
            case "f": if !fontName.isEmpty { addFont() }; fontNumber = n ?? 0; fontName = ""; fontCodepage = nil
            case "fcharset": fontCodepage = Self.charsets[n ?? 0]
            case "cpg": fontCodepage = n
            default: break
            }
            return
        case .colorTable:
            switch word {
            case "red": red = n ?? 0; hasColor = true
            case "green": green = n ?? 0; hasColor = true
            case "blue": blue = n ?? 0; hasColor = true
            default: break
            }
            return
        default: break
        }
        switch word {
        case "ansicpg": codepage = n ?? 1252
        case "mac": codepage = 10000
        case "pc": codepage = 437
        case "pca": codepage = 850
        case "deff": defaultFont = n ?? 0
        case "uc": state.skipsUnicode = max(0, n ?? 1)
        case "u":
            flush()
            var v = n ?? 0
            if v < 0 { v += 65536 }
            unicode(UInt16(truncatingIfNeeded: v))
            skipping = state.skipsUnicode
        // Paragraphs.
        case "par", "sect", "page": flush(); breakParagraph()
        case "line": flush(); breakParagraph()
        case "pard":
            flush()
            paragraph = RichText.Paragraph()
            (leftIndent, lineSpacing, spacingIsMultiple, inList, listLevel) = (0, 0, false, false, 0)
        case "ql": paragraph.alignment = .leading
        case "qc": paragraph.alignment = .center
        case "qr": paragraph.alignment = .trailing
        case "qj": paragraph.alignment = .justified
        case "li": leftIndent = n ?? 0
        case "sl": lineSpacing = n ?? 0
        case "slmult": spacingIsMultiple = (n ?? 0) == 1
        case "ls": inList = true
        case "ilvl": listLevel = max(0, n ?? 0)
        // Characters.
        case "plain": flush(); let link = state.style.link; state.style = RichText.Style(); state.style.link = link; useFont(defaultFont)
        case "b": flush(); state.style.isBold = (n ?? 1) != 0
        case "i": flush(); state.style.isItalic = (n ?? 1) != 0
        case "ul", "uld", "uldash", "uldb", "ulth", "ulw", "ulwave", "uldashd", "ulhwave", "ulldash", "ulthd", "ulthdash": flush(); state.style.isUnderlined = (n ?? 1) != 0
        case "ulnone": flush(); state.style.isUnderlined = false
        case "strike", "striked": flush(); state.style.isStruck = (n ?? 1) != 0
        case "f": flush(); useFont(n ?? 0)
        case "fs": flush(); state.style.size = n.map { max(1, min(512, Double($0) / 2)) }
        case "cf": flush(); state.style.color = color(n)
        case "cb", "highlight", "chcbpat": flush(); state.style.background = color(n)
        // Characters by name.
        case "tab": add("\t")
        case "emdash": add("—")
        case "endash": add("–")
        case "bullet": add("•")
        case "lquote": add("‘")
        case "rquote": add("’")
        case "ldblquote": add("“")
        case "rdblquote": add("”")
        case "emspace", "enspace", "qmspace": add(" ")
        default: break
        }
    }
    static let known: Set<String> = ["fldinst", "fldrslt", "listtext", "u", "uc"]
    /// Windows code pages of font character sets.
    static let charsets: [Int: Int] = [0: 1252, 77: 10000, 128: 932, 129: 949, 134: 936, 136: 950, 161: 1253, 162: 1254, 163: 1258, 177: 1255, 178: 1256, 186: 1257, 204: 1251, 222: 874, 238: 1250]

    mutating func useFont(_ k: Int) {
        guard let f = fonts[k] else { state.style.font = nil; state.codepage = nil; return }
        state.codepage = f.codepage
        let name = f.name
        // PostScript names carry the face after a dash.
        var family = name, face = ""
        if let dash = name.lastIndex(of: "-"), !name.hasPrefix(".") { (family, face) = (String(name[..<dash]), String(name[name.index(after: dash)...])) }
        if face.contains("Bold") || face.contains("Black") || face.contains("Heavy") { state.style.isBold = true }
        if face.contains("Italic") || face.contains("Oblique") { state.style.isItalic = true }
        // The Mac's own font is the desktop's.
        state.style.font = family.hasPrefix(".") || family.isEmpty ? nil : Self.familyNames[family] ?? family
    }
    /// Families named differently in PostScript.
    static let familyNames = ["HelveticaNeue": "Helvetica Neue", "TimesNewRomanPSMT": "Times New Roman", "TimesNewRomanPS": "Times New Roman", "ArialMT": "Arial", "Arial-BoldMT": "Arial", // never shown
                              "CourierNewPSMT": "Courier New", "Times": "Times", "Georgia": "Georgia", "Menlo": "Menlo", "Courier": "Courier", "Helvetica": "Helvetica"] // never shown

    mutating func addFont() {
        var name = fontName.trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(";") { name.removeLast() }
        fonts[fontNumber] = (name.trimmingCharacters(in: .whitespaces), fontCodepage)
        fontName = ""
    }
    func color(_ n: Int?) -> UInt32? {
        guard let n, n > 0, n < colors.count else { return nil }
        return colors[n]
    }
    static func hyperlink(_ instruction: String) -> String? {
        let t = instruction.trimmingCharacters(in: .whitespaces)
        guard t.uppercased().hasPrefix("HYPERLINK") else { return nil }
        let rest = t.dropFirst(9).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("\"") { return rest.dropFirst().split(separator: "\"", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) }
        return rest.split(separator: " ").first.map(String.init)
    }

    func isLetter(_ c: UInt8) -> Bool { (c >= 97 && c <= 122) || (c >= 65 && c <= 90) }

    /// Bytes that came one by one become letters, in the code page in use.
    mutating func flush() {
        guard !pendingBytes.isEmpty else { return }
        let bytes = pendingBytes
        pendingBytes = []
        add(Self.decode(bytes, codepage: state.codepage ?? codepage))
    }
    mutating func unicode(_ u: UInt16) {
        if u >= 0xD800, u < 0xDC00 { pendingHigh = u; return }
        if u >= 0xDC00, u < 0xE000, let high = pendingHigh {
            pendingHigh = nil
            let v = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(u) - 0xDC00)
            if let s = UnicodeScalar(v) { add(String(Character(s))) }
            return
        }
        pendingHigh = nil
        if let s = UnicodeScalar(UInt32(u)) { add(String(Character(s))) }
    }

    mutating func add(_ s: String) {
        if skipping > 0, s.count == 1 { skipping -= 1; return }
        switch state.destination {
        case .skip: return
        case .fontTable:
            for ch in s { if ch == ";" { addFont() } else { fontName.append(ch) } }
        case .colorTable:
            for ch in s where ch == ";" {
                colors.append(hasColor ? UInt32(red & 255) << 16 | UInt32(green & 255) << 8 | UInt32(blue & 255) : nil)
                (red, green, blue, hasColor) = (0, 0, 0, false)
            }
        case .fieldInstruction:
            if !fields.isEmpty { fields[fields.count - 1].instruction += s }
        case .listText: listText += s
        case .text:
            let clean = s.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            guard !clean.isEmpty else { return }
            text += clean
            let n = clean.utf16.count
            if let last = parts.last, last.style == state.style { parts[parts.count - 1].length += n } else { parts.append((n, state.style)) }
        }
    }

    mutating func breakParagraph() {
        endParagraph()
        text += "\n"
        parts.append((1, state.style))
    }
    /// What the paragraph that ends is.
    mutating func endParagraph() {
        var p = paragraph
        if lineSpacing > 0, spacingIsMultiple { p.spacing = max(0.5, min(4, (Double(lineSpacing) / 240 * 20).rounded() / 20)) }
        let level = Int((Double(leftIndent) / 720).rounded())
        if inList || !listText.isEmpty {
            let mark = listText.trimmingCharacters(in: .whitespacesAndNewlines)
            p.kind = mark.contains(where: \.isNumber) || mark.contains(where: { $0.isLetter && $0.isLowercase && mark.count <= 4 && mark.hasSuffix(".") }) ? .number
                : ["–", "-", "⁃", "—"].contains(mark) ? .dash
                : mark.hasPrefix("☐") || mark.hasPrefix("☑") || mark.hasPrefix("✓") || mark.hasPrefix("✔") ? .checklist : .bullet
            p.isChecked = mark.hasPrefix("☑") || mark.hasPrefix("✓") || mark.hasPrefix("✔")
            p.indent = max(listLevel, level - 1)
        } else { p.indent = level }
        p.indent = max(0, min(RichText.Paragraph.deepest, p.indent))
        paragraphs.append(p)
        listText = ""
    }

    func finish() -> RichText {
        var out = RichText(text)
        var at = 0
        for part in parts {
            let style = part.style
            if style != .plain { out.setStyle(at..<at + part.length) { $0 = style } }
            at += part.length
        }
        for (k, p) in paragraphs.enumerated() where k < out.paragraphs.count { out.setParagraph(k, p) }
        // A last line break of the file does not make a paragraph of its own.
        if out.paragraphs.count > 1, out.string.hasSuffix("\n"), paragraphs.count >= out.paragraphs.count {
            let n = out.length
            var trimmed = out.slice(0..<n - 1)
            for k in 0..<min(trimmed.paragraphs.count, paragraphs.count) { trimmed.setParagraph(k, paragraphs[k]) }
            return trimmed
        }
        return out
    }

    static func decode(_ bytes: [UInt8], codepage: Int) -> String {
        if bytes.allSatisfy({ $0 < 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        let name = codepage == 10000 ? "MACINTOSH" : codepage == 65001 ? "UTF-8" : "CP\(codepage)"
        if let s = iconvDecode(bytes, from: name) { return s }
        return String(bytes.map { Character(UnicodeScalar($0)) })
    }
    private static func iconvDecode(_ input: [UInt8], from: String) -> String? {
        let converter = iconv_open("UTF-8", from)
        guard let converter, Int(bitPattern: converter) != -1 else { return nil }
        defer { iconv_close(converter) }
        var source = input.map { CChar(bitPattern: $0) }
        var out = [CChar](repeating: 0, count: input.count * 4 + 8)
        let written: Int? = source.withUnsafeMutableBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                var from = src.baseAddress, left = src.count, to = dst.baseAddress, space = dst.count
                return iconv(converter, &from, &left, &to, &space) == -1 ? nil : dst.count - space
            }
        }
        guard let written else { return nil }
        return String(decoding: out[..<written].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

// MARK: - Writing

private struct RTFWriter {
    let text: RichText, family: String, size: Double
    var fonts: [String] = [], colors: [UInt32] = []

    init(_ text: RichText, family: String, size: Double) { (self.text, self.family, self.size) = (text, family, size) }

    mutating func font(_ name: String) -> Int {
        if let k = fonts.firstIndex(of: name) { return k }
        fonts.append(name)
        return fonts.count - 1
    }
    mutating func color(_ c: UInt32) -> Int {
        if let k = colors.firstIndex(of: c) { return k + 1 }
        colors.append(c)
        return colors.count
    }
    /// How a paragraph's letters look when they have nothing of their own.
    func base(_ p: RichText.Paragraph) -> (family: String, size: Double, isBold: Bool) {
        switch p.kind {
        case .title: return (family, (size * 1.85).rounded(), true)
        case .heading: return (family, (size * 1.4).rounded(), true)
        case .subheading: return (family, (size * 1.15).rounded(), true)
        case .mono: return ("JetBrains Mono", size - 0.5, false)
        default: return (family, size, false)
        }
    }
    static let lists: [(kind: RichText.Paragraph.Kind, id: Int, mark: String)] = [(.bullet, 1, "•"), (.dash, 2, "–"), (.number, 3, ""), (.checklist, 4, "☐")]

    mutating func write() -> Data {
        _ = font(family)
        var body = ""
        let units = Array(text.string.utf16), ranges = text.paragraphRanges
        var counters = [Int](repeating: 0, count: RichText.Paragraph.deepest + 1)
        for (k, range) in ranges.enumerated() {
            let p = text.paragraphs[k]
            body += "\\pard"
            switch p.alignment {
            case .leading: body += "\\ql"
            case .center: body += "\\qc"
            case .trailing: body += "\\qr"
            case .justified: body += "\\qj"
            }
            if p.spacing != 1 { body += "\\sl\(Int((p.spacing * 240).rounded()))\\slmult1" } // never shown
            if p.kind.isList, let list = Self.lists.first(where: { $0.kind == p.kind }) {
                let li = (p.indent + 1) * 720
                body += "\\li\(li)\\fi-360\\tx\(li - 360)\\tx\(li)\\ls\(list.id)\\ilvl\(p.indent)" // never shown
                if p.kind == .number {
                    counters[p.indent] += 1
                    for d in (p.indent + 1)..<counters.count { counters[d] = 0 }
                } else { for d in p.indent..<counters.count { counters[d] = 0 } }
                let mark = p.kind == .number ? "\(counters[p.indent])." : p.kind == .checklist ? (p.isChecked ? "☑" : "☐") : list.mark
                body += " {\\listtext\t" + Self.escape(mark) + "\t}"
            } else {
                for d in counters.indices { counters[d] = 0 }
                if p.indent > 0 { body += "\\li\(p.indent * 720)" }
                body += " "
            }
            let b = base(p)
            var openLink: String?
            for run in text.runs(in: range) {
                let s = run.style
                if s.attachment != nil { continue }
                if s.link != openLink {
                    if openLink != nil { body += "}}}" }
                    if let url = s.link { body += "{\\field{\\*\\fldinst{HYPERLINK \"" + Self.escape(url) + "\"}}{\\fldrslt " }
                    openLink = s.link
                }
                var codes = "\\f\(font(s.font ?? b.family))\\fs\(Int(((s.size ?? b.size) * 2).rounded()))" // never shown
                if s.isBold || b.isBold { codes += "\\b" }
                if s.isItalic { codes += "\\i" }
                if s.isUnderlined { codes += "\\ul" }
                if s.isStruck { codes += "\\strike" }
                if let c = s.color { codes += "\\cf\(color(c))" }
                if let c = s.background ?? s.highlight.map({ Self.hex($0.color.opacity(0.25)) }) { let n = color(c); codes += "\\cb\(n)\\highlight\(n)" } // never shown
                let piece = String(utf16CodeUnits: Array(units[run.range]), count: run.range.count)
                body += "{" + codes + " " + Self.escape(piece) + "}"
            }
            if openLink != nil { body += "}}}" }
            body += k < ranges.count - 1 ? "\\par\n" : "\n"
        }
        var out = "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1\n{\\fonttbl"
        for (k, name) in fonts.enumerated() { out += "{\\f\(k)\\fnil\\fcharset0 " + Self.escape(name) + ";}" }
        out += "}\n{\\colortbl;"
        for c in colors { out += "\\red\(c >> 16 & 255)\\green\(c >> 8 & 255)\\blue\(c & 255);" }
        out += "}\n"
        if text.paragraphs.contains(where: \.kind.isList) { out += Self.listTables }
        out += "\\viewkind0\n" + body + "}\n"
        return Data(out.utf8)
    }
    static var listTables: String {
        var out = "{\\*\\listtable"
        for list in lists {
            out += "{\\list\\listtemplateid\(list.id)\\listhybrid"
            for level in 0...8 {
                let li = (level + 1) * 720
                if list.kind == .number {
                    out += "{\\listlevel\\levelnfc0\\levelnfcn0\\leveljc0\\leveljcn0\\levelfollow0\\levelstartat1\\levelspace360\\levelindent0{\\leveltext\\'02\\'0\(level).;}{\\levelnumbers\\'01;}\\fi-360\\li\(li)\\lin\(li) }"
                } else {
                    out += "{\\listlevel\\levelnfc23\\levelnfcn23\\leveljc0\\leveljcn0\\levelfollow0\\levelstartat1\\levelspace360\\levelindent0{\\leveltext\\'01" + escape(list.mark) + ";}{\\levelnumbers;}\\fi-360\\li\(li)\\lin\(li) }"
                }
            }
            out += "{\\listname ;}\\listid\(list.id)}"
        }
        out += "}\n{\\*\\listoverridetable"
        for list in lists { out += "{\\listoverride\\listid\(list.id)\\listoverridecount0\\ls\(list.id)}" }
        return out + "}\n"
    }
    static func hex(_ c: Color) -> UInt32 {
        func part(_ v: Double, _ a: Double) -> UInt32 { UInt32(max(0, min(255, ((v * a + (1 - a)) * 255).rounded()))) }
        return part(c.r, c.a) << 16 | part(c.g, c.a) << 8 | part(c.b, c.a)
    }
    /// Letters as RTF holds them: only ASCII, the rest by number.
    static func escape(_ s: String) -> String {
        var out = ""
        for u in s.utf16 {
            switch u {
            case 0x5C: out += "\\\\"
            case 0x7B: out += "\\{"
            case 0x7D: out += "\\}"
            case 9: out += "\\tab "
            case 0xA0: out += "\\~"
            case 32..<0x80: out.append(Character(UnicodeScalar(UInt8(u))))
            default: out += "\\u\(Int16(bitPattern: u))?"
            }
        }
        return out
    }
}
