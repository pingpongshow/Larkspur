import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One text, with the view it is edited in and the file it comes from.
final class Document {
    struct Tabs: Codable, Equatable { var width: Int, usesSpaces: Bool }

    let scroller: ScrollView, view: TextView
    private(set) var path: String?
    /// Told apart by it while there is no file.
    private let number: Int
    private(set) var encoding = TextEncoding.utf8, ending = LineEnding.unix
    var tabs: Tabs { didSet { applyTabs(); onChange() } }
    private(set) var isEdited = false
    /// The name, the place, or what belongs to the text changed.
    var onChange: () -> Void = {}
    /// The text changed.
    var onText: () -> Void = {}
    var onSelect: () -> Void = {}

    private var saved = TextFile(text: "")
    /// The file as it was when it was last read or written.
    private var stamp: Stamp?
    private var watch: FolderWatch?
    private let draft = UUID().uuidString
    private var drafting: EventLoop.Timer?, hasDraft = false

    struct Stamp: Codable, Equatable {
        var seconds: Int, nanoseconds: Int, size: Int, node: UInt64
        init?(_ path: String) {
            var s = stat()
            guard stat(path, &s) == 0 else { return nil }
            (seconds, nanoseconds, size, node) = (s.st_mtim.tv_sec, s.st_mtim.tv_nsec, Int(s.st_size), UInt64(s.st_ino))
        }
    }

    // MARK: Making one

    init(number: Int = 1) {
        self.number = number
        (scroller, view) = TextView.scrolling()
        let now = EditorSettings.now
        tabs = Tabs(width: now.tabWidth, usesSpaces: now.usesSpaces)
        view.keepsControlCharacters = true
        view.accessibilityLabel = tr("Text")
        view.onChange = { [weak self] _ in self?.textChanged() }
        view.onSelect = { [weak self] in self?.onSelect() }
        settingsChanged()
    }
    /// Reads a file. Nil stands for the encoding that it seems to have.
    convenience init(path: String, _ data: Data, as encoding: TextEncoding? = nil) throws {
        self.init()
        guard let file = TextFile(data, as: encoding) else {
            throw TextFile.Problem(title: tr("“\((path as NSString).lastPathComponent)” can’t be opened."), message: tr("It isn’t text in the encoding \((encoding ?? .utf8).title)."))
        }
        self.path = path
        show(file)
        stamp = Stamp(path)
        tabs = Self.guessTabs(file.text) ?? tabs
        startWatching()
    }
    private func show(_ file: TextFile) {
        saved = file
        (encoding, ending) = (file.encoding, file.ending)
        view.text = file.text
        updateEdited()
    }
    /// Looks at how the lines begin.
    static func guessTabs(_ text: String) -> Tabs? {
        var tabs = 0, widths: [Int: Int] = [:], before = 0
        for line in text.utf8.prefix(400_000).split(separator: 10).prefix(3000) {
            if line.first == 9 { tabs += 1; continue }
            let spaces = line.prefix { $0 == 32 }.count
            guard spaces < line.count else { continue }
            // How much further in than the line above.
            if spaces > before, spaces - before <= 8, spaces - before > 1 { widths[spaces - before, default: 0] += 1 }
            before = spaces
        }
        let spaced = widths.values.reduce(0, +)
        if tabs > spaced { return Tabs(width: EditorSettings.now.tabWidth, usesSpaces: false) }
        guard spaced > 1, let width = widths.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return nil }
        return Tabs(width: width, usesSpaces: true)
    }

    var name: String {
        if let path { return (path as NSString).lastPathComponent }
        if let copiedFrom { let bare = (copiedFrom as NSString).deletingPathExtension, ending = (copiedFrom as NSString).pathExtension
            return tr("\(bare) copy", context: "file name") + (number > 1 ? " \(number)" : "") + (ending.isEmpty ? "" : "." + ending) }
        return number == 1 ? tr("Untitled") : tr("Untitled \(number)")
    }
    /// Nothing was ever done with it, so another can take its place.
    var isUntouched: Bool { path == nil && !isEdited && view.text.isEmpty }

    // MARK: Settings

    func settingsChanged() {
        let now = EditorSettings.now
        view.font = Font(size: now.size, family: now.font)
        scroller.fitsWidth = now.wraps
        (view.wraps, view.showsLineNumbers, view.indentsLines) = (now.wraps, now.showsNumbers, now.indents)
        applyTabs()
    }
    private func applyTabs() { (view.tabColumns, view.tabSpaces) = (tabs.width, tabs.usesSpaces ? tabs.width : nil) }
    func set(_ ending: LineEnding) { self.ending = ending; updateEdited() }
    func set(_ encoding: TextEncoding) { self.encoding = encoding; updateEdited() }

    // MARK: Changes

    private func textChanged() {
        updateEdited()
        onText()
    }
    private func updateEdited() {
        let text = view.text
        // Comparing is quick, as the length nearly always tells already.
        isEdited = (encoding, ending) != (saved.encoding, saved.ending) || text.utf8.count != saved.text.utf8.count || text != saved.text
        onChange()
        if isEdited { keepDraft() } else { dropDraft() }
    }

    // MARK: The file

    /// Writes the text to its file, or to another one from now on.
    func save(to new: String? = nil, as chosen: TextEncoding? = nil) throws {
        guard let path = new ?? path else { return }
        let file = TextFile(text: view.text, encoding: chosen ?? encoding, ending: ending)
        guard let data = file.data else {
            throw TextFile.Problem(title: tr("“\((path as NSString).lastPathComponent)” can’t be saved as \(file.encoding.title)."), message: Self.cannotEncode)
        }
        try TextFile.write(data, to: path)
        let moved = path != self.path
        (self.path, saved, encoding, stamp) = (path, file, file.encoding, Stamp(path))
        if moved { startWatching() }
        EditorSettings.opened(path)
        updateEdited()
    }
    static let cannotEncode = tr("Some of its letters can’t be written in this encoding.")
    var canEncode: Bool { encoding == .utf8 || encoding.encode(view.text) != nil }

    /// Reads the file again, as it is now or in another encoding.
    func reload(as chosen: TextEncoding? = nil) throws {
        guard let path else { return }
        guard let data = FileManager.default.contents(atPath: path), let file = TextFile(data, as: chosen) else {
            throw TextFile.Problem(title: chosen.map { tr("“\(name)” can’t be read as \($0.title).") } ?? tr("“\(name)” can’t be read."), message: chosen == nil ? "" : tr("It isn’t text in this encoding."))
        }
        // One goes on reading where one was.
        let selection = view.selectedRange, offset = scroller.offset
        show(file)
        stamp = Stamp(path)
        let end = file.text.utf16.count
        view.select(min(end, selection.lowerBound)..<min(end, selection.upperBound))
        scroller.scroll(to: offset, animated: false)
        onText()
    }
    /// The file was given another name or place by this app.
    func moved(to new: String) {
        path = new
        stamp = Stamp(new)
        startWatching()
        EditorSettings.opened(new)
        onChange()
    }
    /// A new document with the same text, not saved yet.
    func duplicate(number: Int) -> Document {
        let copy = Document(number: number)
        (copy.encoding, copy.ending, copy.tabs) = (encoding, ending, tabs)
        copy.copiedFrom = name
        copy.view.text = view.text
        copy.updateEdited()
        return copy
    }
    /// The name a copy offers when it is saved.
    private(set) var copiedFrom: String?
    /// Another app changed the file since it was read.
    var isStale: Bool { path.map { path in Stamp(path).map { $0 != stamp } ?? false } ?? false }

    private func startWatching() {
        watch = path.map { path in
            FolderWatch((path as NSString).deletingLastPathComponent) { [weak self] in self?.look() }
        }
    }
    private func look() {
        guard isStale, let path else { return }
        // Without changes here, what is in the file is what one wants to see.
        if !isEdited { try? reload(); return }
        // The same text may only have been written again.
        if let data = FileManager.default.contents(atPath: path), data == saved.data { stamp = Stamp(path) }
    }

    // MARK: Drafts

    /// What is not saved yet is kept beside, in case the app or the computer
    /// ends all of a sudden.
    private struct Draft: Codable {
        var path: String?, text: String, encoding: TextEncoding, ending: LineEnding, caret: Int, stamp: Stamp?, saved: String?, savedEncoding: TextEncoding?, savedEnding: LineEnding?
    }
    static let drafts: String = {
        let state = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/state"
        return state + "/larkspur/text-editor"
    }()
    private var draftFile: String { Self.drafts + "/\(draft).json" }
    private func keepDraft() {
        guard drafting == nil else { return }
        drafting = Application.shared.loop.schedule(after: 1.5) { [weak self] in self?.writeDraft() }
    }
    func writeDraft() {
        drafting?.cancel()
        drafting = nil
        guard isEdited else { return }
        let new = Draft(path: path, text: view.text, encoding: encoding, ending: ending, caret: view.selectedRange.upperBound, stamp: stamp,
                        saved: path == nil ? nil : saved.text, savedEncoding: saved.encoding, savedEnding: saved.ending)
        let file = draftFile
        // Others must not read what one has not given them.
        try? FileManager.default.createDirectory(atPath: Self.drafts, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(new) else { return }
        do { try data.write(to: URL(fileURLWithPath: file), options: .atomic); chmod(file, 0o600); hasDraft = true }
        catch { FileHandle.standardError.write(Data("cannot keep a draft: \(error)\n".utf8)) }
    }
    func dropDraft() {
        drafting?.cancel()
        drafting = nil
        if hasDraft { try? FileManager.default.removeItem(atPath: draftFile); hasDraft = false }
    }
    /// What was not saved when the app ended last.
    static func recover() -> [Document] {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: drafts)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        var out: [Document] = []
        for file in files {
            let file = drafts + "/" + file
            guard let data = FileManager.default.contents(atPath: file), let old = try? JSONDecoder().decode(Draft.self, from: data) else { continue }
            let document = Document(number: out.filter { $0.path == nil }.count + 1)
            if let path = old.path {
                document.path = path
                document.saved = TextFile(text: old.saved ?? "", encoding: old.savedEncoding ?? old.encoding, ending: old.savedEnding ?? old.ending)
                document.stamp = old.stamp
                document.startWatching()
            }
            (document.encoding, document.ending) = (old.encoding, old.ending)
            document.view.text = old.text
            document.tabs = guessTabs(old.text) ?? document.tabs
            document.updateEdited()
            document.writeDraft()
            let end = old.text.utf16.count
            document.view.select(min(end, old.caret)..<min(end, old.caret))
            try? FileManager.default.removeItem(atPath: file)
            out.append(document)
        }
        return out
    }
}
