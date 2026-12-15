import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Something the system can do, which the search finds by name.
struct SystemAction {
    let title: String, symbol: Symbol, keywords: [String]
    let run: () -> Void
}

/// One line of what was found.
struct SearchHit {
    enum Section: Int, CaseIterable {
        case top, apps, settings, words, folders, documents, images, movies, music, others, more
        var title: String {
            switch self {
            case .top: tr("Top Hit")
            case .apps: tr("Apps")
            case .settings: tr("System")
            case .words: tr("Dictionary")
            case .folders: tr("Folders")
            case .documents: tr("Documents")
            case .images: tr("Images")
            case .movies: tr("Movies")
            case .music: tr("Music")
            case .others: tr("Other Files")
            case .more: tr("More")
            }
        }
        /// No kind of thing pushes the others out of sight.
        var most: Int { self == .documents ? 6 : self == .apps ? 5 : 4 }
    }
    enum Picture { case subject(Icons.Subject), symbol(Symbol, isQuiet: Bool) }

    /// What it is remembered by.
    var id: String
    var title: String, detail = ""
    var picture: Picture
    var section: Section, score = 0.0
    var open: () -> Void
    /// Shows a file where it is.
    var reveal: (() -> Void)?
    /// Not the name of something, so that it cannot complete what is typed.
    var isAnswer = false
}

/// What was opened from the search, so that it comes first the next time.
struct SearchMemory: Codable, Equatable {
    struct Use: Codable, Equatable { var count = 0.0, last = 0.0 }
    struct Choice: Codable, Equatable { var text: String, id: String }
    private(set) var uses: [String: Use] = [:]
    /// The latest at the end.
    private(set) var choices: [Choice] = []

    mutating func chose(_ id: String, for text: String, now: Double) {
        let old = uses[id] ?? Use()
        uses[id] = Use(count: weight(old, now) + 1, last: now)
        if uses.count > 300 { uses = uses.filter { weight($0.value, now) > 0.1 } }
        choices.removeAll { $0.text == text }
        choices.append(Choice(text: text, id: id))
        if choices.count > 300 { choices.removeFirst(choices.count - 300) }
    }
    /// Half of it is forgotten in two weeks.
    private func weight(_ use: Use, _ now: Double) -> Double { use.count * pow(0.5, max(0, now - use.last) / 1_209_600) }
    /// From 0 to 1.
    func habit(_ id: String, now: Double) -> Double { uses[id].map { 1 - exp(-weight($0, now) / 3) } ?? 0 }
    func choice(for text: String) -> String? { choices.last { $0.text == text }?.id }
}

/// Finds what was typed: apps and what the system can do at once, files with
/// the help of the search service.
final class SearchModel {
    /// The hits of all sections, in the order they are shown.
    private(set) var hits: [SearchHit] = []
    var onChange: () -> Void = {}
    var actions: () -> [SystemAction] = { [] }
    private let memory = SettingsStore("search-memory", initial: SearchMemory())
    private(set) var text = ""
    private var files: [SearchHit] = [], turn = 0, patience: EventLoop.Timer?
    private var apps: [DesktopEntry] = []

    /// Call when the search opens, as apps may have come or gone.
    func prepare() { apps = FileApps.all() }

    func find(_ new: String) {
        let wanted = new.trimmingCharacters(in: .whitespaces)
        guard wanted != text else { return }
        text = wanted
        turn += 1
        patience?.cancel()
        guard !wanted.isEmpty else { files = []; hits = []; return onChange() }
        let turn = turn
        // The list changes once for each letter, not twice. If files take
        // longer, the apps do not wait for them.
        patience = Application.shared.loop.schedule(after: 0.09) { [weak self] in
            guard let self, turn == self.turn else { return }
            files.removeAll { !Self.fits($0.title, wanted) }
            compose()
        }
        SearchService.find(wanted, isTyping: true) { [weak self] found in
            guard let self, turn == self.turn else { return }
            patience?.cancel()
            // Apps in their folders are found by their names already.
            files = (found ?? []).filter { $0.kind != "app" || !AppsFolder.holds($0.path) }.map(Self.hit)
            compose()
        }
    }

    func chose(_ hit: SearchHit) {
        if !hit.id.isEmpty { memory.change { $0.chose(hit.id, for: text.lowercased(), now: Date().timeIntervalSince1970) } }
        if hit.reveal != nil { SearchService.used(hit.id) }
    }

    private func compose() {
        hits = Self.arrange(text, apps: appHits(), actions: actionHits(), files: files, memory: memory.settings, extra: [calculated()].compactMap { $0 }, words: defined()) + (files.isEmpty ? [] : [inFiles()]) + [web()]
        onChange()
    }

    // MARK: Order

    static func arrange(_ text: String, apps: [SearchHit], actions: [SearchHit], files: [SearchHit], memory: SearchMemory, extra: [SearchHit], words: [SearchHit] = []) -> [SearchHit] {
        var all = (apps + actions + files).sorted { $0.score > $1.score }
        var top = extra.first
        if top == nil {
            let chosen = memory.choice(for: text.lowercased()).flatMap { id in all.firstIndex { $0.id == id } }
            // One that only has the words somewhere in it is not what was meant.
            if let i = chosen ?? all.indices.first, chosen != nil || all[i].score >= 60 { top = all.remove(at: i) }
        }
        var out: [SearchHit] = []
        if var top { top.section = .top; out.append(top) }
        // Sections stay where they are, as eyes learn the places.
        for section in SearchHit.Section.allCases { out += (section == .words ? words : all.filter { $0.section == section }).prefix(section.most) }
        return out
    }

    /// How well a name fits, from 0 to 130; nil if it does not.
    static func score(_ name: String, _ text: String) -> Double? {
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let name = plain(name), text = plain(text)
        guard !text.isEmpty else { return nil }
        if name == text { return 130 }
        if name.hasPrefix(text) { return 115 }
        let parts = name.split { !$0.isLetter && !$0.isNumber }.map(String.init), wanted = text.split(separator: " ").map(String.init)
        if !wanted.isEmpty, wanted.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) { return 95 }
        // "lw" for LibreOffice Writer.
        if text.count > 1, parts.count > 1, String(parts.compactMap(\.first)).hasPrefix(text) { return 85 }
        return text.count > 2 && name.contains(text) ? 62 : nil
    }
    private static func fits(_ name: String, _ text: String) -> Bool { score(name, text) != nil }

    private func appHits() -> [SearchHit] {
        let now = Date().timeIntervalSince1970
        return apps.compactMap { app in
            let byWord = app.keywords.compactMap { Self.score($0, text) }.max().flatMap { $0 >= 95 && text.count > 2 ? 50.0 : nil }
            guard let score = Self.score(app.name, text) ?? byWord else { return nil }
            return SearchHit(id: app.id, title: app.name, detail: app.comment, picture: .subject(.app(id: app.id, icon: app.icon, name: app.name)), section: .apps,
                             score: score + 20 * memory.settings.habit(app.id, now: now)) {
                Launcher.open(app) { if case .failure(let problem) = $0 { Alert(tr("“\(app.name)” can’t be opened."), message: problem.message, style: .warning).show() } }
            }
        }
    }
    private func actionHits() -> [SearchHit] {
        actions().compactMap { action in
            guard let score = Self.score(action.title, text) ?? action.keywords.compactMap({ Self.score($0, text) }).max().flatMap({ $0 >= 95 && text.count > 2 ? 62.0 : nil }) else { return nil }
            return SearchHit(id: "action:" + action.title, title: action.title, picture: .symbol(action.symbol, isQuiet: true), section: .settings, score: score - 8, open: action.run)
        }
    }

    // MARK: Files

    private static func hit(_ file: SearchService.Found) -> SearchHit {
        let path = file.path
        let section: SearchHit.Section = switch file.kind {
        case "folder": .folders
        case "pdf", "document", "presentation", "spreadsheet", "text": .documents
        case "image": .images
        case "movie": .movies
        case "music": .music
        case "app": .apps
        default: .others
        }
        return SearchHit(id: path, title: file.kind == "app" ? String(file.name.dropLast(4)) : file.name, detail: FileEntry.place((path as NSString).deletingLastPathComponent),
                         picture: .subject(.file(path: path, isFolder: file.kind == "folder", changed: file.modified)), section: section, score: file.score, open: { Launcher.openFiles([path]) }, reveal: { FilesApp.show([path]) })
    }

    // MARK: More

    private func calculated() -> SearchHit? {
        guard let answer = Calculator.answer(text) else { return nil }
        return SearchHit(id: "", title: answer.result, detail: answer.question, picture: .symbol(.calculator, isQuiet: true), section: .top, open: { Clipboard.shared.copy(answer.result) }, isAnswer: true)
    }
    /// What the word means, if it is one.
    private func defined() -> [SearchHit] {
        guard text.count > 2, text.count < 40, text.allSatisfy({ $0.isLetter || $0 == " " || $0 == "-" || $0 == "'" }), let entry = WordNet.shared.entries(text).first, let sense = entry.senses.first else { return [] }
        let word = text
        return [SearchHit(id: "", title: tr("\(entry.word) — \(entry.kind.title)"), detail: sense.definition, picture: .subject(.app(id: "org.larkspur.Dictionary", icon: "org.larkspur.Dictionary", name: tr("Dictionary"))), section: .words,
                          open: { LookUp.show(word) }, isAnswer: true)]
    }
    private func inFiles() -> SearchHit {
        let text = text
        return SearchHit(id: "", title: tr("Show All in Files"), picture: .subject(.app(id: FilesApp.id, icon: FilesApp.id, name: tr("Files"))), section: .more, open: { FilesApp.search(text) }, isAnswer: true)
    }
    private func web() -> SearchHit {
        let text = text
        return SearchHit(id: "", title: tr("Search the Web for “\(text)”"), picture: .symbol(.search, isQuiet: false), section: .more, open: {
            var address = URLComponents(string: "https://duckduckgo.com/")!
            address.queryItems = [URLQueryItem(name: "q", value: text)]
            // A plus sign would be read as a space.
            let full = address.string?.replacingOccurrences(of: "+", with: "%2B") ?? ""
            Launcher.openFiles([full])
        }, isAnswer: true)
    }
}
