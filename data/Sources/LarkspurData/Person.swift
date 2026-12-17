import Foundation
import LarkspurLanguage

/// A card of somebody. It writes vCard 3, which all servers and programs read,
/// and keeps what it does not know.
public struct Person: Equatable, Sendable {
    public private(set) var card: Component
    public init?(_ card: Component) { guard card.name == "VCARD" else { return nil }; self.card = card }
    public init(uid: String = UUID().uuidString) { card = Component("VCARD", [Property("VERSION", "3.0"), Property("PRODID", "-//Larkspur//Larkspur//EN"), Property("UID", uid)]) }
    public static func all(in text: String) -> [Person] {
        Component.parse(text).compactMap { card in
            guard var one = Person(card) else { return nil }
            if one.uid.isEmpty { one.card["UID"] = Property("UID", UUID().uuidString) }
            // Version 2.1 cannot be put on a server.
            if one.card.text("VERSION") == "2.1" { one.card["VERSION"] = Property("VERSION", "3.0") }
            return one
        }
    }
    public var uid: String { card.text("UID") }
    public var isVersion4: Bool { card.text("VERSION").hasPrefix("4") }
    /// To be written into a file. Changes get their time.
    public var written: String { card.written }
    public mutating func touch(_ now: Date = Date()) { card["REV"] = Property("REV", Moment(now, zone: TimeZone(secondsFromGMT: 0)!).value) }

    // MARK: The name

    private func part(_ i: Int) -> String { let all = Property.split(card["N"]?.value ?? "", at: ";"); return all.indices.contains(i) ? all[i].replacingOccurrences(of: ",", with: " ") : "" }
    private mutating func setPart(_ i: Int, _ text: String) {
        let old = full
        var all = Property.split(card["N"]?.value ?? "", at: ";")
        while all.count < 5 { all.append("") }
        all[i] = text
        card["N"] = Property("N", all.map(Property.escape).joined(separator: ";"))
        // The whole name follows, unless it says something else.
        if card.text("FN").isEmpty || card.text("FN") == old { card["FN"] = Property("FN", Property.escape(full)) }
    }
    public var family: String { get { part(0) } set { setPart(0, newValue) } }
    public var given: String { get { part(1) } set { setPart(1, newValue) } }
    public var middle: String { get { part(2) } set { setPart(2, newValue) } }
    public var prefix: String { get { part(3) } set { setPart(3, newValue) } }
    public var suffix: String { get { part(4) } set { setPart(4, newValue) } }
    public var nickname: String { get { card.text("NICKNAME") } set { card.setText("NICKNAME", newValue) } }
    public var company: String {
        get { Property.split(card["ORG"]?.value ?? "", at: ";").first ?? "" }
        set {
            let old = full
            var all = Property.split(card["ORG"]?.value ?? "", at: ";")
            all[0] = newValue
            card["ORG"] = all.allSatisfy(\.isEmpty) ? nil : Property("ORG", all.map(Property.escape).joined(separator: ";"))
            if card.text("FN").isEmpty || card.text("FN") == old { card["FN"] = Property("FN", Property.escape(full)) }
        }
    }
    public var title: String { get { card.text("TITLE") } set { card.setText("TITLE", newValue) } }
    public var note: String { get { card.text("NOTE") } set { card.setText("NOTE", newValue) } }
    public var isCompany: Bool {
        get { card.text("X-ABSHOWAS").uppercased() == "COMPANY" || card.text("KIND").lowercased() == "org" || family.isEmpty && given.isEmpty && !company.isEmpty }
        set { card["X-ABSHOWAS"] = newValue ? Property("X-ABSHOWAS", "COMPANY") : nil }
    }
    private var full: String {
        let name = [prefix, given, middle, family, suffix].filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? company : name
    }
    /// What to call them, never empty.
    public var name: String {
        if isCompany, !company.isEmpty { return company }
        for text in [full, card.text("FN"), nickname, company, emails.first?.value ?? "", phones.first?.value ?? ""] where !text.trimmingCharacters(in: .whitespaces).isEmpty { return text }
        return tr("No Name")
    }
    /// What they are sorted by.
    public func key(familyFirst: Bool = true) -> String {
        if isCompany || family.isEmpty && given.isEmpty { return name }
        return (familyFirst ? [family, given] : [given, family]).filter { !$0.isEmpty }.joined(separator: " ")
    }
    public var initials: String {
        if isCompany { return name.first.map { String($0).uppercased() } ?? "" }
        let out = [given, family].compactMap(\.first).map(String.init).joined()
        return (out.isEmpty ? name.first.map(String.init) ?? "" : out).uppercased()
    }

    // MARK: How to reach them

    /// A number, an address or the like, with what it is for.
    public struct Way: Equatable, Sendable {
        public var label: String, value: String
        /// The line it came from keeps what is not shown.
        fileprivate var source: Property?
        public init(_ label: String, _ value: String) { (self.label, self.value) = (label, value) }
        public static func == (a: Way, b: Way) -> Bool { a.label == b.label && a.value == b.value }
    }
    /// Some address books write labels of one's own into a line beside it: "item1.X-ABLabel:_$!<Anniversary>!$_".
    private func label(_ p: Property) -> String {
        if p.name == "X-SOCIALPROFILE" || p.name == "IMPP" && p.group.isEmpty {
            // The service: "x-twitter", "TYPE=twitter" or the scheme of the address.
            let service = p.kinds().first { !["pref", "home", "work", "other", "internet"].contains($0) }
                ?? p.parameter("X-SERVICE-TYPE")?.lowercased()
                ?? (p.name == "IMPP" ? Property.unescape(p.value).split(separator: ":").first.map { String($0).lowercased() } : nil)
            if let service, !service.isEmpty { return service.hasPrefix("x-") ? String(service.dropFirst(2)) : service }
            return "other"
        }
        if !p.group.isEmpty, let own = card.properties.first(where: { $0.group == p.group && $0.name == "X-ABLABEL" })?.text {
            return own.hasPrefix("_$!<") ? own.dropFirst(4).replacingOccurrences(of: ">!$_", with: "").lowercased() : own
        }
        let kinds = p.kinds()
        for (kind, label) in [("iphone", "mobile"), ("cell", "mobile"), ("main", "main"), ("pager", "pager")] where kinds.contains(kind) { return label }
        if kinds.contains("fax") { return kinds.contains("work") ? "work fax" : "home fax" }
        return ["home", "work", "school"].first(where: kinds.contains) ?? "other"
    }
    private func ways(_ name: String) -> [Way] {
        card.all(name).map { p in
            var way = Way(label(p), name == "URL" || name == "IMPP" ? Property.unescape(p.value) : p.text)
            if name == "TEL", way.value.lowercased().hasPrefix("tel:") { way.value = String(way.value.dropFirst(4)) }
            way.source = p
            return way
        }
    }
    private mutating func set(_ name: String, _ ways: [Way], value: (Way) -> String) {
        let first = card.properties.firstIndex { $0.name == name } ?? card.properties.count
        let old = card.all(name), kept = Set(ways.compactMap { way in way.source.flatMap { old.contains($0) && label($0) == way.label ? $0.group : nil } })
        // The labels beside the lines that go.
        let gone = Set(old.map(\.group)).subtracting(kept).subtracting([""])
        var used = Set(card.properties.map(\.group)), lines: [Property] = []
        for way in ways where !way.value.trimmingCharacters(in: .whitespaces).isEmpty {
            if var same = way.source, old.contains(same), label(same) == way.label { same.value = value(way); lines.append(same); continue }
            var new = Property(name, value(way))
            if name == "X-SOCIALPROFILE" || name == "IMPP" {
                if way.label != "other" { new.parameters = [("TYPE", [way.label])] }
                lines.append(new)
                continue
            }
            switch way.label {
            case "mobile": new.parameters = [("TYPE", ["CELL"])]
            case "home", "work", "main", "pager", "school": new.parameters = [("TYPE", [way.label.uppercased()])]
            case "home fax", "work fax": new.parameters = [("TYPE", [String(way.label.prefix(4)).uppercased()]), ("TYPE", ["FAX"])]
            case "other", "": break
            default:
                var n = 1
                while used.contains("item\(n)") { n += 1 }
                new.group = "item\(n)"
                used.insert(new.group)
                lines.append(new)
                // Apple's own labels are written as Apple writes them, so that its apps show them in their language.
                let apple = ["anniversary", "mother", "father", "parent", "brother", "sister", "child", "friend", "spouse", "partner", "assistant", "manager"]
                lines.append(Property("X-ABLABEL", apple.contains(way.label) ? "_$!<\(way.label.capitalized)>!$_" : Property.escape(way.label), group: new.group))
                continue
            }
            lines.append(new)
        }
        card.properties.removeAll { $0.name == name || $0.name == "X-ABLABEL" && gone.contains($0.group) }
        card.properties.insert(contentsOf: lines, at: min(first, card.properties.count))
    }
    public var phones: [Way] { get { ways("TEL") } set { set("TEL", newValue) { Property.escape($0.value) } } }
    public var emails: [Way] { get { ways("EMAIL") } set { set("EMAIL", newValue) { Property.escape($0.value) } } }
    public var pages: [Way] { get { ways("URL") } set { set("URL", newValue) { $0.value } } }
    /// "mother: Ann Park", as Apple's address books write them.
    public var related: [Way] { get { ways("X-ABRELATEDNAMES") } set { set("X-ABRELATEDNAMES", newValue) { Property.escape($0.value) } } }
    /// "twitter: https://x.com/ada"; the label is the service.
    public var profiles: [Way] { get { ways("X-SOCIALPROFILE") } set { set("X-SOCIALPROFILE", newValue) { $0.value } } }
    /// "xmpp:ada@example.org"; the label is the service.
    public var chats: [Way] { get { ways("IMPP") } set { set("IMPP", newValue) { $0.value } } }
    /// "she/her", as RFC 9554 has it.
    public var pronouns: String { get { card.text("PRONOUNS") } set { card.setText("PRONOUNS", newValue) } }
    /// Days other than the birthday, such as an anniversary.
    public var dates: [(label: String, day: Day)] {
        get { card.all("X-ABDATE").compactMap { p in Day(p).map { (label(p), $0) } } }
        set {
            set("X-ABDATE", newValue.map { Way($0.label, $0.day.text) }) { $0.value }
        }
    }

    public struct Address: Equatable, Sendable {
        public var street = "", city = "", region = "", code = "", country = ""
        public init(street: String = "", city: String = "", region: String = "", code: String = "", country: String = "") { (self.street, self.city, self.region, self.code, self.country) = (street, city, region, code, country) }
        public var isEmpty: Bool { [street, city, region, code, country].allSatisfy(\.isEmpty) }
        public var lines: [String] {
            let place = Self.codeFirst(country) ? [code, city, region].filter { !$0.isEmpty }.joined(separator: " ") : [city, [region, code].filter { !$0.isEmpty }.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: ", ")
            return (street.components(separatedBy: "\n") + [place, country]).filter { !$0.isEmpty }
        }
        /// In most of Europe the code stands before the city.
        static func codeFirst(_ country: String) -> Bool {
            !country.isEmpty && !["united states", "usa", "us", "united states of america", "canada", "australia", "united kingdom", "uk", "great britain", "ireland", "india", "new zealand"].contains(country.lowercased())
        }
    }
    public var addresses: [(label: String, value: Address)] {
        get {
            card.all("ADR").map { p in
                let all = Property.split(p.value, at: ";") + Array(repeating: "", count: 7)
                return (label(p), Address(street: [all[0], all[1], all[2]].filter { !$0.isEmpty }.joined(separator: "\n"), city: all[3], region: all[4], code: all[5], country: all[6]))
            }
        }
        set {
            let old = card.all("ADR"), before = addresses
            let ways = newValue.filter { !$0.value.isEmpty }.map { one -> Way in
                var way = Way(one.label, ["", "", one.value.street, one.value.city, one.value.region, one.value.code, one.value.country].map(Property.escape).joined(separator: ";"))
                if let i = before.firstIndex(where: { $0.label == one.label && $0.value == one.value }) { (way.source, way.value) = (old[i], old[i].value) }
                return way
            }
            set("ADR", ways) { $0.value }
        }
    }

    // MARK: Days and pictures

    /// The year is missing if nobody knows it: "--0412".
    public struct Day: Equatable, Sendable {
        public var year: Int?, month: Int, day: Int
        public init(year: Int? = nil, month: Int, day: Int) { (self.year, self.month, self.day) = (year, month, day) }
        /// As it is written in a card: "2026-04-12", or "--0412" without a year.
        public var text: String { year.map { String(format: "%04d-%02d-%02d", $0, month, day) } ?? String(format: "--%02d%02d", month, day) }
        /// From what `text` writes.
        public init?(_ text: String) { self.init(Property("X-ABDATE", text)) }
        init?(_ p: Property) {
            let text = p.value.prefix { $0 != "T" }, digits = text.filter(\.isNumber)
            if text.hasPrefix("--"), digits.count == 4, let n = Int(digits) { self.init(month: n / 100, day: n % 100) }
            else if digits.count == 8, let n = Int(digits) {
                // Some address books write a year that stands for none.
                let year = n / 10000
                self.init(year: p.parameter("X-APPLE-OMIT-YEAR") == String(year) ? nil : year, month: n / 100 % 100, day: n % 100)
            } else { return nil }
            guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        }
    }
    public var birthday: Day? {
        get { card["BDAY"].flatMap { Day($0) } }
        set {
            guard newValue != birthday else { return }
            card["BDAY"] = newValue.map { day in
                if let year = day.year { return Property("BDAY", String(format: "%04d-%02d-%02d", year, day.month, day.day)) }
                return isVersion4 ? Property("BDAY", String(format: "--%02d%02d", day.month, day.day)) : Property("BDAY", String(format: "1604-%02d-%02d", day.month, day.day), [("X-APPLE-OMIT-YEAR", ["1604"])])
            }
        }
    }
    /// Only pictures that are in the card: others would have to come from the internet.
    public var photo: Data? {
        get {
            guard let value = card["PHOTO"]?.value else { return nil }
            let text = value.hasPrefix("data:") ? value.range(of: "base64,").map { String(value[$0.upperBound...]) } : card["PHOTO"]!.parameter("VALUE")?.uppercased() == "URI" ? nil : value
            return text.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }.flatMap { $0.count > 8 ? $0 : nil }
        }
        set {
            card["PHOTO"] = newValue.map { data in
                let kind = data.first == 0x89 ? "PNG" : "JPEG"
                return isVersion4 ? Property("PHOTO", "data:image/\(kind.lowercased());base64,\(data.base64EncodedString())") : Property("PHOTO", data.base64EncodedString(), [("ENCODING", ["b"]), ("TYPE", [kind])])
            }
        }
    }

    // MARK: Groups

    /// Groups are cards with the members in them.
    public var isGroup: Bool { card.text("KIND").lowercased() == "group" || card.text("X-ADDRESSBOOKSERVER-KIND").lowercased() == "group" }
    public var members: [String] {
        get { (card.all("MEMBER") + card.all("X-ADDRESSBOOKSERVER-MEMBER")).map { $0.value.replacingOccurrences(of: "urn:uuid:", with: "") } }
        set {
            card.properties.removeAll { $0.name == "MEMBER" || $0.name == "X-ADDRESSBOOKSERVER-MEMBER" }
            card.properties += newValue.map { Property(isVersion4 ? "MEMBER" : "X-ADDRESSBOOKSERVER-MEMBER", "urn:uuid:" + $0) }
        }
    }
    public static func group(_ name: String) -> Person {
        var out = Person()
        out.card["N"] = Property("N", Property.escape(name) + ";;;;")
        out.card["FN"] = Property("FN", Property.escape(name))
        out.card["X-ADDRESSBOOKSERVER-KIND"] = Property("X-ADDRESSBOOKSERVER-KIND", "group")
        return out
    }
    public mutating func rename(_ name: String) {
        card["N"] = Property("N", Property.escape(name) + ";;;;")
        card["FN"] = Property("FN", Property.escape(name))
    }

    /// Whether all the words are somewhere in it.
    public func matches(_ words: String) -> Bool {
        let all = ([name, nickname, company, title, note, pronouns] + (phones + emails + pages + related + profiles + chats).map(\.value) + addresses.flatMap(\.value.lines)).joined(separator: "\n")
        let digits = phones.map { $0.value.filter(\.isNumber) }
        return words.split(separator: " ").allSatisfy { word in
            all.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil || word.allSatisfy { $0.isNumber || "+-()/".contains($0) } && { let n = word.filter(\.isNumber); return n.count > 2 && digits.contains { $0.contains(n) } }()
        }
    }
}
