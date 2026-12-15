import Foundation
import LarkspurLanguage
import LarkspurPages

/// A part of a message (RFC 2045), read only as far as it is looked at.
public final class Part {
    public let heads: [(name: String, value: String)]
    public let type: String, parameters: [String: String], children: [Part]
    let bytes: [UInt8], range: Range<Int>

    init(_ bytes: [UInt8], _ range: Range<Int>, depth: Int = 0, usual: String = "text/plain", budget: Budget = Budget()) {
        self.bytes = bytes
        var at = range.lowerBound, lines: [(String, [UInt8])] = []
        // The head ends with an empty line.
        while at < range.upperBound {
            var end = at
            while end < range.upperBound, bytes[end] != 10 { end += 1 }
            var stop = end
            if stop > at, bytes[stop - 1] == 13 { stop -= 1 }
            let line = bytes[at..<stop], isOver = stop == at
            if !isOver, line.first == 0x20 || line.first == 9, !lines.isEmpty { if lines[lines.count - 1].1.count < 200_000 { lines[lines.count - 1].1 += line } } else if !isOver {
                guard let colon = line.firstIndex(of: 0x3a), colon > at, line[at..<colon].allSatisfy({ $0 > 0x20 && $0 < 0x7f }) else {
                    if lines.isEmpty, line.starts(with: Array("From ".utf8)) { at = end + 1; continue }
                    // No head at all.
                    break
                }
                lines.append((String(decoding: line[at..<colon], as: UTF8.self).lowercased(), Array(line[(colon + 1)...])))
            }
            at = min(end + 1, range.upperBound)
            if isOver { break }
        }
        heads = lines.map { ($0.0, Charset.decode(Data($0.1), looksInside: false).trimmingCharacters(in: .whitespacesAndNewlines)) }
        self.range = at..<range.upperBound
        let (type, parameters) = heads.first { $0.name == "content-type" }.map { HeadWords.parameters($0.value) } ?? (usual, [:])
        self.type = type.contains("/") ? type : usual
        self.parameters = parameters
        guard self.type.hasPrefix("multipart/"), depth < 24, let mark = parameters["boundary"], !mark.isEmpty else { children = []; return }
        var parts: [Part] = []
        for r in Self.split(bytes, self.range, Array("--".utf8) + Array(mark.utf8)) where budget.left > 0 {
            budget.left -= 1
            parts.append(Part(bytes, r, depth: depth + 1, usual: self.type == "multipart/digest" ? "message/rfc822" : "text/plain", budget: budget))
        }
        children = parts
    }
    final class Budget { var left = 2000 }
    /// What is between the lines with the mark.
    private static func split(_ b: [UInt8], _ r: Range<Int>, _ mark: [UInt8]) -> [Range<Int>] {
        var out: [Range<Int>] = [], start: Int?
        b.withUnsafeBufferPointer { p in
            var at = r.lowerBound
            while at < r.upperBound {
                let end = memchr(p.baseAddress! + at, 10, r.upperBound - at).map { UnsafeRawPointer($0) - UnsafeRawPointer(p.baseAddress!) } ?? r.upperBound
                if at + mark.count <= end, p[at] == 0x2d, mark.indices.allSatisfy({ p[at + $0] == mark[$0] }) {
                    var rest = at + mark.count
                    let isLast = rest + 1 < r.upperBound && p[rest] == 0x2d && p[rest + 1] == 0x2d
                    if isLast { rest += 2 }
                    while rest < end, p[rest] == 0x20 || p[rest] == 9 || p[rest] == 13 { rest += 1 }
                    if rest == end {
                        // The line break before the mark belongs to it.
                        if let s = start { var e = at; if e > s, p[e - 1] == 10 { e -= 1; if e > s, p[e - 1] == 13 { e -= 1 } }; out.append(s..<max(s, e)) }
                        start = isLast ? nil : min(end + 1, r.upperBound)
                        if isLast { return }
                    }
                }
                at = end + 1
            }
            // It was cut off.
            if let s = start, s < r.upperBound { out.append(s..<r.upperBound) }
        }
        return out
    }
    public func head(_ name: String) -> String? { heads.first { $0.name == name }?.value }
    public var size: Int { range.count }
    private var coding: String { (head("content-transfer-encoding") ?? "").lowercased().split(whereSeparator: { $0 == ";" || $0.isWhitespace }).first.map(String.init) ?? "" }
    public var data: Data {
        switch coding {
        case "base64": Coding.base64(bytes[range])
        case "quoted-printable": Coding.quoted(bytes[range])
        default: Data(bytes[range])
        }
    }
    public var text: String { Charset.decode(data, hint: parameters["charset"], looksInside: type == "text/html").replacingOccurrences(of: "\r\n", with: "\n") }
    private var disposition: (value: String, rest: [String: String]) { head("content-disposition").map(HeadWords.parameters) ?? ("", [:]) }
    public var contentID: String? { head("content-id").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) } }
    /// A name for the file, without anything that leads elsewhere.
    public var fileName: String {
        var n = disposition.rest["filename"] ?? parameters["name"] ?? ""
        if n.isEmpty, type == "message/rfc822" { n = (Part(bytes, range).head("subject").map(HeadWords.decode) ?? tr("Message")).prefix(80) + ".eml" }
        if n.isEmpty { n = (type.hasPrefix("image/") ? tr("Picture") : type == "text/calendar" ? tr("Invitation") : tr("Attachment")) + "." + Self.ending(type) }
        return Self.safe(n)
    }
    public static func safe(_ name: String) -> String {
        var n = String(name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) }.map(Character.init))
        n = n.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? tr("Attachment")
        n = n.trimmingCharacters(in: .whitespaces)
        while n.hasPrefix(".") { n.removeFirst() }
        while n.utf8.count > 200 { let dot = n.lastIndex(of: "."), end = dot.map { String(n[$0...].prefix(12)) } ?? ""; n = String(n.prefix(n.count - end.count - 10)) + end }
        return n.isEmpty ? tr("Attachment") : n
    }
    private static func ending(_ type: String) -> String {
        ["image/jpeg": "jpg", "image/png": "png", "image/gif": "gif", "image/webp": "webp", "image/heic": "heic", "image/svg+xml": "svg", "application/pdf": "pdf", "text/html": "html", "text/plain": "txt", "text/calendar": "ics", "text/vcard": "vcf", "application/zip": "zip"][type] ?? "bin"
    }
    /// Meant to be kept as a file, rather than to be read in place.
    var isFile: Bool {
        if !children.isEmpty || type.hasPrefix("multipart/") { return false }
        if disposition.value == "attachment" { return true }
        if type == "text/plain" || type == "text/html" { return disposition.value == "inline" && disposition.rest["filename"] != nil && type == "text/html" }
        return true
    }
    /// With all that is in it.
    var all: [Part] { [self] + children.flatMap(\.all) }
}

/// A message, as it came.
public final class Message {
    public let root: Part
    /// A piece of it can be read too, such as the first few thousand bytes.
    public init(_ data: Data) { let b = [UInt8](data); root = Part(b, 0..<b.count) }
    public func head(_ name: String) -> String? { root.head(name) }
    private func addresses(_ name: String) -> [Address] { root.heads.filter { $0.name == name }.flatMap { Address.list($0.value) } }
    public private(set) lazy var subject = HeadWords.decode(head("subject") ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    public private(set) lazy var from = addresses("from").first ?? addresses("sender").first ?? Address(email: "")
    public private(set) lazy var to = addresses("to")
    public private(set) lazy var cc = addresses("cc")
    public private(set) lazy var bcc = addresses("bcc")
    public private(set) lazy var replyTo = addresses("reply-to")
    public private(set) lazy var date = head("date").flatMap(MailDate.read)
    public private(set) lazy var id = Self.ids(head("message-id") ?? "").first ?? ""
    /// Those that it goes on from, the oldest first.
    public private(set) lazy var references: [String] = {
        var out = Self.ids(head("references") ?? "")
        for i in Self.ids(head("in-reply-to") ?? "") where !out.contains(i) { out.append(i) }
        return Array(out.suffix(60))
    }()
    static func ids(_ text: String) -> [String] {
        var out: [String] = [], rest = text[...]
        while let a = rest.firstIndex(of: "<"), let b = rest[a...].firstIndex(of: ">") { let i = rest[rest.index(after: a)..<b].filter { !$0.isWhitespace }; if !i.isEmpty { out.append(i) }; rest = rest[rest.index(after: b)...] }
        return out
    }
    /// Where to write to so that no more come: a web address or a mail address.
    public var unsubscribe: (web: String?, mail: String?, isOneClick: Bool) {
        guard let h = head("list-unsubscribe") else { return (nil, nil, false) }
        let all = Self.ids(h)
        return (all.first { $0.lowercased().hasPrefix("https://") }, all.first { $0.lowercased().hasPrefix("mailto:") }, head("list-unsubscribe-post")?.lowercased().contains("one-click") ?? false)
    }

    /// What is to be read, one after the other. Of several forms of the same the best one is taken.
    public private(set) lazy var bodies: [Part] = Self.readable(root)
    private static func readable(_ p: Part) -> [Part] {
        if p.children.isEmpty { return p.isFile || !["text/html", "text/plain"].contains(p.type) ? [] : [p] }
        if p.type == "multipart/alternative" {
            let forms = p.children.map(readable)
            return forms.last { $0.contains { $0.type == "text/html" && $0.size > 0 } } ?? forms.last { !$0.isEmpty } ?? []
        }
        if p.type == "multipart/related" { return p.children.lazy.map(readable).first { !$0.isEmpty } ?? [] }
        return p.children.flatMap(readable)
    }
    /// Pictures and the like that the text shows by a name.
    public private(set) lazy var inline: [String: Part] = Dictionary(root.all.compactMap { p in p.children.isEmpty ? p.contentID.map { ($0, p) } : nil }, uniquingKeysWith: { a, _ in a })
    public private(set) lazy var files: [Part] = {
        let html = bodies.filter { $0.type == "text/html" }.map(\.text).joined()
        return root.all.filter { p in
            guard p.children.isEmpty, p.isFile, !bodies.contains(where: { $0 === p }) else { return false }
            if ["application/pgp-signature", "application/pkcs7-signature", "application/x-pkcs7-signature"].contains(p.type) { return false }
            // What can be seen in the text is not listed again.
            if let id = p.contentID, !id.isEmpty, p.type.hasPrefix("image/"), html.contains("cid:" + id) { return false }
            return true
        }
    }()
    /// The words alone, for answers, for finding, and for a first look.
    public private(set) lazy var text: String = {
        func plain(_ p: Part) -> String { p.type == "text/html" ? PlainText.from(p.text) : p.text }
        let parts = bodies.map(plain).filter { !$0.allSatisfy(\.isWhitespace) }
        return parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }()
    /// The first words, without what is quoted.
    public var preview: String {
        var out = "", hadQuote = false
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix(">") { hadQuote = true; continue }
            if l == "--" || l == "-- " || l.allSatisfy({ "-_=*".contains($0) }) { if hadQuote || !out.isEmpty { break }; continue }
            out += (out.isEmpty ? "" : " ") + l
            if out.count > 240 { break }
        }
        let junk: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x034F, 0xFEFF, 0xAD, 0x2007, 0x61C, 0x180E]
        return String(String(String.UnicodeScalarView(out.unicodeScalars.filter { !junk.contains($0.value) })).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(240))
    }
}

/// HTML without anything but its words.
public enum PlainText {
    public static func from(_ html: String) -> String {
        let root = HTMLParser.parse(html)
        var out = ""
        func line() { while out.last == " " { out.removeLast() }; if !out.isEmpty, out.last != "\n" { out += "\n" } }
        func gap() { line(); if !out.isEmpty, !out.hasSuffix("\n\n") { out += "\n" } }
        func walk(_ e: Element, _ quote: Int, _ isPre: Bool, _ depth: Int) {
            guard depth < 400, out.count < 2_000_000 else { return }
            for n in e.children {
                switch n {
                case .text(let t):
                    if isPre { out += t } else {
                        for c in t { if c.isWhitespace { if let l = out.last, l != " ", l != "\n" { out += " " } } else { out.append(c) } }
                    }
                case .element(let c):
                    switch c.name {
                    case "style", "script", "head", "title", "template": break
                    case "br": while out.last == " " { out.removeLast() }; out += "\n"
                    case "img": if let a = c["alt"], !a.allSatisfy(\.isWhitespace), a.count < 100 { out += a }
                    case "p", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "dl", "table", "hr", "figure": gap(); walk(c, quote, isPre, depth + 1); gap()
                    case "blockquote":
                        gap()
                        let start = out.endIndex
                        walk(c, quote + 1, isPre, depth + 1)
                        let inner = out[start...].trimmingCharacters(in: .whitespacesAndNewlines)
                        out.removeSubrange(start...)
                        out += inner.components(separatedBy: "\n").map { $0.hasPrefix(">") ? ">" + $0 : "> " + $0 }.joined(separator: "\n")
                        gap()
                    case "pre": gap(); walk(c, quote, true, depth + 1); gap()
                    case "li": line(); out += "• "; walk(c, quote, isPre, depth + 1); line()
                    case "div", "tr", "section", "article", "header", "footer", "center", "dt", "dd", "address", "form": line(); walk(c, quote, isPre, depth + 1); line()
                    case "td", "th": walk(c, quote, isPre, depth + 1); if let l = out.last, l != " ", l != "\n" { out += " " }
                    default: walk(c, quote, isPre, depth + 1)
                    }
                }
            }
        }
        walk(root, 0, false, 0)
        return out.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n").replacingOccurrences(of: "\n\n\n", with: "\n\n").replacingOccurrences(of: "\n\n\n", with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Words as a page, with what is quoted set apart and addresses as links.
    public static func page(_ text: String) -> String {
        var out = "", depth = 0
        for line in text.trimmingCharacters(in: .newlines).components(separatedBy: "\n") {
            var rest = Substring(line), d = 0
            while rest.first == ">" { d += 1; rest = rest.dropFirst(); if rest.first == " " { rest = rest.dropFirst() } }
            while depth < min(d, 12) { out += "<blockquote type=cite>"; depth += 1 }
            while depth > min(d, 12) { out += "</blockquote>"; depth -= 1 }
            // Space at the start and several spaces stay as they are.
            out += "<div>" + (rest.isEmpty ? "<br>" : linked(String(rest))) + "</div>"
        }
        return "<div style=\"white-space:pre-wrap\">" + out + String(repeating: "</blockquote>", count: depth) + "</div>"
    }
    static func escape(_ s: some StringProtocol) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    private static let addresses = try! NSRegularExpression(pattern: #"\b(https?://|www\.)[^\s<>"“”«»]+|\b(mailto:)?[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+"#, options: .caseInsensitive)
    private static func linked(_ line: String) -> String {
        guard line.contains("://") || line.contains("@") || line.lowercased().contains("www."), line.utf16.count < 20_000 else { return escape(line) }
        let ns = line as NSString
        var out = "", at = 0
        for m in addresses.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            var s = ns.substring(with: m.range)
            // A full stop after it is the end of the sentence.
            while let l = s.last, ".,;:!?'".contains(l) || l == ")" && !s.contains("(") || l == "]" && !s.contains("[") { s.removeLast() }
            guard s.count > 3 else { continue }
            out += escape(ns.substring(with: NSRange(location: at, length: m.range.location - at)))
            let low = s.lowercased(), href = low.hasPrefix("www.") ? "http://" + s : low.hasPrefix("http") || low.hasPrefix("mailto:") ? s : "mailto:" + s
            out += "<a href=\"\(escape(href))\">\(escape(s))</a>"
            at = m.range.location + (s as NSString).length
        }
        return out + escape(ns.substring(from: at))
    }
}

/// Dates as they are in mail (RFC 5322), also those that are written a little wrong.
public enum MailDate {
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    public static func read(_ text: String) -> Date? {
        var text = text
        if let p = text.firstIndex(of: "(") { text = String(text[..<p]) }
        let words = text.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "-", with: " -").split(separator: " ").map(String.init)
        var day: Int?, month: Int?, year: Int?, time: [Int]?, zone = 0
        for w in words {
            let low = w.lowercased(), bare = w.hasPrefix("-") ? String(w.dropFirst()) : w
            if w.contains(":"), time == nil { time = w.split(separator: ":").map { Int($0.prefix(2)) ?? 0 } }
            else if let m = months.firstIndex(of: String(bare.lowercased().prefix(3))), month == nil, bare.count >= 3, !bare.contains(where: \.isNumber) { month = m + 1 }
            else if time != nil, w.hasPrefix("+") || w.hasPrefix("-"), bare.count >= 4 || w.hasPrefix("+"), let n = Int(bare.hasPrefix("+") ? String(bare.dropFirst()) : bare), bare.count <= 5 { zone = (n / 100 * 60 + n % 100) * (w.hasPrefix("-") ? -60 : 60); if year != nil { break } }
            else if let n = Int(bare) { if day == nil { day = n } else if year == nil { year = n < 50 && bare.count <= 2 ? 2000 + n : n < 1000 ? 1900 + n : n } }
            else if time != nil { zone = ["est": -5, "edt": -4, "cst": -6, "cdt": -5, "mst": -7, "mdt": -6, "pst": -8, "pdt": -7][low].map { $0 * 3600 } ?? zone }
        }
        guard let day, let month, let year, (1...31).contains(day), (1970...9999).contains(year) else { return nil }
        let t = (time ?? []) + [0, 0, 0]
        guard t[0] < 25, t[1] < 61, t[2] < 62, abs(zone) < 86400 else { return nil }
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (year, month, day, t[0], t[1], t[2])
        var g = Calendar(identifier: .gregorian)
        g.timeZone = TimeZone(secondsFromGMT: 0)!
        return g.date(from: c).map { $0.addingTimeInterval(-Double(zone)) }
    }
    public static func write(_ date: Date, zone: TimeZone = .current) -> String {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = zone
        let c = g.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date), s = zone.secondsFromGMT(for: date) / 60
        let m = months[c.month! - 1].capitalized, d = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][c.weekday! - 1]
        return "\(d), \(c.day!) \(m) \(c.year!) " + String(format: "%02d:%02d:%02d %@%02d%02d", c.hour!, c.minute!, c.second!, s < 0 ? "-" : "+", abs(s) / 60, abs(s) % 60)
    }
}

/// A message that is being written.
public struct Draft: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable { public var name: String, type: String, data: Data; public init(name: String, type: String, data: Data) { (self.name, self.type, self.data) = (name, type, data) } }
    public var from = Address(email: ""), to: [Address] = [], cc: [Address] = [], bcc: [Address] = [], subject = "", text = "", files: [File] = []
    /// The message that is answered.
    public var answers = "", references: [String] = []
    public var id = ""
    public init() {}
    public var recipients: [Address] { var seen = Set<String>(); return (to + cc + bcc).filter { seen.insert($0.email.lowercased()).inserted } }

    public static func newID(_ email: String) -> String { UUID().uuidString.lowercased() + "@" + (email.split(separator: "@").last.map(String.init) ?? "localhost") }
    /// As it goes on its way. Those who get it in secret are only in what is kept here.
    public func data(date: Date = Date(), showsHidden: Bool) -> Data {
        func list(_ name: String, _ all: [Address]) -> String { all.isEmpty ? "" : name + ": " + all.map(\.head).joined(separator: ",\r\n ") + "\r\n" }
        func clean(_ s: String) -> String { s.filter { !$0.isNewline && $0 != "\0" } }
        var h = list("From", [from]) + list("To", to) + list("Cc", cc) + (showsHidden ? list("Bcc", bcc) : "")
        h += "Subject: " + HeadWords.encode(subject) + "\r\nDate: " + MailDate.write(date) + "\r\nMessage-ID: <" + clean(id) + ">\r\n"
        if !answers.isEmpty { h += "In-Reply-To: <\(clean(answers))>\r\nReferences: " + references.map { "<\(clean($0))>" }.joined(separator: "\r\n ") + "\r\n" }
        h += "MIME-Version: 1.0\r\nUser-Agent: Larkspur Mail\r\n"
        let isPlain = text.utf8.allSatisfy { $0 < 0x7f } && text.components(separatedBy: "\n").allSatisfy { $0.utf8.count < 78 && !$0.hasPrefix("From ") && $0.last != " " }
        let words = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: \(isPlain ? "7bit" : "quoted-printable")\r\n\r\n" + (isPlain ? text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n") : Coding.toQuoted(text)) + "\r\n"
        guard !files.isEmpty else { return Data((h + words).utf8) }
        let mark = "=_" + UUID().uuidString.lowercased()
        var out = Data((h + "Content-Type: multipart/mixed;\r\n boundary=\"\(mark)\"\r\n\r\n--\(mark)\r\n" + words).utf8)
        for f in files {
            let n = Part.safe(f.name), isASCII = n.utf8.allSatisfy { $0 < 0x7f && $0 != 0x22 }
            let coded = n.utf8.map { b in (0x30...0x39).contains(b) || (0x41...0x5a).contains(b) || (0x61...0x7a).contains(b) || b == 0x2e || b == 0x2d || b == 0x5f ? String(UnicodeScalar(b)) : String(format: "%%%02X", b) }.joined()
            let type = f.type.contains("/") && f.type.allSatisfy { $0.isASCII && !$0.isWhitespace && $0 != ";" } && !f.type.hasPrefix("multipart/") && !f.type.hasPrefix("message/") ? f.type : "application/octet-stream"
            out += Data("--\(mark)\r\nContent-Type: \(type)\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment;\r\n \(isASCII ? "filename=\"\(n)\"" : "filename*=utf-8''\(coded)")\r\n\r\n".utf8)
            out += Data(Coding.toBase64(f.data).utf8)
        }
        return out + Data("--\(mark)--\r\n".utf8)
    }
    /// One that was begun before.
    public init(_ m: Message) {
        (from, to, cc, bcc, subject, text) = (m.from, m.to, m.cc, m.bcc, m.subject, m.text)
        files = m.files.map { File(name: $0.fileName, type: $0.type, data: $0.data) }
        answers = Message.ids(m.head("in-reply-to") ?? "").first ?? ""
        references = m.references
        id = m.id
    }

    // MARK: Answering

    public static func quote(_ m: Message, _ intro: String) -> String {
        "\n\n" + intro + "\n\n" + m.text.components(separatedBy: "\n").map { $0.hasPrefix(">") ? ">" + $0 : $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") + "\n"
    }
    /// `mine` are one's own addresses, which need no copy.
    public static func answer(_ m: Message, toAll: Bool, mine: Set<String>, intro: String) -> Draft {
        var d = Draft()
        let mine = Set(mine.map { $0.lowercased() }), isMine = mine.contains(m.from.email.lowercased())
        func others(_ a: [Address]) -> [Address] { a.filter { !mine.contains($0.email.lowercased()) } }
        // An answer to what one wrote oneself goes to the same people again.
        d.to = isMine ? m.to : m.replyTo.isEmpty ? [m.from] : m.replyTo
        if toAll {
            var seen = Set(d.to.map { $0.email.lowercased() })
            if !isMine { d.to += others(m.to).filter { seen.insert($0.email.lowercased()).inserted } }
            d.cc = others(m.cc).filter { seen.insert($0.email.lowercased()).inserted }
        }
        d.subject = Subject.isAnswer(m.subject) && !Subject.isForward(m.subject) ? m.subject : "Re: " + m.subject
        d.text = quote(m, intro)
        (d.answers, d.references) = (m.id, m.references.filter { $0 != m.id } + (m.id.isEmpty ? [] : [m.id]))
        return d
    }
    public static func forward(_ m: Message, dateText: String) -> Draft {
        var d = Draft()
        d.subject = Subject.isForward(m.subject) ? m.subject : "Fwd: " + m.subject
        func line(_ n: String, _ v: String) -> String { v.isEmpty ? "" : "\(n): \(v)\n" }
        d.text = "\n\n" + tr("Begin forwarded message:") + "\n\n" + line(tr("From", context: "mail"), m.from.text) + line(tr("Subject", context: "mail"), m.subject) + line(tr("Date", context: "mail"), dateText)
            + line(tr("To", context: "mail"), m.to.map(\.text).joined(separator: ", ")) + line(tr("Cc", context: "mail"), m.cc.map(\.text).joined(separator: ", ")) + "\n" + m.text + "\n"
        d.files = m.files.map { File(name: $0.fileName, type: $0.type, data: $0.data) }
        return d
    }
}
extension Subject {
    static func isForward(_ s: String) -> Bool { let w = s.lowercased().prefix { $0.isLetter }; return ["fwd", "fw", "wg", "tr", "rv", "enc", "vl", "vb", "doorst"].contains(String(w)) && isAnswer(s) }
}
