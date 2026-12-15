import Foundation
@_spi(Shell) import LarkspurKit

/// Asks the search service, which knows the names and words of the user's files.
public enum SearchService {
    private static let name = "org.larkspur.Search", path = "/org/larkspur/Search"

    public struct Found: Sendable {
        public var path: String, name: String
        /// Such as `image`, see `SearchKind`.
        public var kind: String
        public var size: Int64, modified: Double, score: Double
        /// By its text, not by its name.
        public var isInText: Bool
    }

    /// The best first; nil if the service does not answer. `isTyping` drops an
    /// earlier question of that kind.
    public static func find(_ text: String, in folder: String? = nil, kinds: [SearchKind] = [], tag: String? = nil, limit: Int = 60, isTyping: Bool = false,
                            _ done: @escaping ([Found]?) -> Void) {
        func option(_ name: String, _ value: BusValue) -> BusValue { .entry(.string(name), .variant(value)) }
        var options = [option("contents", .bool(true)), option("limit", .uint32(UInt32(limit)))]
        if isTyping { options.append(option("live", .bool(true))) }
        if let folder { options.append(option("folder", .string(folder))) }
        if let tag { options.append(option("tag", .string(tag))) }
        if !kinds.isEmpty { options.append(option("kinds", .array("s", kinds.map { .string($0.rawValue) }))) }
        Bus.session.call(name, path, name, "Find", [.string(text), .array("{sv}", options)], timeout: 10) { result in
            guard case .success(let values) = result else { return done(nil) }
            done((values.first?.items ?? []).compactMap { value in
                let facts = value.items
                guard facts.count == 7, let path = facts[0].string, let name = facts[1].string, let kind = facts[2].string else { return nil }
                return Found(path: path, name: name, kind: kind, size: Int64(facts[3].number ?? 0), modified: facts[4].number ?? 0, score: facts[5].number ?? 0, isInText: facts[6].bool ?? false)
            })
        }
    }
    /// Someone opened what was found, which comes sooner from then on.
    public static func used(_ file: String) { Bus.session.call(name, path, name, "Used", [.string(file)]) }
    /// Whether the names are still being gathered, as after the first start.
    public static func isGathering(_ done: @escaping (Bool) -> Void) {
        Bus.session.call(name, path, name, "Status") { result in
            if case .success(let values) = result, values.count == 4 { done(values[2].bool ?? false) } else { done(false) }
        }
    }
    /// Files came, went or changed; at most once a second.
    public static func onChange(_ changed: @escaping () -> Void) -> Bus.Subscription {
        Bus.session.subscribe(name, path, name, "Changed") { _ in changed() }
    }
}

/// What one can look for, by the names that the service has for it.
public enum SearchKind: String, Codable, CaseIterable, Sendable {
    case app, folder, image, movie, music, pdf, document, presentation, spreadsheet, text, code, archive
    public var title: String {
        switch self {
        case .app: tr("Apps")
        case .folder: tr("Folders")
        case .image: tr("Images")
        case .movie: tr("Movies")
        case .music: tr("Music")
        case .pdf: tr("PDF Documents")
        case .document: tr("Documents")
        case .presentation: tr("Presentations")
        case .spreadsheet: tr("Spreadsheets")
        case .text: tr("Text")
        case .code: tr("Code")
        case .archive: tr("Archives")
        }
    }
    /// For places that the service does not know.
    public init?(_ name: String, isFolder: Bool) {
        if isFolder { self = name.hasSuffix(".app") ? .app : .folder; return }
        guard let kind = FileKinds.shared.kind(ofFileNamed: name) else { return nil }
        let icon = FileKinds.shared.icons(forFileNamed: name).dropFirst().first ?? ""
        if kind == "application/pdf" { self = .pdf }
        else if icon.hasSuffix("office-spreadsheet") || icon.hasSuffix("office-presentation") || icon.hasSuffix("office-document") {
            self = icon.hasSuffix("spreadsheet") ? .spreadsheet : icon.hasSuffix("presentation") ? .presentation : .document
        } else if kind.hasPrefix("image/") { self = .image }
        else if kind.hasPrefix("video/") { self = .movie }
        else if kind.hasPrefix("audio/") { self = .music }
        else if icon == "package-x-generic" { self = .archive }
        else if icon == "text-x-script" || icon == "text-html" || kind.hasPrefix("text/x-") || kind == "application/json" || kind == "application/xml" { self = .code }
        else if kind.hasPrefix("text/") { self = .text }
        else { return nil }
    }
}
