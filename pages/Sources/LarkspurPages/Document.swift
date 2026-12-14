import Foundation

/// An element of a page, with what is in it.
public final class Element {
    public let name: String
    public internal(set) var attributes: [String: String]
    public internal(set) var children: [Node] = []
    public private(set) weak var parent: Element?
    /// Its place among the elements beside it.
    private(set) var index = 0
    var elementCount = 0
    lazy var classes: Set<Substring> = Set((attributes["class"] ?? "").split(whereSeparator: \.isWhitespace))

    init(_ name: String, _ attributes: [String: String] = [:]) { (self.name, self.attributes) = (name, attributes) }
    func add(_ e: Element) { e.parent = self; e.index = elementCount; elementCount += 1; children.append(.element(e)) }
    func add(_ text: String) { if !text.isEmpty { children.append(.text(text)) } }

    public var elements: [Element] { children.compactMap { if case .element(let e) = $0 { e } else { nil } } }
    public subscript(name: String) -> String? { attributes[name] }
    /// All text in it.
    public var text: String { children.reduce(into: "") { out, n in switch n { case .text(let t): out += t; case .element(let e): out += e.text } } }
    /// The first one of that name, in it or below.
    public func first(_ name: String) -> Element? {
        for e in elements { if e.name == name { return e }; if let f = e.first(name) { return f } }
        return nil
    }
    /// Takes out what is meant by `isMeant`, with all that is in it. Returns how many there were.
    public func prune(_ isMeant: (Element) -> Bool) -> Int {
        let had = children.count
        children.removeAll { if case .element(let e) = $0 { isMeant(e) } else { false } }
        return had - children.count + elements.reduce(0) { $0 + $1.prune(isMeant) }
    }
    public func all(_ name: String) -> [Element] { elements.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
}
public enum Node { case element(Element), text(String) }

/// Reads HTML as it is found in the wild, and XHTML. Whatever is wrong with it, something comes out.
public struct HTMLParser {
    /// Deeper ones are put beside each other, so that nobody can make the computer run out of memory.
    private static let deepest = 200
    private static let empty: Set = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    private static let raw: Set = ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"]
    /// These end a paragraph that was not ended.
    private static let blocks: Set = ["address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6",
                                      "header", "hgroup", "hr", "main", "menu", "nav", "ol", "p", "pre", "section", "summary", "table", "ul"]
    private static let inHead: Set = ["base", "link", "meta", "script", "style", "title", "noscript"]

    private let d: [UInt8], isXML: Bool
    private var at = 0, open: [Element]
    private let root = Element("html")

    /// The page, as an element with the name “html”.
    public static func parse(_ text: String, isXML: Bool = false) -> Element { var p = HTMLParser(text, isXML); p.run(); return p.root }
    private init(_ text: String, _ isXML: Bool) { d = Array(text.utf8); self.isXML = isXML; open = [root] }

    private var top: Element { open[open.count - 1] }
    private mutating func run() {
        while at < d.count {
            let start = at
            while at < d.count, d[at] != 0x3c { at += 1 }
            if at > start { text(Self.characters(d[start..<at])) }
            guard at < d.count else { break }
            tag()
        }
    }
    private mutating func text(_ t: String) {
        // Space between the parts of a table is none.
        if ["table", "tbody", "thead", "tfoot", "tr", "head", "colgroup"].contains(top.name), t.allSatisfy(\.isWhitespace) { return }
        if top.name == "head" { open.removeLast() }
        top.add(t)
    }
    private func matches(_ s: StaticString, at i: Int) -> Bool {
        guard i + s.utf8CodeUnitCount <= d.count else { return false }
        for k in 0..<s.utf8CodeUnitCount where d[i + k] | 0x20 != s.utf8Start[k] | 0x20 { return false }
        return true
    }
    private static func isName(_ c: UInt8) -> Bool { c > 0x20 && c != 0x2f && c != 0x3e && c != 0x3d }

    private mutating func tag() {
        let start = at
        at += 1
        guard at < d.count else { return top.add("<") }
        let c = d[at]
        if c == 0x21 {
            if matches("!--", at: at) {
                at += 3
                while at < d.count, !(d[at] == 0x2d && matches("-->", at: at)) { at += 1 }
                at = min(d.count, at + 3)
            } else if matches("![cdata[", at: at) {
                at += 8
                let from = at
                while at < d.count, !(d[at] == 0x5d && matches("]]>", at: at)) { at += 1 }
                text(String(decoding: d[from..<at], as: UTF8.self))
                at = min(d.count, at + 3)
            } else { skip() }
            return
        }
        if c == 0x3f { return skip() }
        let closes = c == 0x2f
        if closes { at += 1 }
        guard at < d.count, d[at] | 0x20 >= 0x61, d[at] | 0x20 <= 0x7a else {
            if closes { return skip() }
            return top.add("<")
        }
        let from = at
        while at < d.count, Self.isName(d[at]) { at += 1 }
        var name = String(decoding: d[from..<at], as: UTF8.self).lowercased()
        if let colon = name.lastIndex(of: ":"), isXML { name = String(name[name.index(after: colon)...]) }
        var attributes: [String: String] = [:], isAlone = false
        while at < d.count, d[at] != 0x3e {
            let c = d[at]
            if c <= 0x20 { at += 1; continue }
            if c == 0x2f { isAlone = at + 1 < d.count && d[at + 1] == 0x3e; at += 1; continue }
            let n = at
            at += 1
            while at < d.count, Self.isName(d[at]) { at += 1 }
            var key = String(decoding: d[n..<at], as: UTF8.self).lowercased()
            while at < d.count, d[at] <= 0x20 { at += 1 }
            var value = ""
            if at < d.count, d[at] == 0x3d {
                at += 1
                while at < d.count, d[at] <= 0x20 { at += 1 }
                guard at < d.count else { break }
                let q = d[at]
                if q == 0x22 || q == 0x27 {
                    let v = at + 1
                    at = v
                    while at < d.count, d[at] != q { at += 1 }
                    value = Self.characters(d[v..<at], isAttribute: true)
                    at = min(d.count, at + 1)
                } else {
                    let v = at
                    while at < d.count, d[at] > 0x20, d[at] != 0x3e { at += 1 }
                    value = Self.characters(d[v..<at], isAttribute: true)
                }
            }
            if isXML, key.hasPrefix("xlink:") || key.hasPrefix("epub:") { key = String(key.drop { $0 != ":" }.dropFirst()) }
            if attributes[key] == nil { attributes[key] = value }
        }
        // One that is never ended is not one.
        if at >= d.count, start > 0, !closes { at = d.count; return }
        at = min(d.count, at + 1)
        if closes { end(name) } else { begin(name, attributes, isAlone: isAlone && isXML || Self.empty.contains(name)) }
    }
    private mutating func skip() { while at < d.count, d[at] != 0x3e { at += 1 }; at = min(d.count, at + 1) }

    private mutating func begin(_ name: String, _ attributes: [String: String], isAlone: Bool) {
        if name == "html" { root.attributes.merge(attributes) { a, _ in a }; return }
        if name == "body", let body = root.elements.first(where: { $0.name == "body" }) { body.attributes.merge(attributes) { a, _ in a }; return }
        if !isXML {
            if top.name == "head", !Self.inHead.contains(name) { open.removeLast() }
            if Self.blocks.contains(name) { close("p", until: ["table", "td", "th", "button", "body", "html"]) }
            switch name {
            case "li": close("li", until: ["ul", "ol", "menu", "table", "td"])
            case "dt", "dd": close("dt", until: ["dl", "table", "td"]); close("dd", until: ["dl", "table", "td"])
            case "td", "th": close("td", until: ["tr", "table"]); close("th", until: ["tr", "table"])
                if ["table", "tbody", "thead", "tfoot"].contains(top.name) { push(Element("tr")) }
            case "tr": close("tr", until: ["table"])
            case "tbody", "thead", "tfoot": for n in ["tbody", "thead", "tfoot"] { close(n, until: ["table"]) }
            case "option": close("option", until: ["select"])
            case "a": close("a", until: ["td", "th", "table", "body"])
            default: break
            }
        }
        let e = Element(name, attributes)
        if isAlone { return top.add(e) }
        if !isXML, Self.raw.contains(name) {
            top.add(e)
            let from = at
            while at < d.count, !(d[at] == 0x3c && at + 1 < d.count && d[at + 1] == 0x2f && isEnd(of: name, at: at + 2)) { at += 1 }
            let inside = d[from..<at]
            e.add(name == "title" || name == "textarea" ? Self.characters(inside) : String(decoding: inside, as: UTF8.self))
            skip()
            return
        }
        push(e)
    }
    private func isEnd(of name: String, at i: Int) -> Bool {
        var k = i
        for c in name.utf8 { guard k < d.count, d[k] | 0x20 == c | 0x20 else { return false }; k += 1 }
        return k >= d.count || !Self.isName(d[k])
    }
    private mutating func push(_ e: Element) {
        if open.count >= Self.deepest { open.removeLast() }
        top.add(e)
        open.append(e)
    }
    private mutating func close(_ name: String, until: Set<String>) {
        for i in stride(from: open.count - 1, to: 0, by: -1) {
            if open[i].name == name { open.removeLast(open.count - i); return }
            if until.contains(open[i].name) { return }
        }
    }
    private mutating func end(_ name: String) {
        if name == "html" || name == "body" { return }
        if name == "br" { return top.add(Element("br")) }
        let isTable = ["table", "tbody", "thead", "tfoot", "tr", "td", "th"].contains(name)
        for i in stride(from: open.count - 1, to: 0, by: -1) {
            if open[i].name == name { open.removeLast(open.count - i); return }
            // What was begun outside of a cell can't be ended in it.
            if !isTable, !isXML, ["td", "th", "table"].contains(open[i].name) { return }
            if isTable, name != "table", open[i].name == "table" { return }
        }
    }

    // MARK: Characters

    static func characters(_ bytes: ArraySlice<UInt8>, isAttribute: Bool = false) -> String {
        guard bytes.contains(0x26) else { return String(decoding: bytes, as: UTF8.self) }
        var out: [UInt8] = [], i = bytes.startIndex
        out.reserveCapacity(bytes.count)
        let isLetter = { (c: UInt8) in c >= 0x30 && c <= 0x39 || c | 0x20 >= 0x61 && c | 0x20 <= 0x7a }
        while i < bytes.endIndex {
            guard bytes[i] == 0x26 else { out.append(bytes[i]); i += 1; continue }
            var k = i + 1
            if k < bytes.endIndex, bytes[k] == 0x23 {
                k += 1
                let isHex = k < bytes.endIndex && bytes[k] | 0x20 == 0x78
                if isHex { k += 1 }
                let from = k
                while k < bytes.endIndex, isLetter(bytes[k]), k - from < 10 { k += 1 }
                if let n = UInt32(String(decoding: bytes[from..<k], as: UTF8.self), radix: isHex ? 16 : 10) {
                    out += String(character(n)).utf8
                    i = k < bytes.endIndex && bytes[k] == 0x3b ? k + 1 : k
                    continue
                }
            } else {
                while k < bytes.endIndex, isLetter(bytes[k]), k - i < 34 { k += 1 }
                let name = String(decoding: bytes[(i + 1)..<k], as: UTF8.self)
                if k < bytes.endIndex, bytes[k] == 0x3b, let s = Entities.find(name) { out += s.utf8; i = k + 1; continue }
                // “&copy=1” in an address is not a sign.
                if !isAttribute || k >= bytes.endIndex || bytes[k] != 0x3d, let n = stride(from: name.count, to: 1, by: -1).map({ String(name.prefix($0)) }).first(where: Entities.bare.contains), !isAttribute || n == name, let s = Entities.find(n) {
                    out += s.utf8; i += 1 + n.utf8.count; continue
                }
            }
            out.append(0x26); i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
    private static let windows: [UInt32] = [0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178]
    private static func character(_ n: UInt32) -> Character {
        let n = (0x80...0x9f).contains(n) ? windows[Int(n - 0x80)] : n
        return n == 0 ? "\u{FFFD}" : Character(Unicode.Scalar(n) ?? "\u{FFFD}")
    }
}

/// Text in whatever characters it was written.
public enum Charset {
    /// `hint` is what came with it, such as in the head of a message.
    public static func decode(_ data: Data, hint: String? = nil, looksInside: Bool = true) -> String {
        let d = [UInt8](data)
        if d.starts(with: [0xef, 0xbb, 0xbf]) { return String(decoding: d.dropFirst(3), as: UTF8.self) }
        if d.starts(with: [0xff, 0xfe]) { return convert(Array(d.dropFirst(2)), "UTF-16LE") ?? "" }
        if d.starts(with: [0xfe, 0xff]) { return convert(Array(d.dropFirst(2)), "UTF-16BE") ?? "" }
        let name = hint.flatMap { $0.isEmpty ? nil : $0 } ?? (looksInside ? inside(d) : nil)
        if let text = String(validatingUTF8: d.map { CChar(bitPattern: $0) } + [0]), !d.contains(0), name == nil || usual(name!) == "UTF-8" || d.allSatisfy({ $0 < 0x80 }) && !usual(name!).hasPrefix("ISO-2022") && !usual(name!).hasPrefix("UTF") { return text }
        if let name, usual(name) != "UTF-8", let text = convert(d, usual(name)) { return text }
        if name != nil, usual(name!) == "UTF-8" { return String(decoding: d, as: UTF8.self) }
        return convert(d, "WINDOWS-1252") ?? String(decoding: d, as: UTF8.self)
    }
    private static func inside(_ d: [UInt8]) -> String? {
        let head = String(decoding: d.prefix(2048).map { $0 < 0x80 ? $0 : 0x3f }, as: UTF8.self).lowercased()
        for mark in ["charset=", "encoding="] {
            guard let r = head.range(of: mark) else { continue }
            let name = head[r.upperBound...].drop { $0 == "\"" || $0 == "'" || $0 == " " }.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" }
            // Nobody could have read this far if it were.
            if !name.isEmpty, !name.hasPrefix("utf-16") { return String(name) }
        }
        return nil
    }
    /// What is meant by a name, which is often more than it says.
    private static func usual(_ name: String) -> String {
        let n = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")).uppercased()
        switch n {
        case "UTF8", "UTF-8", "UNICODE-1-1-UTF-8": return "UTF-8"
        case "ISO-8859-1", "LATIN1", "ISO8859-1", "US-ASCII", "ASCII", "ANSI_X3.4-1968", "CP1252", "X-ANSI", "ISO_8859-1": return "WINDOWS-1252"
        case "ISO-8859-9": return "WINDOWS-1254"
        case "GB2312", "GBK", "X-GBK", "GB_2312-80": return "GB18030"
        case "SHIFT_JIS", "SHIFT-JIS", "SJIS", "X-SJIS": return "CP932"
        case "KS_C_5601-1987", "EUC-KR", "KS_C_5601": return "CP949"
        case "BIG5": return "BIG5-HKSCS"
        default: return n
        }
    }
    static func convert(_ d: [UInt8], _ name: String) -> String? {
        guard name.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7f && $0 != 0x2f }), let c = iconv_open("UTF-8", name), c != iconv_t(bitPattern: -1) else { return nil }
        defer { iconv_close(c) }
        var input = d.map { CChar(bitPattern: $0) }, out: [UInt8] = [], buffer = [CChar](repeating: 0, count: 16384)
        out.reserveCapacity(d.count * 2)
        input.withUnsafeMutableBufferPointer { input in
            var from = input.baseAddress, left = input.count
            while left > 0 {
                var written = 0, isWrong = false
                buffer.withUnsafeMutableBufferPointer { b in
                    var to = b.baseAddress, room = b.count
                    let r = iconv(c, &from, &left, &to, &room)
                    isWrong = r == Int.max || r == Int(bitPattern: UInt.max)
                    if isWrong, errno == E2BIG { isWrong = false }
                    written = b.count - room
                }
                out += buffer[0..<written].map { UInt8(bitPattern: $0) }
                if isWrong { out += [0xef, 0xbf, 0xbd]; if left > 0 { from = from.map { $0 + 1 }; left -= 1 } }
                else if written == 0 { break }
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
