import Foundation
import LarkspurPages

/// An entry of a table of contents.
struct Entry: Equatable { var title: String, level: Int, chapter: Int, fragment: String? }

/// A book in the EPUB format: pages of HTML in a ZIP file, and what says in which order they come.
final class Epub {
    enum Trouble: Error { case unreadable, protected }
    struct Chapter { var path: String, size: Int }
    /// Its shop encrypted it, so that only its title can be read.
    private(set) var isLocked = false
    private(set) var title = "", author = "", language = "", identifier = "", about = ""
    private(set) var cover: String?
    private(set) var chapters: [Chapter] = []
    private(set) var contents: [Entry] = []
    private(set) var isRightToLeft = false
    private let zip: Zip
    private var kinds: [String: String] = [:]

    static func open(_ path: String) -> Result<Epub, Trouble> {
        guard let zip = Zip(path: path) else { return .failure(.unreadable) }
        // What a shop locked is encrypted. Fonts often are too, which only hides them.
        if let e = zip.read("META-INF/encryption.xml") {
            let locked = HTMLParser.parse(String(decoding: e, as: UTF8.self), isXML: true).all("cipherreference").compactMap { $0["uri"] }
            if locked.contains(where: { [".xhtml", ".html", ".htm", ".xml"].contains(where: $0.lowercased().hasSuffix) }) {
                let book = Epub(zip)
                book?.isLocked = true
                return book.map { .success($0) } ?? .failure(.protected)
            }
        }
        return Epub(zip).map { .success($0) } ?? .failure(.unreadable)
    }
    private init?(_ zip: Zip) {
        self.zip = zip
        func xml(_ name: String) -> Element? { zip.read(name).map { HTMLParser.parse(Charset.decode($0), isXML: true) } }
        guard let place = xml("META-INF/container.xml")?.first("rootfile")?["full-path"] ?? zip.names.first(where: { $0.hasSuffix(".opf") }), let package = xml(place) else { return nil }
        func clean(_ s: String?) -> String { (s ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        title = clean(package.first("title")?.text)
        author = package.all("creator").map { clean($0.text) }.filter { !$0.isEmpty }.prefix(3).joined(separator: ", ")
        language = clean(package.first("language")?.text)
        identifier = clean(package.first("identifier")?.text)
        about = package.first("description").map { d in let p = Page(html: d.text); return p.string(0..<p.length).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        var files: [String: String] = [:], nav: String?, ncx: String?
        let coverID = package.all("meta").first { $0["name"] == "cover" }?["content"]
        for i in package.first("manifest")?.all("item") ?? [] {
            guard let id = i["id"], let href = i["href"] else { continue }
            let path = Self.join(place, href), kind = i["media-type"] ?? "", properties = (i["properties"] ?? "").split(separator: " ")
            files[id] = path
            kinds[path] = kind
            if properties.contains("nav") { nav = path }
            if properties.contains("cover-image") || cover == nil && (id == coverID || href == coverID), kind.hasPrefix("image/") { cover = path }
            if kind == "application/x-dtbncx+xml" { ncx = path }
        }
        let spine = package.first("spine")
        isRightToLeft = spine?["page-progression-direction"] == "rtl"
        for r in spine?.all("itemref") ?? [] where r["linear"] != "no" {
            guard let p = r["idref"].flatMap({ files[$0] }), zip.size(of: p) > 0, kinds[p]?.hasPrefix("image/") != true else { continue }
            chapters.append(Chapter(path: p, size: zip.size(of: p)))
        }
        guard !chapters.isEmpty else { return nil }
        if cover == nil { cover = files.values.filter { $0.lowercased().contains("cover") && kinds[$0]?.hasPrefix("image/") == true }.sorted().first }
        if cover == nil, let first = xml(chapters[0].path), let i = first.first("img")?["src"] ?? first.first("image")?["href"] { cover = Self.join(chapters[0].path, i) }
        func add(_ title: String, _ level: Int, _ href: String?, _ from: String) {
            let t = clean(title)
            guard !t.isEmpty, let href, let to = resolve(href, from: from) else { return }
            contents.append(Entry(title: t, level: min(level, 5), chapter: to.chapter, fragment: to.fragment))
        }
        if let nav, let root = xml(nav) {
            let toc = root.all("nav").first { $0["type"]?.contains("toc") ?? false } ?? root.first("nav")
            func walk(_ list: Element, _ level: Int) {
                for li in list.elements where li.name == "li" {
                    if let a = li.elements.first(where: { $0.name == "a" || $0.name == "span" }) { add(a.text, level, a["href"], nav) }
                    for l in li.elements where l.name == "ol" { walk(l, level + 1) }
                }
            }
            if let l = toc?.first("ol") { walk(l, 0) }
        }
        if contents.isEmpty, let ncx, let map = xml(ncx)?.first("navmap") {
            func walk(_ e: Element, _ level: Int) {
                for p in e.elements where p.name == "navpoint" { add(p.first("navlabel")?.text ?? "", level, p.first("content")?["src"], ncx); walk(p, level + 1) }
            }
            walk(map, 0)
        }
    }

    /// Where an address in a file leads. Nothing outside of the book can be meant.
    static func join(_ base: String, _ href: String) -> String {
        var parts = href.hasPrefix("/") ? [] : base.split(separator: "/").dropLast().map(String.init)
        let path = href.prefix { $0 != "#" && $0 != "?" }
        for p in (path.removingPercentEncoding ?? String(path)).split(separator: "/") { if p == ".." { _ = parts.popLast() } else if p != "." { parts.append(String(p)) } }
        return parts.joined(separator: "/")
    }
    func resolve(_ href: String, from: String) -> (chapter: Int, fragment: String?)? {
        let fragment = href.firstIndex(of: "#").map { String(href[href.index(after: $0)...]) }.map { $0.removingPercentEncoding ?? $0 }
        let path = href.hasPrefix("#") ? from : Self.join(from, href)
        return chapters.firstIndex { $0.path == path }.map { ($0, fragment) } ?? chapters.firstIndex { $0.path.lowercased() == path.lowercased() }.map { ($0, fragment) }
    }
    func data(_ path: String) -> Data? { zip.read(path) }
    func text(_ path: String) -> String? { zip.read(path).map { Charset.decode($0) } }
    func root(_ chapter: Int) -> Element {
        let path = chapters[chapter].path
        return HTMLParser.parse(text(path) ?? "", isXML: kinds[path] != "text/html")
    }
    /// How much of the book comes before each chapter, from 0 to 1.
    private(set) lazy var starts: [Double] = {
        let all = Double(max(1, chapters.reduce(0) { $0 + $1.size }))
        var sum = 0.0
        return chapters.map { c in defer { sum += Double(c.size) / all }; return sum }
    }()
    /// The entry of the contents that a place belongs to.
    func entry(at chapter: Int) -> Entry? { contents.last { $0.chapter == chapter && $0.fragment == nil } ?? contents.last { $0.chapter <= chapter } }
}
