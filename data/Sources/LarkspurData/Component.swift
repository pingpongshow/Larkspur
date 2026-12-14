import Foundation

/// A line of an iCalendar or vCard file: a name, parameters and a value.
public struct Property: Equatable, Sendable {
    public var name: String, parameters: [(name: String, values: [String])], value: String
    /// Some programs put it before names that belong together: "item1.TEL".
    public var group = ""
    public init(_ name: String, _ value: String, _ parameters: [(String, [String])] = [], group: String = "") {
        (self.name, self.value, self.parameters, self.group) = (name.uppercased(), value, parameters.map { ($0.0.uppercased(), $0.1) }, group)
    }
    public static func == (a: Property, b: Property) -> Bool {
        a.name == b.name && a.value == b.value && a.group == b.group && a.parameters.count == b.parameters.count && zip(a.parameters, b.parameters).allSatisfy { $0.name == $1.name && $0.values == $1.values }
    }
    public func parameter(_ name: String) -> String? { parameters.first { $0.name == name }?.values.first }
    /// All values of a parameter that may come several times, in lower case.
    public func kinds(_ name: String = "TYPE") -> [String] { parameters.filter { $0.name == name }.flatMap(\.values).flatMap { $0.split(separator: ",").map { $0.lowercased() } } }
    public mutating func set(_ name: String, _ value: String?) {
        parameters.removeAll { $0.name == name }
        if let value { parameters.append((name, [value])) }
    }

    /// The value as people read it.
    public var text: String {
        get { Self.unescape(value) }
        set { value = Self.escape(newValue) }
    }
    public static func escape(_ text: String) -> String {
        var out = ""
        for c in text.replacingOccurrences(of: "\r\n", with: "\n") {
            switch c { case "\\": out += "\\\\"; case ",": out += "\\,"; case ";": out += "\\;"; case "\n": out += "\\n"; default: out.append(c) }
        }
        return out
    }
    public static func unescape(_ text: some StringProtocol) -> String {
        var out = "", isEscaped = false
        for c in text {
            if isEscaped { out.append(c == "n" || c == "N" ? "\n" : c); isEscaped = false } else if c == "\\" { isEscaped = true } else { out.append(c) }
        }
        return out
    }
    /// The parts of a value such as a name or an address, which may be empty.
    public static func split(_ value: String, at separator: Character) -> [String] {
        var out = [""], isEscaped = false
        for c in value {
            if isEscaped { out[out.count - 1] += "\\" + String(c); isEscaped = false } else if c == "\\" { isEscaped = true } else if c == separator { out.append("") } else { out[out.count - 1].append(c) }
        }
        return out.map(unescape)
    }

    init?(line: String) {
        var rest = line[...]
        guard let end = rest.firstIndex(where: { $0 == ":" || $0 == ";" }), end != rest.startIndex else { return nil }
        let full = rest[..<end]
        if let dot = full.lastIndex(of: ".") { (group, name) = (String(full[..<dot]), full[full.index(after: dot)...].uppercased()) } else { name = full.uppercased() }
        parameters = []
        rest = rest[end...]
        while rest.first == ";" {
            rest = rest.dropFirst()
            let stop = rest.firstIndex { "=;:".contains($0) } ?? rest.endIndex
            let key = rest[..<stop].uppercased()
            rest = rest[stop...]
            // Old vCards have a kind without its name: "TEL;HOME:".
            guard rest.first == "=" else { parameters.append(("TYPE", [key])); continue }
            rest = rest.dropFirst()
            var values: [String] = []
            while true {
                if rest.first == "\"" {
                    rest = rest.dropFirst()
                    let close = rest.firstIndex(of: "\"") ?? rest.endIndex
                    values.append(String(rest[..<close]))
                    rest = close == rest.endIndex ? rest[close...] : rest[rest.index(after: close)...]
                } else {
                    let close = rest.firstIndex { ",;:".contains($0) } ?? rest.endIndex
                    values.append(String(rest[..<close]))
                    rest = rest[close...]
                }
                guard rest.first == "," else { break }
                rest = rest.dropFirst()
            }
            parameters.append((key, values))
        }
        guard rest.first == ":" else { return nil }
        value = String(rest.dropFirst())
        // Old vCards of phones have their text in this form.
        if parameter("ENCODING")?.uppercased() == "QUOTED-PRINTABLE" {
            value = Self.escape(Self.quoted(value, isLatin: parameter("CHARSET")?.uppercased().hasPrefix("ISO-8859") == true)).replacingOccurrences(of: "\\;", with: ";")
            set("ENCODING", nil)
            set("CHARSET", nil)
        }
    }
    private static func quoted(_ text: String, isLatin: Bool) -> String {
        var bytes: [UInt8] = [], all = Array(text.utf8)[...]
        while let c = all.popFirst() {
            if c == 61, all.count >= 2, let n = UInt8(String(decoding: all.prefix(2), as: UTF8.self), radix: 16) { bytes.append(n); all = all.dropFirst(2) } else { bytes.append(c) }
        }
        return isLatin ? String(bytes: bytes, encoding: .isoLatin1) ?? "" : String(decoding: bytes, as: UTF8.self)
    }
    var line: String {
        var out = (group.isEmpty ? "" : group + ".") + name
        for (key, values) in parameters { out += ";\(key)=" + values.map { value in value.contains(where: { ",;:".contains($0) }) ? "\"\(value.replacingOccurrences(of: "\"", with: ""))\"" : value.replacingOccurrences(of: "\"", with: "") }.joined(separator: ",") }
        // A break in here would start another line.
        return out + ":" + value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "\\n")
    }
}

/// What lies between BEGIN and END. Everything in it is kept, also what no app
/// here knows, so that nothing gets lost on the way to a server and back.
public struct Component: Equatable, Sendable {
    public var name: String, properties: [Property], children: [Component]
    public init(_ name: String, _ properties: [Property] = [], _ children: [Component] = []) { (self.name, self.properties, self.children) = (name.uppercased(), properties, children) }

    public subscript(_ name: String) -> Property? {
        get { properties.first { $0.name == name } }
        set {
            let i = properties.firstIndex { $0.name == name }
            if let newValue { if let i { properties[i] = newValue } else { properties.append(newValue) } } else { properties.removeAll { $0.name == name } }
        }
    }
    public func all(_ name: String) -> [Property] { properties.filter { $0.name == name } }
    public func text(_ name: String) -> String { self[name]?.text ?? "" }
    /// An empty text takes it away. Parameters, such as the language, stay.
    public mutating func setText(_ name: String, _ text: String) {
        if text.isEmpty { self[name] = nil } else if var old = self[name] { if old.text != text { old.text = text; self[name] = old } } else { self[name] = Property(name, Property.escape(text)) }
    }

    /// All that a file has at its outermost level.
    public static func parse(_ text: String) -> [Component] {
        var lines: [String] = []
        let all = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        for line in all {
            if line.first == " " || line.first == "\t", !lines.isEmpty { lines[lines.count - 1] += line.dropFirst() }
            else if let last = lines.last, last.hasSuffix("="), last.uppercased().contains("ENCODING=QUOTED-PRINTABLE") { lines[lines.count - 1] = last.dropLast() + String(line) }
            else { lines.append(String(line)) }
        }
        var out: [Component] = [], open: [Component] = []
        for line in lines {
            guard let property = Property(line: line) else { continue }
            if property.name == "BEGIN" { open.append(Component(property.value.trimmingCharacters(in: .whitespaces))) }
            else if property.name == "END" {
                // One that was forgotten ends with the one around it.
                let name = property.value.trimmingCharacters(in: .whitespaces).uppercased()
                guard open.contains(where: { $0.name == name }) else { continue }
                while let last = open.popLast() {
                    if open.isEmpty { out.append(last) } else { open[open.count - 1].children.append(last) }
                    if last.name == name { break }
                }
            } else if !open.isEmpty { open[open.count - 1].properties.append(property) }
        }
        return out
    }
    /// Lines are no longer than 75 bytes; longer ones go on in the next.
    public var written: String {
        var out = ""
        write(&out)
        return out
    }
    private func write(_ out: inout String) {
        out += "BEGIN:\(name)\r\n"
        for property in properties {
            var count = 0
            for c in property.line.unicodeScalars {
                let size = UTF8.width(c)
                if count + size > 75 { out += "\r\n "; count = 1 }
                out.unicodeScalars.append(c)
                count += size
            }
            out += "\r\n"
        }
        children.forEach { $0.write(&out) }
        out += "END:\(name)\r\n"
    }
}
