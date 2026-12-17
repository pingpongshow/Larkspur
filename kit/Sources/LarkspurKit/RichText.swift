import Foundation

/// Text with styles: bold, italic and the like for each character, and for each paragraph
/// what it is, such as a heading, an item of a list or of a checklist. Offsets count UTF-16 units.
///
/// Something that is not text, such as a picture or a table, stands in the text as one
/// character, U+FFFC, whose style names it.
public struct RichText: Equatable, Sendable {
    /// What a stretch of characters looks like.
    public struct Style: Hashable, Sendable, Codable {
        public var isBold = false, isItalic = false, isUnderlined = false, isStruck = false
        public var highlight: Highlight?
        /// Where it leads, if it is a link.
        public var link: String?
        /// What stands here, on U+FFFC.
        public var attachment: String?
        /// A family of its own, and a size in points, instead of those of the paragraph.
        public var font: String?, size: Double?
        /// Colours of its own, as 0xRRGGBB: of the letters, and behind them.
        public var color: UInt32?, background: UInt32?
        public init() {}
        public static let plain = Style()
        /// What typing after it goes on with.
        public var continued: Style { var s = self; s.attachment = nil; return s }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
            isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
            isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined) ?? false
            isStruck = try c.decodeIfPresent(Bool.self, forKey: .isStruck) ?? false
            highlight = try? c.decodeIfPresent(Highlight.self, forKey: .highlight)
            link = try c.decodeIfPresent(String.self, forKey: .link)
            attachment = try c.decodeIfPresent(String.self, forKey: .attachment)
            font = try c.decodeIfPresent(String.self, forKey: .font)
            size = try c.decodeIfPresent(Double.self, forKey: .size).map { max(1, min(512, $0)) }
            color = try c.decodeIfPresent(UInt32.self, forKey: .color)
            background = try c.decodeIfPresent(UInt32.self, forKey: .background)
        }
        public func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            if isBold { try c.encode(true, forKey: .isBold) }
            if isItalic { try c.encode(true, forKey: .isItalic) }
            if isUnderlined { try c.encode(true, forKey: .isUnderlined) }
            if isStruck { try c.encode(true, forKey: .isStruck) }
            try c.encodeIfPresent(highlight, forKey: .highlight)
            try c.encodeIfPresent(link, forKey: .link)
            try c.encodeIfPresent(attachment, forKey: .attachment)
            try c.encodeIfPresent(font, forKey: .font)
            try c.encodeIfPresent(size, forKey: .size)
            try c.encodeIfPresent(color, forKey: .color)
            try c.encodeIfPresent(background, forKey: .background)
        }
        private enum CodingKeys: String, CodingKey { case isBold = "b", isItalic = "i", isUnderlined = "u", isStruck = "s", highlight = "h", link = "a", attachment = "x", font = "f", size = "z", color = "c", background = "bg" }
    }
    /// Colours that make words stand out, each with a light background.
    public enum Highlight: String, CaseIterable, Codable, Sendable {
        case purple, pink, orange, mint, blue
        public var title: String {
            switch self { case .purple: tr("Purple"); case .pink: tr("Pink"); case .orange: tr("Orange"); case .mint: tr("Mint"); case .blue: tr("Blue") }
        }
        public var color: Color {
            let dark = Theme.appearance == .dark
            switch self {
            case .purple: return Color(hex: dark ? 0xC79BFF : 0x8E44D6)
            case .pink: return Color(hex: dark ? 0xFF8DBA : 0xD6336C)
            case .orange: return Color(hex: dark ? 0xFFB061 : 0xC2570C)
            case .mint: return Color(hex: dark ? 0x5FE3C0 : 0x0B8A6A)
            case .blue: return Color(hex: dark ? 0x7DB6FF : 0x1F6FD6)
            }
        }
        public var background: Color { color.opacity(Theme.appearance == .dark ? 0.22 : 0.14) }
    }
    /// What a paragraph is.
    public struct Paragraph: Hashable, Sendable, Codable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case body, title, heading, subheading, mono, bullet, dash, number, checklist
            /// Of the headings, which is above which: nil for others.
            public var level: Int? { switch self { case .title: 1; case .heading: 2; case .subheading: 3; default: nil } }
            public var isList: Bool { self == .bullet || self == .dash || self == .number || self == .checklist }
        }
        public enum Alignment: String, Codable, Sendable { case leading, center, trailing, justified }
        public var kind = Kind.body
        /// How far in, from 0.
        public var indent = 0
        public var isQuote = false, isChecked = false
        /// A heading whose part is folded away.
        public var isCollapsed = false
        public var alignment = Alignment.leading
        /// How far apart its lines are, from 1 for single spacing.
        public var spacing = 1.0
        public init(_ kind: Kind = .body) { self.kind = kind }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .body
            indent = max(0, min(Self.deepest, try c.decodeIfPresent(Int.self, forKey: .indent) ?? 0))
            isQuote = try c.decodeIfPresent(Bool.self, forKey: .isQuote) ?? false
            isChecked = try c.decodeIfPresent(Bool.self, forKey: .isChecked) ?? false
            isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
            alignment = (try? c.decodeIfPresent(Alignment.self, forKey: .alignment)) ?? .leading
            spacing = max(0.5, min(4, try c.decodeIfPresent(Double.self, forKey: .spacing) ?? 1))
        }
        public func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            if kind != .body { try c.encode(kind, forKey: .kind) }
            if indent > 0 { try c.encode(indent, forKey: .indent) }
            if isQuote { try c.encode(true, forKey: .isQuote) }
            if isChecked { try c.encode(true, forKey: .isChecked) }
            if isCollapsed { try c.encode(true, forKey: .isCollapsed) }
            if alignment != .leading { try c.encode(alignment, forKey: .alignment) }
            if spacing != 1 { try c.encode(spacing, forKey: .spacing) }
        }
        private enum CodingKeys: String, CodingKey { case kind = "k", indent = "n", isQuote = "q", isChecked = "c", isCollapsed = "f", alignment = "al", spacing = "ls" }
        public static let deepest = 8
        /// What the paragraph after this one is, once Return is pressed at its end.
        public var next: Paragraph {
            var p = self
            (p.isChecked, p.isCollapsed) = (false, false)
            if kind.level != nil { p.kind = .body }
            return p
        }
    }
    public static let attachmentCharacter: Character = "\u{FFFC}"

    public private(set) var string: String
    /// For each UTF-16 unit, which of `palette` it has.
    private var marks: [Int32]
    private var palette: [Style]
    /// One for each line break, and one more.
    public private(set) var paragraphs: [Paragraph]

    public init(_ string: String = "", style: Style = .plain, paragraph: Paragraph = Paragraph()) {
        let string = Self.clean(string)
        self.string = string
        palette = [style]
        marks = Array(repeating: 0, count: string.utf16.count)
        paragraphs = Array(repeating: paragraph, count: string.utf16.reduce(1) { $1 == 10 ? $0 + 1 : $0 })
    }
    /// Without a carriage return or other control characters, which a note cannot hold.
    static func clean(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { $0.value < 32 && $0 != "\n" && $0 != "\t" || $0.value == 127 }) else { return s }
        return String(String.UnicodeScalarView(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .unicodeScalars.filter { $0.value >= 32 && $0.value != 127 || $0 == "\n" || $0 == "\t" }))
    }

    public var length: Int { marks.count }
    public var isEmpty: Bool { marks.isEmpty }
    public static func == (a: RichText, b: RichText) -> Bool {
        a.string == b.string && a.paragraphs == b.paragraphs && a.marks.count == b.marks.count && a.runs.elementsEqual(b.runs, by: { $0.range == $1.range && $0.style == $1.style })
    }

    // MARK: Characters

    public func style(at offset: Int) -> Style { marks.isEmpty ? palette[0] : palette[Int(marks[max(0, min(offset, marks.count - 1))])] }
    /// What typing at an offset gets: the style before it, in the same paragraph.
    public func typingStyle(at offset: Int) -> Style {
        let units = Array(string.utf16)
        guard offset > 0, offset <= units.count, units[offset - 1] != 10 else {
            // At the start of a paragraph, that of its first character, if any.
            return offset < units.count && units[offset] != 10 ? style(at: offset).continued.withoutLink : .plain
        }
        let before = style(at: offset - 1).continued
        // A link does not grow at its end.
        if before.link != nil, offset >= units.count || units[offset] == 10 || style(at: offset).link != before.link { return before.withoutLink }
        return before
    }
    /// Stretches of one style each, one after the other.
    public var runs: [(range: Range<Int>, style: Style)] { runs(in: 0..<length) }
    public func runs(in range: Range<Int>) -> [(range: Range<Int>, style: Style)] {
        var out: [(range: Range<Int>, style: Style)] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let mark = marks[start]
            var end = start + 1
            while end < range.upperBound, marks[end] == mark { end += 1 }
            let style = palette[Int(mark)]
            if let last = out.last, last.style == style { out[out.count - 1].range = last.range.lowerBound..<end } else { out.append((start..<end, style)) }
            start = end
        }
        return out
    }
    private mutating func index(of style: Style) -> Int32 {
        if let i = palette.firstIndex(of: style) { return Int32(i) }
        palette.append(style)
        return Int32(palette.count - 1)
    }
    /// Changes the style of some characters.
    public mutating func setStyle(_ range: Range<Int>, _ change: (inout Style) -> Void) {
        let range = max(0, range.lowerBound)..<min(length, range.upperBound)
        guard !range.isEmpty else { return }
        var made: [Int32: Int32] = [:]
        for i in range {
            let old = marks[i]
            if let new = made[old] { marks[i] = new; continue }
            var s = palette[Int(old)]
            change(&s)
            let new = index(of: s)
            made[old] = new
            marks[i] = new
        }
        if palette.count > 64 { compact() }
    }
    /// Whether all of a range has something; for a menu's tick.
    public func all(_ range: Range<Int>, _ test: (Style) -> Bool) -> Bool {
        guard !range.isEmpty else { return false }
        return runs(in: max(0, range.lowerBound)..<min(length, range.upperBound)).allSatisfy { test($0.style) }
    }
    /// Forgets styles that no character has any more.
    private mutating func compact() {
        var used: [Int32: Int32] = [:], kept: [Style] = []
        for i in marks.indices {
            if let k = used[marks[i]] { marks[i] = k; continue }
            let k = Int32(kept.count)
            kept.append(palette[Int(marks[i])])
            used[marks[i]] = k
            marks[i] = k
        }
        palette = kept.isEmpty ? [.plain] : kept
    }

    // MARK: Paragraphs

    /// Where each paragraph is, without its line break.
    public var paragraphRanges: [Range<Int>] {
        var out: [Range<Int>] = [], start = 0, i = 0
        for u in string.utf16 {
            if u == 10 { out.append(start..<i); start = i + 1 }
            i += 1
        }
        out.append(start..<i)
        return out
    }
    public func paragraphIndex(at offset: Int) -> Int {
        var n = 0, i = 0
        for u in string.utf16 { if i >= offset { break }; if u == 10 { n += 1 }; i += 1 }
        return n
    }
    /// Those that some text touches.
    public func paragraphIndexes(_ range: Range<Int>) -> ClosedRange<Int> { paragraphIndex(at: range.lowerBound)...paragraphIndex(at: range.upperBound) }
    public mutating func setParagraphs(_ indexes: ClosedRange<Int>, _ change: (inout Paragraph) -> Void) {
        for i in indexes where paragraphs.indices.contains(i) {
            change(&paragraphs[i])
            paragraphs[i].indent = max(0, min(Paragraph.deepest, paragraphs[i].indent))
        }
    }
    public mutating func setParagraph(_ index: Int, _ p: Paragraph) { if paragraphs.indices.contains(index) { paragraphs[index] = p } }

    // MARK: Changing

    /// Follows a change of the plain text, which `new` holds afterwards: from `start` to `oldEnd`
    /// was replaced by what is now up to `newEnd`. New characters get `style`, new paragraphs go on
    /// as the one where the change began.
    public mutating func follow(_ new: String, start: Int, oldEnd: Int, newEnd: Int, style: Style) {
        let old = string.utf16
        let removed = old.count >= oldEnd ? Array(old[old.index(old.startIndex, offsetBy: start)..<old.index(old.startIndex, offsetBy: oldEnd)]) : Array(old.dropFirst(start))
        let units = new.utf16, inserted = Array(units[units.index(units.startIndex, offsetBy: start)..<units.index(units.startIndex, offsetBy: newEnd)])
        let first = paragraphIndex(at: start), gone = removed.reduce(0) { $1 == 10 ? $0 + 1 : $0 }, added = inserted.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        let k = index(of: style)
        marks.replaceSubrange(start..<min(marks.count, oldEnd), with: repeatElement(k, count: inserted.count))
        if gone > 0 || added > 0 {
            let kept = paragraphs[first]
            paragraphs.replaceSubrange(first...min(paragraphs.count - 1, first + gone), with: [kept] + Array(repeating: kept.next, count: added))
        }
        string = new
        if palette.count > 64 { compact() }
    }
    /// A part, with its styles, as for copying.
    public func slice(_ range: Range<Int>) -> RichText {
        let range = max(0, range.lowerBound)..<min(length, max(range.lowerBound, range.upperBound))
        let units = string.utf16
        var out = RichText()
        out.string = String(units[units.index(units.startIndex, offsetBy: range.lowerBound)..<units.index(units.startIndex, offsetBy: range.upperBound)]) ?? ""
        out.palette = palette
        out.marks = Array(marks[range])
        let ps = paragraphIndexes(range)
        out.paragraphs = Array(paragraphs[ps])
        out.compact()
        return out
    }
    /// Puts other text in place of a range, keeping its styles. Its first paragraph takes the style of the
    /// one it comes into, unless it brings whole paragraphs.
    public mutating func replace(_ range: Range<Int>, with other: RichText) {
        let range = max(0, range.lowerBound)..<min(length, max(range.lowerBound, range.upperBound))
        let units = Array(string.utf16)
        let first = paragraphIndex(at: range.lowerBound), last = paragraphIndex(at: range.upperBound)
        let atStart = range.lowerBound == 0 || units[range.lowerBound - 1] == 10
        let new = String(utf16CodeUnits: units[..<range.lowerBound] + Array(other.string.utf16) + units[range.upperBound...], count: units.count - range.count + other.length)
        let map = other.palette.map { index(of: $0) }
        marks.replaceSubrange(range, with: other.marks.map { map[Int($0)] })
        var ps = other.paragraphs
        // Text without a line break takes on the paragraph it is put in.
        if ps.count == 1 || !atStart { ps[0] = paragraphs[first] }
        paragraphs.replaceSubrange(first...last, with: ps)
        string = new
        if palette.count > 64 { compact() }
    }
    public mutating func insert(_ other: RichText, at offset: Int) { replace(offset..<offset, with: other) }
    /// One paragraph by itself, with its style.
    public func paragraph(_ i: Int) -> RichText {
        var out = slice(paragraphRanges[i])
        out.paragraphs = [paragraphs[i]]
        return out
    }
    /// Paragraphs one after another, each keeping its own style.
    public static func joined(_ parts: [RichText]) -> RichText {
        guard var out = parts.first else { return RichText() }
        for part in parts.dropFirst() {
            out.string += "\n" + part.string
            let map = part.palette.map { out.index(of: $0) }
            out.marks.append(0)
            out.marks += part.marks.map { map[Int($0)] }
            out.paragraphs += part.paragraphs
        }
        out.compact()
        return out
    }

    /// The text, styles and all, in a form to keep.
    public var stored: Stored {
        var copy = self
        copy.compact()
        var runs: [[Int]] = []
        for r in copy.runs(in: 0..<copy.length) { runs.append([r.range.count, Int(copy.marks[r.range.lowerBound])]) }
        return Stored(text: copy.string, styles: copy.palette, runs: runs, paragraphs: copy.paragraphs)
    }
    public init(_ stored: Stored) {
        self.init(stored.text)
        palette = stored.styles.isEmpty ? [.plain] : stored.styles
        var at = 0
        for r in stored.runs where r.count == 2 {
            let end = min(length, at + max(0, r[0])), k = Int32(max(0, min(palette.count - 1, r[1])))
            for i in at..<end { marks[i] = k }
            at = end
        }
        if stored.paragraphs.count == paragraphs.count { paragraphs = stored.paragraphs }
    }
    public struct Stored: Codable, Equatable, Sendable {
        public var text: String, styles: [Style], runs: [[Int]], paragraphs: [Paragraph]
    }
}

extension RichText: Codable {
    public init(from d: Decoder) throws { self.init(try Stored(from: d)) }
    public func encode(to e: Encoder) throws { try stored.encode(to: e) }
}

extension RichText.Style {
    public var withoutLink: RichText.Style { var s = self; s.link = nil; return s }
}
