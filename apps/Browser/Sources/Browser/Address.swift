import Foundation

/// What the user writes into the address field, and how an address is shown.
enum Address {
    struct Engine { let name: String, search: String, suggest: String? }
    static let engines = [
        Engine(name: "DuckDuckGo", search: "https://duckduckgo.com/?q=%@", suggest: "https://duckduckgo.com/ac/?type=list&q=%@"),
        Engine(name: "Google", search: "https://www.google.com/search?q=%@", suggest: "https://suggestqueries.google.com/complete/search?client=firefox&q=%@"),
        Engine(name: "Bing", search: "https://www.bing.com/search?q=%@", suggest: "https://api.bing.com/osjson.aspx?query=%@"),
        Engine(name: "Ecosia", search: "https://www.ecosia.org/search?q=%@", suggest: "https://ac.ecosia.org/autocomplete?type=list&q=%@"),
        Engine(name: "Wikipedia", search: "https://en.wikipedia.org/w/index.php?search=%@", suggest: "https://en.wikipedia.org/w/api.php?action=opensearch&search=%@"),
    ]
    static func engine(_ name: String) -> Engine { engines.first { $0.name == name } ?? engines[0] }
    static func fill(_ pattern: String, _ words: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return pattern.replacingOccurrences(of: "%@", with: words.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }

    enum Meaning: Equatable {
        case address(String)
        case search(String)
        case nothing
    }
    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "view-source"]

    /// An address, or words to search for. In doubt it is a search, which can't lead to a
    /// wrong place.
    static func meaning(of text: String) -> Meaning {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .nothing }
        if let colon = text.firstIndex(of: ":") {
            let scheme = text[..<colon].lowercased(), rest = text[text.index(after: colon)...]
            // A script from the clipboard would run as the page that is open.
            if scheme == "javascript" { return .search(text) }
            if schemes.contains(scheme), !rest.isEmpty, rest.hasPrefix("//") || !["http", "https", "file"].contains(scheme) { return .address(text.contains(" ") && scheme != "data" ? text.replacingOccurrences(of: " ", with: "%20") : text) }
        }
        if text.hasPrefix("/"), !text.contains(where: \.isNewline), FileManager.default.fileExists(atPath: text) { return .address(URL(fileURLWithPath: text).absoluteString) }
        let place = text.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? ""
        guard !place.isEmpty, text.first != "/", text.first != "?", !place.contains(where: \.isWhitespace), !place.contains("@") || place.contains(":") else { return .search(text) }
        if place.contains(where: \.isWhitespace) || text.contains(" ") && !text.contains("/") { return .search(text) }
        return isHost(place) ? .address((isLocal(place) ? "http://" : "https://") + text.replacingOccurrences(of: " ", with: "%20")) : .search(text)
    }
    private static func parts(_ place: String) -> (host: String, port: String?) {
        let place = place.split(separator: "@").last.map(String.init) ?? place
        if place.hasPrefix("["), let end = place.firstIndex(of: "]") {
            let rest = place[place.index(after: end)...]
            return (String(place[...end]), rest.hasPrefix(":") ? String(rest.dropFirst()) : rest.isEmpty ? nil : "?")
        }
        let all = place.split(separator: ":", omittingEmptySubsequences: false)
        return all.count == 2 ? (String(all[0]), String(all[1])) : all.count == 1 ? (place, nil) : (place, "?")
    }
    private static func isHost(_ place: String) -> Bool {
        let (host, port) = parts(place)
        if let port { guard let n = Int(port), (1...65535).contains(n) else { return false } }
        if host.lowercased() == "localhost" { return true }
        if host.hasPrefix("["), host.hasSuffix("]") { return host.contains(":") && host.dropFirst().dropLast().allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }) else { return false }
        let numbers = labels.compactMap { Int($0) }
        if numbers.count == labels.count { return labels.count == 4 && numbers.allSatisfy { (0...255).contains($0) } }
        // "3.5" or "report.2" is no place; the last part of a name has letters only.
        let end = labels.last!
        return end.count >= 2 && (end.allSatisfy(\.isLetter) || end.hasPrefix("xn--"))
    }
    /// In the same house, where there is hardly ever a certificate.
    static func isLocal(_ place: String) -> Bool {
        let host = parts(place).host.lowercased(), n = host.split(separator: ".").compactMap { Int($0) }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.hasPrefix("[") { return true }
        return n.count == 4 && (n[0] == 10 || n[0] == 127 || n[0] == 192 && n[1] == 168 || n[0] == 172 && (16...31).contains(n[1]) || n[0] == 169 && n[1] == 254)
    }

    /// What is shown while nobody edits it: the name of the site.
    static func short(_ address: String) -> String {
        guard let url = URLComponents(string: address) else { return address }
        guard let host = url.host, !host.isEmpty else { return address == "about:blank" ? "" : url.scheme == "file" ? (url.path as NSString).lastPathComponent : address }
        let name = host.hasPrefix("www.") && host.dropFirst(4).contains(".") ? String(host.dropFirst(4)) : host
        return name + (url.port.map { ":\($0)" } ?? "")
    }
    /// The same thing for editing: without what nobody writes.
    static func long(_ address: String) -> String {
        var text = address == "about:blank" ? "" : address
        if text.hasPrefix("https://"), text.hasSuffix("/"), text.dropFirst(8).filter({ $0 == "/" }).count == 1 { text.removeLast() }
        return text
    }
    static func isSecure(_ address: String) -> Bool { address.hasPrefix("https://") }
}
