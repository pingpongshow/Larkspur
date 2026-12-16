@_exported import Foundation

/// A kind of file, as AppKit apps name it, with its endings and MIME type.
public struct UTType: Hashable, Sendable, CustomStringConvertible {
    public let identifier: String
    public let preferredFilenameExtension: String?
    public let preferredMIMEType: String?
    /// The file endings.
    let endings: [String]
    /// Endings and MIME types, by class, as `UTType.tags` gives them.
    public var tags: [UTTagClass: [String]] {
        var t: [UTTagClass: [String]] = [.filenameExtension: endings]
        if let preferredMIMEType { t[.mimeType] = [preferredMIMEType] }
        return t
    }
    /// What it is a kind of, directly.
    let parents: [String]
    public let isDeclared: Bool
    public var isDynamic: Bool { identifier.hasPrefix("dyn.") }
    public var description: String { identifier }
    public var localizedDescription: String? { UTType.names[identifier] ?? preferredFilenameExtension.map { $0.uppercased() + " file" } }

    init(_ id: String, _ exts: [String], _ mime: String?, _ parents: [String]) {
        (identifier, preferredFilenameExtension, preferredMIMEType, endings, self.parents, isDeclared) = (id, exts.first, mime, exts, parents, true)
    }
    public init?(_ identifier: String) {
        guard let known = UTType.all[identifier] else {
            guard identifier.contains(".") else { return nil }
            self.init(identifier, [], nil, ["public.data"])
            return
        }
        self = known
    }
    public init?(filenameExtension ext: String, conformingTo parent: UTType = .data) {
        let e = ext.lowercased()
        if let known = UTType.all.values.first(where: { $0.endings.contains(e) && $0.conforms(to: parent) }) { self = known; return }
        self.init("dyn.ext." + e, [e], nil, [parent.identifier])
        if !UTType.custom.isEmpty, let c = UTType.custom.first(where: { $0.endings.contains(e) }) { self = c }
    }
    public init?(mimeType: String, conformingTo parent: UTType = .data) {
        let m = mimeType.lowercased()
        guard let known = UTType.all.values.first(where: { $0.preferredMIMEType == m }) else { return nil }
        self = known
    }
    /// A kind that an app declares in its Info.plist.
    public init(exportedAs identifier: String, conformingTo parent: UTType? = nil) {
        self = UTType.custom.first { $0.identifier == identifier } ?? UTType(identifier, [], nil, [(parent ?? .data).identifier])
    }
    public init(importedAs identifier: String, conformingTo parent: UTType? = nil) { self.init(exportedAs: identifier, conformingTo: parent) }

    public static func types(tag: String, tagClass: UTTagClass, conformingTo parent: UTType?) -> [UTType] {
        switch tagClass {
        case .filenameExtension: UTType(filenameExtension: tag, conformingTo: parent ?? .data).map { [$0] } ?? []
        case .mimeType: UTType(mimeType: tag).map { [$0] } ?? []
        }
    }

    public func conforms(to other: UTType) -> Bool {
        if self == other || other.identifier == "public.item" { return true }
        return parents.contains { p in p == other.identifier || (UTType.all[p] ?? UTType.custom.first { $0.identifier == p })?.conforms(to: other) == true }
    }
    public func isSupertype(of other: UTType) -> Bool { other.conforms(to: self) }
    public func isSubtype(of other: UTType) -> Bool { conforms(to: other) && self != other }
    public var supertypes: Set<UTType> {
        var out = Set<UTType>()
        for p in parents { if let t = UTType(p) { out.insert(t); out.formUnion(t.supertypes) } }
        return out
    }
    public static func == (a: UTType, b: UTType) -> Bool { a.identifier == b.identifier }
    public func hash(into h: inout Hasher) { h.combine(identifier) }

    /// Kinds declared by the running app, from `UTExportedTypeDeclarations` in its Info.plist.
    public static let custom: [UTType] = {
        let declared = (Bundle.main.infoDictionary?["UTExportedTypeDeclarations"] as? [[String: Any]] ?? [])
            + (Bundle.main.infoDictionary?["UTImportedTypeDeclarations"] as? [[String: Any]] ?? [])
        return declared.compactMap { d in
            guard let id = d["UTTypeIdentifier"] as? String else { return nil }
            let tags = d["UTTypeTagSpecification"] as? [String: Any]
            let exts = (tags?["public.filename-extension"] as? [String]) ?? (tags?["public.filename-extension"] as? String).map { [$0] } ?? []
            let mime = (tags?["public.mime-type"] as? [String])?.first ?? tags?["public.mime-type"] as? String
            return UTType(id, exts.map { $0.lowercased() }, mime, d["UTTypeConformsTo"] as? [String] ?? ["public.data"])
        }
    }()

    static let names: [String: String] = [
        "public.plain-text": "Plain Text", "public.comma-separated-values-text": "CSV Document", "public.tab-separated-values-text": "Tab-Separated Text",
        "public.png": "PNG Image", "public.jpeg": "JPEG Image", "com.adobe.pdf": "PDF Document", "public.json": "JSON", "public.folder": "Folder",
        "public.html": "HTML Document", "public.rtf": "Rich Text Document", "net.daringfireball.markdown": "Markdown Document",
    ]
    static let all: [String: UTType] = {
        let list = [
            UTType("public.item", [], nil, []), UTType("public.content", [], nil, ["public.item"]), UTType("public.data", [], "application/octet-stream", ["public.item"]),
            UTType("public.directory", [], nil, ["public.item"]), UTType("public.folder", [], "inode/directory", ["public.directory"]),
            UTType("com.apple.package", [], nil, ["public.directory"]), UTType("com.apple.application-bundle", ["app"], nil, ["com.apple.package", "public.executable"]),
            UTType("public.executable", [], nil, ["public.item"]), UTType("public.unix-executable", [], "application/x-executable", ["public.data", "public.executable"]),
            UTType("public.text", [], "text/plain", ["public.data", "public.content"]),
            UTType("public.plain-text", ["txt", "text"], "text/plain", ["public.text"]),
            UTType("public.utf8-plain-text", [], "text/plain;charset=utf-8", ["public.plain-text"]),
            UTType("public.utf16-plain-text", [], nil, ["public.plain-text"]),
            UTType("public.delimited-values-text", [], nil, ["public.text"]),
            UTType("public.comma-separated-values-text", ["csv"], "text/csv", ["public.delimited-values-text"]),
            UTType("public.tab-separated-values-text", ["tsv", "tab"], "text/tab-separated-values", ["public.delimited-values-text"]),
            UTType("public.utf8-tab-separated-values-text", [], nil, ["public.tab-separated-values-text"]),
            UTType("public.source-code", [], nil, ["public.plain-text"]),
            UTType("public.swift-source", ["swift"], "text/x-swift", ["public.source-code"]),
            UTType("public.c-source", ["c"], "text/x-csrc", ["public.source-code"]), UTType("public.c-header", ["h"], "text/x-chdr", ["public.source-code"]),
            UTType("public.script", [], nil, ["public.source-code"]), UTType("public.shell-script", ["sh", "command"], "application/x-sh", ["public.script"]),
            UTType("public.python-script", ["py"], "text/x-python", ["public.script"]),
            UTType("public.json", ["json"], "application/json", ["public.text"]), UTType("public.xml", ["xml"], "application/xml", ["public.text"]),
            UTType("public.yaml", ["yaml", "yml"], "application/x-yaml", ["public.text"]),
            UTType("public.html", ["html", "htm"], "text/html", ["public.text"]), UTType("public.rtf", ["rtf"], "text/rtf", ["public.text"]),
            UTType("net.daringfireball.markdown", ["md", "markdown"], "text/markdown", ["public.plain-text"]),
            UTType("public.log", ["log"], "text/x-log", ["public.plain-text"]),
            UTType("public.image", [], nil, ["public.data", "public.content"]),
            UTType("public.png", ["png"], "image/png", ["public.image"]), UTType("public.jpeg", ["jpg", "jpeg"], "image/jpeg", ["public.image"]),
            UTType("com.compuserve.gif", ["gif"], "image/gif", ["public.image"]), UTType("public.tiff", ["tiff", "tif"], "image/tiff", ["public.image"]),
            UTType("org.webmproject.webp", ["webp"], "image/webp", ["public.image"]), UTType("public.svg-image", ["svg"], "image/svg+xml", ["public.image"]),
            UTType("public.heic", ["heic"], "image/heic", ["public.image"]), UTType("com.microsoft.bmp", ["bmp"], "image/bmp", ["public.image"]),
            UTType("com.apple.icns", ["icns"], "image/icns", ["public.image"]),
            UTType("com.adobe.pdf", ["pdf"], "application/pdf", ["public.data", "public.composite-content"]),
            UTType("public.composite-content", [], nil, ["public.content"]),
            UTType("public.audiovisual-content", [], nil, ["public.data", "public.content"]),
            UTType("public.movie", [], nil, ["public.audiovisual-content"]), UTType("public.audio", [], nil, ["public.audiovisual-content"]),
            UTType("public.mpeg-4", ["mp4"], "video/mp4", ["public.movie"]), UTType("com.apple.quicktime-movie", ["mov"], "video/quicktime", ["public.movie"]),
            UTType("public.mp3", ["mp3"], "audio/mpeg", ["public.audio"]), UTType("com.microsoft.waveform-audio", ["wav"], "audio/wav", ["public.audio"]),
            UTType("public.archive", [], nil, ["public.data"]), UTType("public.zip-archive", ["zip"], "application/zip", ["public.archive"]),
            UTType("org.gnu.gnu-zip-archive", ["gz"], "application/gzip", ["public.archive"]), UTType("public.tar-archive", ["tar"], "application/x-tar", ["public.archive"]),
            UTType("com.apple.disk-image", ["dmg"], "application/x-apple-diskimage", ["public.archive"]),
            UTType("public.url", [], nil, ["public.data"]), UTType("public.file-url", [], nil, ["public.url"]),
            UTType("public.font", ["ttf", "otf"], "font/ttf", ["public.data", "public.content"]),
            UTType("public.database", [], nil, ["public.data"]), UTType("public.vcard", ["vcf"], "text/vcard", ["public.text"]),
            UTType("public.calendar-event", ["ics"], "text/calendar", ["public.text"]),
        ]
        return Dictionary(uniqueKeysWithValues: list.map { ($0.identifier, $0) })
    }()

    public static let item = UTType("public.item")!, content = UTType("public.content")!, data = UTType("public.data")!
    public static let directory = UTType("public.directory")!, folder = UTType("public.folder")!, package = UTType("com.apple.package")!
    public static let applicationBundle = UTType("com.apple.application-bundle")!, executable = UTType("public.executable")!
    public static let text = UTType("public.text")!, plainText = UTType("public.plain-text")!, utf8PlainText = UTType("public.utf8-plain-text")!
    public static let utf16PlainText = UTType("public.utf16-plain-text")!
    public static let delimitedText = UTType("public.delimited-values-text")!
    public static let commaSeparatedText = UTType("public.comma-separated-values-text")!, tabSeparatedText = UTType("public.tab-separated-values-text")!
    public static let utf8TabSeparatedText = UTType("public.utf8-tab-separated-values-text")!
    public static let sourceCode = UTType("public.source-code")!, swiftSource = UTType("public.swift-source")!
    public static let json = UTType("public.json")!, xml = UTType("public.xml")!, yaml = UTType("public.yaml")!, html = UTType("public.html")!, rtf = UTType("public.rtf")!
    public static let shellScript = UTType("public.shell-script")!, pythonScript = UTType("public.python-script")!, log = UTType("public.log")!
    public static let image = UTType("public.image")!, png = UTType("public.png")!, jpeg = UTType("public.jpeg")!, gif = UTType("com.compuserve.gif")!
    public static let tiff = UTType("public.tiff")!, webP = UTType("org.webmproject.webp")!, svg = UTType("public.svg-image")!, heic = UTType("public.heic")!
    public static let bmp = UTType("com.microsoft.bmp")!, icns = UTType("com.apple.icns")!
    public static let pdf = UTType("com.adobe.pdf")!, compositeContent = UTType("public.composite-content")!
    public static let audiovisualContent = UTType("public.audiovisual-content")!, movie = UTType("public.movie")!, audio = UTType("public.audio")!
    public static let mpeg4Movie = UTType("public.mpeg-4")!, quickTimeMovie = UTType("com.apple.quicktime-movie")!, mp3 = UTType("public.mp3")!, wav = UTType("com.microsoft.waveform-audio")!
    public static let archive = UTType("public.archive")!, zip = UTType("public.zip-archive")!, gzip = UTType("org.gnu.gnu-zip-archive")!
    public static let diskImage = UTType("com.apple.disk-image")!
    public static let url = UTType("public.url")!, fileURL = UTType("public.file-url")!, font = UTType("public.font")!
    public static let database = UTType("public.database")!, vCard = UTType("public.vcard")!, calendarEvent = UTType("public.calendar-event")!
}

public enum UTTagClass: String, Sendable { case filenameExtension = "public.filename-extension", mimeType = "public.mime-type" }

extension URL {
    public func appendingPathExtension(for type: UTType) -> URL {
        guard let ext = type.preferredFilenameExtension else { return self }
        return appendingPathExtension(ext)
    }
}

