import CExpat
import Foundation
import LarkspurLanguage

/// An app that can be had.
public struct Offer: Equatable, Sendable {
    public struct Picture: Equatable, Sendable { public var address: String, width: Int, height: Int, caption: String }
    /// org.example.App
    public var id = ""
    /// app/org.example.App/x86_64/stable
    public var ref = ""
    public var name = "", summary = "", maker = "", license = "", version = "", site = ""
    /// When this version came out, in seconds since 1970.
    public var date = 0.0
    /// Paragraphs, with a line for each item of a list.
    public var text = ""
    public var kinds: [String] = [], words: [String] = [], pictures: [Picture] = []
    public init() {}

    /// People may read, change and pass on how it is made.
    public var isOpen: Bool { !license.isEmpty && !license.localizedCaseInsensitiveContains("proprietary") }
}

/// Reads the list that Flathub signs, in the format AppStream.
public final class CatalogueReader {
    private var offers: [Offer] = [], offer = Offer(), path: [String] = [], text = "", skipped = 0, isApp = false
    private var caption = "", best: Offer.Picture?, picture: (width: Int, height: Int)?, paragraphs: [String] = [], attributes: [String: String] = [:]

    public static func read(_ file: String) -> [Offer]? {
        guard let input = fopen(file, "rb") else { return nil }
        defer { fclose(input) }
        let reader = CatalogueReader()
        guard let parser = XML_ParserCreate("UTF-8") else { return nil }
        defer { XML_ParserFree(parser) }
        XML_SetUserData(parser, Unmanaged.passUnretained(reader).toOpaque())
        XML_SetElementHandler(parser, { data, name, attributes in
            Unmanaged<CatalogueReader>.fromOpaque(data!).takeUnretainedValue().begin(String(cString: name!), attributes)
        }, { data, _ in Unmanaged<CatalogueReader>.fromOpaque(data!).takeUnretainedValue().end() })
        XML_SetCharacterDataHandler(parser) { data, text, count in
            let reader = Unmanaged<CatalogueReader>.fromOpaque(data!).takeUnretainedValue()
            guard reader.skipped == 0, reader.isApp, let text else { return }
            reader.text += String(decoding: UnsafeRawBufferPointer(start: text, count: Int(count)), as: UTF8.self)
        }
        while true {
            guard let room = XML_GetBuffer(parser, 1 << 18) else { return nil }
            let n = fread(room, 1, 1 << 18, input)
            guard XML_ParseBuffer(parser, Int32(n), n == 0 ? 1 : 0) == XML_STATUS_OK else { return nil }
            if n == 0 { break }
        }
        return reader.offers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func begin(_ name: String, _ list: UnsafeMutablePointer<UnsafePointer<CChar>?>?) {
        if skipped > 0 { skipped += 1; return }
        attributes = [:]
        var i = 0
        while let list, let key = list[i], let value = list[i + 1] { attributes[String(cString: key)] = String(cString: value); i += 2 }
        // Other languages come as more elements of the same name.
        if let language = attributes["xml:lang"], language != "en", language != "en_US" { skipped = 1; return }
        path.append(name)
        if path.count == 2 {
            isApp = attributes["type"] == "desktop-application" || attributes["type"] == "desktop"
            (offer, paragraphs) = (Offer(), [])
            if !isApp { skipped = 1; path.removeLast(); return }
        }
        switch name {
        case "screenshot": (caption, best) = ("", nil)
        case "image": picture = attributes["type"] == "thumbnail" ? (Int(attributes["width"] ?? "") ?? 0, Int(attributes["height"] ?? "") ?? 0) : nil
        case "release" where offer.version.isEmpty: offer.version = attributes["version"] ?? ""; offer.date = Double(attributes["timestamp"] ?? "") ?? 0
        case "url" where attributes["type"] == "homepage": offer.site = " "
        // Words in the middle of a sentence belong to it.
        case "em", "code", "strong": return
        default: break
        }
        text = ""
    }
    private static func tidy(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private func end() {
        if skipped > 0 { skipped -= 1; return }
        guard let name = path.popLast() else { return }
        let above = path.last ?? ""
        if name == "em" || name == "code" || name == "strong" { return }
        let words = Self.tidy(text)
        switch name {
        case "id" where path.count == 2: offer.id = words
        case "name" where path.count == 2: offer.name = words
        case "name" where above == "developer": offer.maker = words
        case "developer_name" where offer.maker.isEmpty: offer.maker = words
        case "summary" where path.count == 2: offer.summary = words
        case "project_license": offer.license = words
        case "p" where path.dropFirst(2).first == "description": if !words.isEmpty { paragraphs.append(words) }
        case "li" where path.dropFirst(2).first == "description":
            // One list is one paragraph.
            if let last = paragraphs.last, last.hasPrefix("•") { paragraphs[paragraphs.count - 1] = last + "\n•  " + words } else { paragraphs.append("•  " + words) }
        case "category": offer.kinds.append(words)
        case "keyword": offer.words.append(words)
        case "url" where offer.site == " ": offer.site = words.hasPrefix("https://") || words.hasPrefix("http://") ? words : ""
        case "caption": caption = words
        case "image":
            // The largest that is not larger than it will be shown.
            if let picture, words.hasPrefix("https://"), picture.width <= 1300, picture.width > best?.width ?? 0 { best = .init(address: words, width: picture.width, height: picture.height, caption: "") }
            picture = nil
        case "screenshot": if var best { best.caption = caption; offer.pictures.append(best) }
        case "bundle": offer.ref = words
        default: break
        }
        text = ""
        if path.count == 1, isApp {
            isApp = false
            offer.text = paragraphs.joined(separator: "\n\n")
            // Some add an ending to their name that their package does not have.
            if offer.id.hasSuffix(".desktop"), offer.ref.hasPrefix("app/\(offer.id.dropLast(8))/") { offer.id = String(offer.id.dropLast(8)) }
            if !offer.id.isEmpty, !offer.name.isEmpty, offer.ref.hasPrefix("app/\(offer.id)/") { offers.append(offer) }
        }
    }
}

/// The same in a form that is read at once, as the list of Flathub takes a while.
public enum CatalogueCache {
    private static let version = "Larkspur software 2", field: Character = "\u{1F}", item: Character = "\u{1E}", record: Character = "\u{1D}"
    public static func write(_ offers: [Offer], stamp: String) -> Data {
        func plain(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" })) }
        func list(_ all: [String]) -> String { all.map(plain).joined(separator: String(item)) }
        let all = offers.map { o in
            [o.id, o.ref, plain(o.name), plain(o.summary), plain(o.maker), plain(o.license), plain(o.version), plain(o.site), String(o.date), plain(o.text), list(o.kinds), list(o.words),
             list(o.pictures.flatMap { [$0.address, String($0.width), String($0.height), $0.caption] })].joined(separator: String(field))
        }
        return Data(([version + " " + stamp] + all).joined(separator: String(record)).utf8)
    }
    public static func read(_ data: Data, stamp: String) -> [Offer]? {
        func split(_ s: Data.SubSequence, _ by: Character) -> [Data.SubSequence] { s.split(separator: by.asciiValue!, omittingEmptySubsequences: false) }
        func text(_ s: Data.SubSequence) -> String { String(decoding: s, as: UTF8.self) }
        func list(_ s: Data.SubSequence) -> [String] { s.isEmpty ? [] : split(s, item).map(text) }
        let records = split(data[...], record)
        guard let first = records.first, text(first) == version + " " + stamp else { return nil }
        var out: [Offer] = []
        out.reserveCapacity(records.count)
        for r in records.dropFirst() {
            let f = split(r, field)
            guard f.count == 13 else { return nil }
            var o = Offer()
            (o.id, o.ref, o.name, o.summary, o.maker, o.license) = (text(f[0]), text(f[1]), text(f[2]), text(f[3]), text(f[4]), text(f[5]))
            (o.version, o.site, o.date, o.text, o.kinds, o.words) = (text(f[6]), text(f[7]), Double(text(f[8])) ?? 0, text(f[9]), list(f[10]), list(f[11]))
            let p = list(f[12])
            guard p.count % 4 == 0 else { return nil }
            o.pictures = stride(from: 0, to: p.count, by: 4).map { .init(address: p[$0], width: Int(p[$0 + 1]) ?? 0, height: Int(p[$0 + 2]) ?? 0, caption: p[$0 + 3]) }
            out.append(o)
        }
        return out
    }
}

/// What the sidebar sorts them into.
public enum Shelf: String, CaseIterable, Sendable {
    case work, create, sound, internet, games, learn, science, develop, tools
    public var title: String {
        switch self { case .work: tr("Work"); case .create: tr("Drawing & Photos"); case .sound: tr("Music & Films"); case .internet: tr("Internet"); case .games: tr("Games"); case .learn: tr("Learning"); case .science: tr("Science"); case .develop: tr("Programming"); case .tools: tr("Tools") }
    }
    /// As AppStream calls its main kinds.
    private var kinds: Set<String> {
        switch self { case .work: ["Office"]; case .create: ["Graphics"]; case .sound: ["AudioVideo", "Audio", "Video"]; case .internet: ["Network"]; case .games: ["Game"]; case .learn: ["Education"]; case .science: ["Science"]; case .develop: ["Development"]; case .tools: ["Utility", "System", "Settings"] } // never shown
    }
    public func holds(_ offer: Offer) -> Bool { !kinds.isDisjoint(with: offer.kinds) }
}

/// The ones that people look for first. Only those that the catalogue has for this computer are shown.
public enum Picks {
    public static let all: [(title: String, ids: [String])] = [
        (tr("Good to Have"), ["org.libreoffice.LibreOffice", "org.videolan.VLC", "org.gimp.GIMP", "com.bitwarden.desktop", "org.mozilla.Thunderbird", "org.chromium.Chromium", "com.google.Chrome", "md.obsidian.Obsidian", "org.keepassxc.KeePassXC"]),
        (tr("Talk to Others"), ["org.signal.Signal", "org.telegram.desktop", "com.discordapp.Discord", "us.zoom.Zoom", "com.slack.Slack", "im.riot.Riot", "org.jitsi.jitsi-meet"]),
        (tr("Make Something"), ["org.blender.Blender", "org.inkscape.Inkscape", "org.kde.krita", "org.kde.kdenlive", "org.darktable.Darktable", "org.audacityteam.Audacity", "org.musescore.MuseScore", "com.obsproject.Studio", "org.freecad.FreeCAD"]),
        (tr("Play"), ["com.valvesoftware.Steam", "com.spotify.Client", "org.prismlauncher.PrismLauncher", "com.heroicgameslauncher.hgl", "net.supertuxkart.SuperTuxKart", "org.libretro.RetroArch", "org.luanti.luanti"]),
        (tr("Learn and Program"), ["net.ankiweb.Anki", "org.kde.marble", "org.stellarium.Stellarium", "org.geogebra.GeoGebra", "com.visualstudio.code", "org.zealdocs.Zeal", "io.podman_desktop.PodmanDesktop"]),
    ]
    public static func sections(_ offers: [String: Offer]) -> [(title: String, offers: [Offer])] {
        all.map { ($0.title, $0.ids.compactMap { offers[$0] }) }.filter { !$0.offers.isEmpty }
    }
}

public enum Find {
    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    /// The best ones first: by name, then by what they say of themselves.
    public static func offers(_ text: String, in all: [Offer]) -> [Offer] {
        let words = fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")
        return all.compactMap { o -> (Int, Offer)? in
            let name = fold(o.name), summary = fold(o.summary), more = o.words.map(fold)
            if name == whole { return (0, o) }
            if name.hasPrefix(whole) { return (1, o) }
            if words.allSatisfy({ w in name.split(separator: " ").contains { $0.hasPrefix(w) } }) { return (2, o) }
            if words.allSatisfy({ w in name.contains(w) || more.contains(w) }) { return (3, o) }
            if words.allSatisfy({ w in name.contains(w) || summary.contains(w) || more.contains { $0.contains(w) } || fold(o.id).contains(w) }) { return (4, o) }
            return nil
        }.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
    }
}
