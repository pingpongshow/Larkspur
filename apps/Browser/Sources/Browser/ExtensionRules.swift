import Foundation

/// The rules of an extension for what pages load (declarativeNetRequest), as rules of WebKit's
/// content blockers. WebKit applies its rules in order, and a rule that allows undoes those
/// before it: so they go from the least to the most important.
enum ExtensionRules {
    struct Converted { var json: String, count: Int, skipped: Int }

    /// `base` is where the extension's own files are, for redirecting to one of them.
    static func convert(_ rules: [[String: Any]], base: String) -> Converted {
        var all: [(priority: Int, rank: Int, order: Int, entries: [[String: Any]])] = []
        var skipped = 0
        for (order, rule) in rules.enumerated() {
            guard let entries = entries(for: rule, base: base) else { skipped += 1; continue }
            let action = (rule["action"] as? [String: Any])?["type"] as? String ?? ""
            all.append((rule["priority"] as? Int ?? 1, rank(action), order, entries))
        }
        all.sort { ($0.priority, $0.rank, $0.order) < ($1.priority, $1.rank, $1.order) }
        let list = all.flatMap(\.entries)
        let data = (try? JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])) ?? Data("[]".utf8)
        return Converted(json: String(decoding: data, as: UTF8.self), count: list.count, skipped: skipped)
    }
    /// The same rules in Chrome's order: what allows wins over what blocks, at the same priority.
    private static func rank(_ action: String) -> Int {
        ["modifyHeaders": 0, "redirect": 1, "upgradeScheme": 2, "block": 3, "allowAllRequests": 4, "allow": 5][action] ?? 3
    }

    static func entries(for rule: [String: Any], base: String) -> [[String: Any]]? {
        guard let action = rule["action"] as? [String: Any], let type = action["type"] as? String else { return nil }
        let c = rule["condition"] as? [String: Any] ?? [:]
        func list(_ key: String) -> [String]? { (c[key] as? [Any])?.compactMap { $0 as? String } }

        // Where it applies.
        var filter: String
        if let regex = c["regexFilter"] as? String {
            guard isSupported(regex) else { return nil }
            filter = regex
        } else if let url = c["urlFilter"] as? String {
            guard let converted = urlFilter(url) else { return nil }
            filter = converted
        } else { filter = ".*" }
        var filters = [filter]
        if let domains = list("requestDomains"), !domains.isEmpty {
            let inner = filter == ".*" ? "" : filter.hasPrefix("^") ? "" : ".*" + filter
            guard filter == ".*" || !filter.hasPrefix("^") else { return nil }
            filters = domains.compactMap { domainPrefix($0).map { $0 + "[:/?#]" + inner } }
            guard !filters.isEmpty else { return nil }
        }
        var trigger: [String: Any] = [:]
        if c["isUrlFilterCaseSensitive"] as? Bool == true { trigger["url-filter-is-case-sensitive"] = true }
        if let domains = (list("initiatorDomains") ?? list("domains")), !domains.isEmpty {
            trigger["if-domain"] = domains.compactMap(webkitDomain)
        } else if let domains = (list("excludedInitiatorDomains") ?? list("excludedDomains")), !domains.isEmpty {
            trigger["unless-domain"] = domains.compactMap(webkitDomain)
        }
        switch c["domainType"] as? String {
        case "firstParty": trigger["load-type"] = ["first-party"]
        case "thirdParty": trigger["load-type"] = ["third-party"]
        default: break
        }

        // What it does.
        var result: [String: Any]
        switch type {
        case "block": result = ["type": "block"]
        case "allow": result = ["type": "ignore-previous-rules"]
        case "upgradeScheme": result = ["type": "make-https"]
        case "allowAllRequests":
            // Everything that pages of these addresses load.
            guard filters.count == 1 else { return nil }
            var t = trigger
            t["url-filter"] = ".*"
            t["if-top-url"] = [filters[0]]
            t["if-domain"] = nil
            t["unless-domain"] = nil
            return [["trigger": t, "action": ["type": "ignore-previous-rules"]]]
        case "redirect":
            guard let r = action["redirect"] as? [String: Any], let redirect = redirect(r, base: base) else { return nil }
            result = ["type": "redirect", "redirect": redirect]
        case "modifyHeaders":
            func headers(_ key: String) -> [[String: Any]]? {
                (action[key] as? [[String: Any]])?.compactMap { h in
                    guard let name = h["header"] as? String, let op = h["operation"] as? String, ["set", "append", "remove"].contains(op) else { return nil }
                    var one: [String: Any] = ["header": name, "operation": op]
                    if op != "remove" { guard let value = h["value"] as? String else { return nil }; one["value"] = value }
                    return one
                }
            }
            var m: [String: Any] = ["priority": rule["priority"] as? Int ?? 1]
            if let r = headers("requestHeaders"), !r.isEmpty { m["request-headers"] = r }
            if let r = headers("responseHeaders"), !r.isEmpty { m["response-headers"] = r }
            guard m.count > 1 else { return nil }
            result = ["type": "modify-headers", "modify-headers": m]
        default: return nil
        }

        let types = resourceTypes(list("resourceTypes"), except: list("excludedResourceTypes"))
        guard !types.plain.isEmpty || types.document != nil else { return nil }
        var out: [[String: Any]] = []
        for f in filters {
            var t = trigger
            t["url-filter"] = f
            if !types.plain.isEmpty {
                var plain = t
                plain["resource-type"] = types.plain
                out.append(["trigger": plain, "action": result])
            }
            if let context = types.document {
                var page = t
                page["resource-type"] = ["document"]
                if let context { page["load-context"] = [context] }
                out.append(["trigger": page, "action": result])
            }
        }
        // What is left out for some sites, right after it.
        if let excluded = list("excludedRequestDomains"), !excluded.isEmpty {
            for d in excluded {
                guard let prefix = domainPrefix(d) else { continue }
                var t: [String: Any] = ["url-filter": prefix + "[:/?#]"]
                if !types.plain.isEmpty { t["resource-type"] = types.plain + (types.document != nil ? ["document"] : []) }
                out.append(["trigger": t, "action": ["type": "ignore-previous-rules"]])
            }
        }
        return out
    }

    /// The kinds of what is loaded, apart from pages; and pages, with the frames they are in (nil for any), if at all.
    static func resourceTypes(_ only: [String]?, except: [String]?) -> (plain: [String], document: String??) {
        let all = ["main_frame", "sub_frame", "stylesheet", "script", "image", "font", "object", "xmlhttprequest", "ping", "csp_report", "media", "websocket", "webtransport", "webbundle", "other"]
        // Without a list, everything but the page itself.
        var chosen = Set(only ?? all.filter { $0 != "main_frame" })
        chosen.subtract(except ?? [])
        let map = ["stylesheet": "style-sheet", "script": "script", "image": "image", "font": "font", "object": "other", "xmlhttprequest": "fetch", "ping": "ping",
                   "csp_report": "other", "media": "media", "websocket": "websocket", "webtransport": "other", "webbundle": "other", "other": "other"]
        let plain = Array(Set(chosen.compactMap { map[$0] })).sorted()
        let top = chosen.contains("main_frame"), inner = chosen.contains("sub_frame")
        let document: String?? = top && inner ? .some(nil) : top ? .some("top-frame") : inner ? .some("child-frame") : nil
        return (plain, document)
    }

    /// The pattern of Adblock Plus that rules use, as a regular expression WebKit knows.
    static func urlFilter(_ text: String) -> String? {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII }) else { return text.isEmpty ? ".*" : nil }
        var rest = Substring(text), out = ""
        if rest.hasPrefix("||") { out = "^[a-z][a-z0-9+.-]*://([^/:]*\\.)?"; rest = rest.dropFirst(2) }
        else if rest.hasPrefix("|") { out = "^"; rest = rest.dropFirst() }
        var end = ""
        if rest.hasSuffix("|") { end = "$"; rest = rest.dropLast() }
        for (i, c) in rest.enumerated() {
            switch c {
            case "*": out += ".*"
            case "^": out += i == rest.count - 1 && end.isEmpty ? "([^a-zA-Z0-9_.%-].*)?$" : "[^a-zA-Z0-9_.%-]"
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$", "|": out += "\\" + String(c)
            default: out.append(c)
            }
        }
        return out + end
    }
    /// What WebKit's rules can't do: alternatives, counted repeats, classes of characters, looking around.
    static func isSupported(_ regex: String) -> Bool {
        guard regex.allSatisfy({ $0.isASCII }), !regex.isEmpty else { return false }
        var escaped = false
        for (i, c) in regex.enumerated() {
            if escaped {
                if "dDwWsSbB0123456789".contains(c) { return false }
                escaped = false
                continue
            }
            switch c {
            case "\\": escaped = true
            case "|", "{", "}": return false
            case "(" where regex.dropFirst(i + 1).first == "?": return false
            default: break
            }
        }
        return true
    }
    private static func domainPrefix(_ domain: String) -> String? {
        guard let d = webkitDomain(domain) else { return nil }
        return "^[a-z][a-z0-9+.-]*://([^/:]*\\.)?" + d.dropFirst().replacingOccurrences(of: ".", with: "\\.")
    }
    /// With its subdomains, as WebKit writes it.
    private static func webkitDomain(_ domain: String) -> String? {
        let d = domain.lowercased()
        guard !d.isEmpty, d.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        return "*" + d
    }
    private static func redirect(_ r: [String: Any], base: String) -> [String: Any]? {
        if let url = r["url"] as? String { return ["url": url] }
        if let path = r["extensionPath"] as? String { return ["url": base + (path.hasPrefix("/") ? String(path.dropFirst()) : path)] }
        if let sub = r["regexSubstitution"] as? String { return ["regex-substitution": sub] }
        guard let t = r["transform"] as? [String: Any] else { return nil }
        var out: [String: Any] = [:]
        for key in ["scheme", "host", "port", "path", "query", "fragment", "username", "password"] { if let v = t[key] as? String { out[key] = v } }
        if let q = t["queryTransform"] as? [String: Any] {
            var w: [String: Any] = [:]
            if let remove = q["removeParams"] as? [String] { w["remove-parameters"] = remove }
            if let add = q["addOrReplaceParams"] as? [[String: Any]] {
                w["add-or-replace-parameters"] = add.compactMap { p -> [String: Any]? in
                    guard let key = p["key"] as? String, let value = p["value"] as? String else { return nil }
                    return ["key": key, "value": value, "replace-only": p["replaceOnly"] as? Bool ?? false]
                }
            }
            out["query-transform"] = w
        }
        return out.isEmpty ? nil : ["transform": out]
    }
}
