import Foundation
import LarkspurKit

/// Rules from CSS, as far as they matter for text that is read: no scripts, no movement, nothing that is loaded.
public final class StyleSheet {
    struct Simple {
        var name: Substring?, id: Substring?, classes: [Substring] = [], attributes: [(name: String, how: Character, value: String)] = []
        var isFirst = false, isLast = false, isLink = false, isRoot = false, nth: (step: Int, at: Int)?
        var not: [Simple] = []

        func matches(_ e: Element) -> Bool {
            if let name, e.name != name { return false }
            if let id, e["id"].map({ $0 != id }) ?? true { return false }
            for c in classes where !e.classes.contains(c) { return false }
            for a in attributes {
                guard let v = e[a.name] else { return false }
                switch a.how {
                case "=": if v.caseInsensitiveCompare(a.value) != .orderedSame { return false }
                case "~": if !v.split(separator: " ").contains(where: { $0 == a.value }) { return false }
                case "|": if v != a.value, !v.hasPrefix(a.value + "-") { return false }
                case "^": if a.value.isEmpty || !v.hasPrefix(a.value) { return false }
                case "$": if a.value.isEmpty || !v.hasSuffix(a.value) { return false }
                case "*": if a.value.isEmpty || !v.contains(a.value) { return false }
                default: break
                }
            }
            if isFirst, e.index != 0 { return false }
            if isLast, e.index + 1 != e.parent?.elementCount { return false }
            if isLink, e.name != "a" || e["href"] == nil { return false }
            if isRoot, e.parent != nil { return false }
            if let nth {
                let n = e.index + 1 - nth.at
                if nth.step == 0 ? n != 0 : n % nth.step != 0 || n / nth.step < 0 { return false }
            }
            return !not.contains { $0.matches(e) }
        }
        var weight: Int { (id != nil ? 10000 : 0) + (classes.count + attributes.count + (isFirst || isLast || isLink || isRoot || nth != nil ? 1 : 0)) * 100 + (name != nil ? 1 : 0) + not.reduce(0) { $0 + $1.weight } }
    }
    /// The last one comes first. `how` is how it belongs to the one before it.
    struct Selector {
        var parts: [(simple: Simple, how: Character)]
        var weight: Int { parts.reduce(0) { $0 + $1.simple.weight } }
        func matches(_ e: Element) -> Bool { parts[0].simple.matches(e) && follows(e, 0) }
        private func follows(_ e: Element, _ i: Int) -> Bool {
            guard i + 1 < parts.count else { return true }
            let next = parts[i + 1].simple
            switch parts[i].how {
            case ">": return e.parent.map { next.matches($0) && follows($0, i + 1) } ?? false
            case "+": return StyleSheet.before(e).map { next.matches($0) && follows($0, i + 1) } ?? false
            case "~":
                var b = StyleSheet.before(e)
                while let x = b { if next.matches(x), follows(x, i + 1) { return true }; b = StyleSheet.before(x) }
                return false
            default:
                var p = e.parent
                while let x = p { if next.matches(x), follows(x, i + 1) { return true }; p = x.parent }
                return false
            }
        }
    }
    private static func before(_ e: Element) -> Element? { e.index > 0 ? e.parent?.elements.first { $0.index == e.index - 1 } : nil }

    struct Declaration { var name: String, value: String, isImportant: Bool }
    struct Rule { var selector: Selector, declarations: [Declaration], weight: Int, order: Int }

    private var byID: [Substring: [Rule]] = [:], byClass: [Substring: [Rule]] = [:], byName: [Substring: [Rule]] = [:], others: [Rule] = []
    private var count = 0
    private static let most = 20000
    public init() {}

    /// `width` is how wide the page is, as some rules are only for small screens.
    public func add(_ css: String, width: Double = 800, isDark: Bool = false) {
        var s = Scanner(css)
        read(&s, width, isDark, 0)
    }
    private func read(_ s: inout Scanner, _ width: Double, _ isDark: Bool, _ depth: Int) {
        while true {
            s.skipSpace()
            guard let c = s.peek else { return }
            if c == 0x7d { s.next(); if depth > 0 { return }; continue }
            if c == 0x3c || c == 0x2d, s.skip("<!--") || s.skip("-->") { continue }
            if c == 0x40 {
                let head = s.text(until: [0x7b, 0x3b])
                guard s.peek == 0x7b else { s.next(); continue }
                s.next()
                let lower = head.lowercased()
                if lower.hasPrefix("@media"), Self.applies(String(lower.dropFirst(6)), width, isDark), depth < 8 { read(&s, width, isDark, depth + 1) }
                else if lower.hasPrefix("@supports"), depth < 8 { read(&s, width, isDark, depth + 1) }
                else { s.skipBlock() }
                continue
            }
            let head = s.text(until: [0x7b, 0x7d])
            guard s.peek == 0x7b else { continue }
            s.next()
            let inside = s.text(until: [0x7d])
            s.next()
            let declarations = Self.declarations(inside)
            guard !declarations.isEmpty else { continue }
            for one in Self.split(head, at: ",") {
                guard count < Self.most, let selector = Self.selector(one) else { continue }
                count += 1
                let rule = Rule(selector: selector, declarations: declarations, weight: selector.weight, order: count), last = selector.parts[0].simple
                if let id = last.id { byID[id, default: []].append(rule) }
                else if let c = last.classes.first { byClass[c, default: []].append(rule) }
                else if let n = last.name { byName[n, default: []].append(rule) }
                else { others.append(rule) }
            }
        }
    }

    /// Those for an element, with the ones that count most at the end.
    func rules(for e: Element) -> [Rule] {
        var out = others.filter { $0.selector.matches(e) }
        if let r = byName[Substring(e.name)] { out += r.filter { $0.selector.matches(e) } }
        if !byClass.isEmpty { for c in e.classes { if let r = byClass[c] { out += r.filter { $0.selector.matches(e) } } } }
        if !byID.isEmpty, let id = e["id"], let r = byID[Substring(id)] { out += r.filter { $0.selector.matches(e) } }
        return out.count < 2 ? out : out.sorted { ($0.weight, $0.order) < ($1.weight, $1.order) }
    }

    static func applies(_ query: String, _ width: Double, _ isDark: Bool) -> Bool {
        split(query, at: ",").contains { one in
            var q = one.trimmingCharacters(in: .whitespacesAndNewlines), isNot = false
            if q.hasPrefix("not ") { isNot = true; q.removeFirst(4) }
            if q.hasPrefix("only ") { q.removeFirst(5) }
            let fits = q.components(separatedBy: " and ").allSatisfy { part in
                let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.hasPrefix("(") { return p.isEmpty || p == "all" || p == "screen" }
                let d = p.trimmingCharacters(in: CharacterSet(charactersIn: "() ")).split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard d.count == 2 else { return false }
                let n = Double(d[1].prefix { $0.isNumber || $0 == "." }).map { d[1].hasSuffix("em") ? $0 * 16 : $0 } ?? 0
                switch d[0] {
                case "max-width", "max-device-width": return width <= n
                case "min-width", "min-device-width": return width >= n
                case "prefers-color-scheme": return d[1] == (isDark ? "dark" : "light")
                case "orientation": return d[1] == "landscape"
                default: return false
                }
            }
            return fits != isNot
        }
    }

    // MARK: Parsing

    struct Scanner {
        let d: [UInt8]
        var at = 0
        init(_ s: String) { d = Array(s.utf8) }
        var peek: UInt8? { at < d.count ? d[at] : nil }
        mutating func next() { at = min(d.count, at + 1) }
        mutating func skip(_ s: String) -> Bool { let u = Array(s.utf8); guard at + u.count <= d.count, Array(d[at..<at + u.count]) == u else { return false }; at += u.count; return true }
        mutating func skipSpace() {
            while at < d.count {
                if d[at] <= 0x20 { at += 1 } else if isComment { skipComment() } else { return }
            }
        }
        private var isComment: Bool { d[at] == 0x2f && at + 1 < d.count && d[at + 1] == 0x2a }
        private mutating func skipComment() {
            at += 2
            while at < d.count, !(d[at] == 0x2a && at + 1 < d.count && d[at + 1] == 0x2f) { at += 1 }
            at = min(d.count, at + 2)
        }
        /// Up to one of these that is in no text in quotation marks and no brackets.
        mutating func text(until ends: [UInt8]) -> String {
            var out: [UInt8] = [], depth = 0
            while at < d.count {
                let c = d[at]
                if isComment { skipComment(); continue }
                if depth == 0, ends.contains(c) { break }
                if c == 0x5c, at + 1 < d.count { out.append(c); out.append(d[at + 1]); at += 2; continue }
                if c == 0x22 || c == 0x27 {
                    let start = at
                    at += 1
                    while at < d.count, d[at] != c, d[at] != 0x0a { at += d[at] == 0x5c ? 2 : 1 }
                    at = min(d.count, at + 1)
                    out += d[start..<at]
                    continue
                }
                if c == 0x28 { depth += 1 } else if c == 0x29 { depth = max(0, depth - 1) }
                out.append(c); at += 1
            }
            return String(decoding: out, as: UTF8.self)
        }
        mutating func skipBlock() {
            var depth = 1
            while depth > 0, at < d.count { _ = text(until: [0x7b, 0x7d]); if peek == 0x7b { depth += 1 } else { depth -= 1 }; next() }
        }
    }
    /// Not within brackets or quotation marks.
    static func split(_ s: String, at separator: Character) -> [String] {
        var out: [String] = [], part = "", depth = 0, quote: Character?
        for c in s {
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
            if quote == nil, depth <= 0, separator == " " ? c.isWhitespace : c == separator { if !part.isEmpty || separator != " " { out.append(part) }; part = "" } else { part.append(c) }
        }
        if !part.isEmpty || separator != " " { out.append(part) }
        return out
    }
    static func declarations(_ text: String) -> [Declaration] {
        var s = Scanner(text), out: [Declaration] = []
        while s.peek != nil {
            let one = s.text(until: [0x3b])
            s.next()
            guard let colon = one.firstIndex(of: ":") else { continue }
            let name = one[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = one[one.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines), isImportant = false
            if let mark = value.lastIndex(of: "!"), value[mark...].dropFirst().trimmingCharacters(in: .whitespaces).lowercased() == "important" { isImportant = true; value = value[..<mark].trimmingCharacters(in: .whitespaces) }
            if !name.isEmpty, !value.isEmpty { out.append(Declaration(name: name, value: value, isImportant: isImportant)) }
        }
        return out
    }
    static func selector(_ text: String) -> Selector? {
        var parts: [(simple: Simple, how: Character)] = [], how: Character = " "
        let c = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var i = 0
        while i < c.count {
            var wasSpace = false
            while i < c.count, c[i].isWhitespace || ">+~".contains(c[i]) { if !c[i].isWhitespace { how = c[i] } else { wasSpace = true }; i += 1 }
            _ = wasSpace
            guard i < c.count, let simple = simple(c, &i) else { return nil }
            if !parts.isEmpty { parts[0].how = how }
            parts.insert((simple, " "), at: 0)
            how = " "
        }
        // Each one says how it belongs to the next in this order, which is the one before it.
        return parts.isEmpty || parts.count > 12 ? nil : Selector(parts: zip(parts.indices, parts).map { i, p in (p.simple, i + 1 < parts.count ? parts[i + 1].how : " ") })
    }
    private static func simple(_ c: [Character], _ i: inout Int) -> Simple? {
        var out = Simple(), any = false
        func word() -> String {
            var w = ""
            while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "-" || c[i] == "_" || c[i] == "\\" || !c[i].isASCII { if c[i] == "\\" { i += 1; guard i < c.count else { break } }; w.append(c[i]); i += 1 }
            return w
        }
        while i < c.count, !c[i].isWhitespace, !">+~".contains(c[i]) {
            any = true
            switch c[i] {
            case "*": i += 1
            case "#": i += 1; out.id = Substring(word())
            case ".": i += 1; let w = word(); if w.isEmpty { return nil }; out.classes.append(Substring(w))
            case "[":
                guard let end = c[i...].firstIndex(of: "]") else { return nil }
                let inside = String(c[(i + 1)..<end])
                i = end + 1
                if let eq = inside.firstIndex(of: "=") {
                    var name = String(inside[..<eq]), how: Character = "="
                    if let l = name.last, "~|^$*".contains(l) { how = l; name.removeLast() }
                    let value = inside[inside.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    out.attributes.append((name.trimmingCharacters(in: .whitespaces).lowercased().components(separatedBy: "|").last!, how, value))
                } else { out.attributes.append((inside.trimmingCharacters(in: .whitespaces).lowercased(), " ", "")) }
            case ":":
                i += 1
                if i < c.count, c[i] == ":" { return nil }
                let w = word().lowercased()
                var argument = ""
                if i < c.count, c[i] == "(" {
                    guard let end = c[i...].firstIndex(of: ")") else { return nil }
                    argument = String(c[(i + 1)..<end]).trimmingCharacters(in: .whitespaces).lowercased(); i = end + 1
                }
                switch w {
                case "first-child": out.isFirst = true
                case "last-child": out.isLast = true
                case "link", "any-link": out.isLink = true
                case "root": out.isRoot = true
                case "nth-child":
                    if argument == "odd" { out.nth = (2, 1) } else if argument == "even" { out.nth = (2, 0) }
                    else if let n = argument.firstIndex(of: "n") {
                        let a = argument[..<n].trimmingCharacters(in: .whitespaces), b = argument[argument.index(after: n)...].replacingOccurrences(of: " ", with: "")
                        guard let step = a.isEmpty || a == "+" ? 1 : a == "-" ? -1 : Int(a), let at = b.isEmpty ? 0 : Int(b) else { return nil }
                        out.nth = (step, at)
                    } else if let n = Int(argument) { out.nth = (0, n) } else { return nil }
                case "not":
                    var k = 0
                    let inner = Array(argument)
                    guard !inner.isEmpty, let s = simple(inner, &k), k == inner.count else { return nil }
                    out.not.append(s)
                default: return nil // Such as “:hover”, which is never so.
                }
            case "|": i += 1; out.name = nil
            default:
                let w = word().lowercased()
                if w.isEmpty { return nil }
                out.name = w == "body" || w != "html" ? Substring(w) : "html"
            }
        }
        return any ? out : nil
    }
}
