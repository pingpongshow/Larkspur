import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class DictionaryWindow {
    private(set) static var current: DictionaryWindow?
    static func show(token: String? = nil) {
        if current == nil { current = DictionaryWindow() }
        current!.window.activate(token: token)
    }
    /// What is looked into.
    enum Source: Equatable { case all, meanings, thesaurus, file(String) }
    struct Place: Equatable { var word: String, source: Source }

    let window: Window
    private let back = ToolbarButton(.chevronLeft, tr("Back")) {}, forward = ToolbarButton(.chevronRight, tr("Forward")) {}, field = SearchField(tr("Look up a word"))
    private let sources: SegmentedControl, list: TableView, holder = Holder()
    private(set) var files = DictionaryFile.all()
    private var words: [String] = [], isRecent = true, areGuesses = false
    private(set) var source = Source.all, word = ""
    private var past: [Place] = [], future: [Place] = []
    private var preparing = Set<String>()

    private init() {
        let choices: [Source] = [.all, .meanings, .thesaurus] + files.prefix(3).map { .file($0.id) }
        var choose: (Int) -> Void = { _ in }, text: (Int) -> String = { _ in "" }
        sources = SegmentedControl([tr("All", context: "sources"), tr("Dictionary"), tr("Thesaurus")] + files.prefix(3).map(\.name)) { choose($0) }
        sources.accessibilityLabel = tr("Sources")
        list = TableView(list: 0, style: .sidebar) { text($0) }
        list.accessibilityLabel = tr("Words")
        window = Window(title: tr("Dictionary"), size: Size(940, 600), minimumSize: Size(560, 360), toolbar: Toolbar(leading: [back, forward], center: sources, search: field))
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(list), main: holder, length: 200, limits: 150...320)))
        choose = { [unowned self] in look(up: word, in: choices[$0]) }
        text = { [unowned self] in words.indices.contains($0) ? words[$0] : "" }
        list.onSelect = { [unowned self] rows in if let i = rows.first, words.indices.contains(i) { look(up: words[i]) } }
        field.onChange = { [unowned self] text in typed(text) }
        field.onEnter = { [unowned self] in
            let text = field.text.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { look(up: knows(text) || areGuesses ? text : words.first ?? text) }
            list.focus()
        }
        field.onClear = { [unowned self] in typed("") }
        field.onLeave = { [unowned self] in list.focus() }
        back.action = { [unowned self] in go(-1) }
        forward.action = { [unowned self] in go(1) }
        window.onClose = { Self.current = nil }
        typed("")
        show()
        field.edit()
    }

    private var file: DictionaryFile? { if case .file(let id) = source { files.first { $0.id == id } } else { nil } }
    private func knows(_ word: String) -> Bool {
        if let file { return !file.entries(word).isEmpty }
        return !WordNet.shared.entries(word).isEmpty || source == .all && files.contains { $0.prepared && !$0.entries(word).isEmpty }
    }

    private func typed(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        (isRecent, areGuesses) = (text.isEmpty, false)
        list.emptyMessage = isRecent ? tr("No Recent Words") : tr("No Words")
        if isRecent { words = DictionarySettings.store.settings.recent } else {
            words = file?.words(startingWith: text) ?? WordNet.shared.words(startingWith: text)
            // "geese" is not in the list itself.
            if file == nil {
                if words.isEmpty { words = WordNet.shared.entries(text).map(\.word) }
                if words.isEmpty { words = WordNet.shared.near(text); areGuesses = true }
            }
        }
        list.refresh(count: words.count, selected: selection)
        list.reload()
        if !words.isEmpty { list.scrollToRow(selection.first ?? 0) }
    }
    private var selection: IndexSet { words.firstIndex { $0.lowercased() == word.lowercased() }.map { [$0] } ?? [] }

    func look(up new: String, in newSource: Source? = nil) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines), place = Place(word: new, source: newSource ?? source), old = Place(word: word, source: source)
        guard place != old else { return }
        if !word.isEmpty, !new.isEmpty { past.append(old); if past.count > 100 { past.removeFirst() } }
        future = []
        show(place)
    }
    /// From another program, which knows nothing of what is chosen here.
    func ask(about word: String) { field.text = word; look(up: word); typed(word); list.focus() }
    private func show(_ place: Place) {
        let isOther = place.source != source
        (word, source) = (place.word, place.source)
        if isOther { typed(field.text) }
        show()
        list.refresh(count: words.count, selected: selection)
    }
    func go(_ by: Int) {
        let here = Place(word: word, source: source)
        if by < 0, let place = past.popLast() { future.append(here); show(place) } else if by > 0, let place = future.popLast() { past.append(here); show(place) }
    }
    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }

    /// Makes what is shown again, for paper.
    private var printable: (() -> Article)?
    var printPages: PrintPages? {
        guard let printable else { return nil }
        let pages = PrintPages(title: word)
        pages.view { _ in printable() }
        return pages
    }

    /// Shows what is there about the word.
    func show() {
        let size = DictionarySettings.store.settings.size, onWord: (String) -> Void = { [unowned self] in look(up: $0) }
        (back.isEnabled, forward.isEnabled) = (canGoBack, canGoForward)
        sources.select(source == .all ? 0 : source == .meanings ? 1 : source == .thesaurus ? 2 : 3 + (files.firstIndex { $0.id == file?.id } ?? 0))
        window.title = word.isEmpty ? tr("Dictionary") : tr("Dictionary — \(word)")
        defer { MainMenu.refresh() }
        if let file, !file.prepared { prepare(file); return holder.show(Note(tr("Getting “\(file.name)” ready…"), tr("This is needed only once."))) }
        guard !word.isEmpty else { return holder.show(Note(tr("Dictionary"), tr("Type a word, or click any word in a text to look it up.\nEverything is on this computer. Nothing is sent."))) }
        var article: Article?
        var isKnown = false
        printable = nil
        if source == .all {
            let entries = WordNet.shared.entries(word), more = files.prefix(3).filter(\.prepared).map { (name: $0.name, texts: $0.entries(word)) }
            for file in files.prefix(3) where !file.prepared { prepare(file) }
            isKnown = !entries.isEmpty || more.contains { !$0.texts.isEmpty }
            if isKnown {
                article = Article(all: entries, files: more, size: size, onWord)
                printable = { Article(all: entries, files: more, size: 11, { _ in }) }
            }
        } else if let file {
            let texts = file.entries(word)
            if !texts.isEmpty {
                article = Article(word, texts: texts, from: file.name, size: size, onWord)
                let (word, name) = (word, file.name)
                printable = { Article(word, texts: texts, from: name, size: 11, { _ in }) }
            }
        } else {
            let entries = WordNet.shared.entries(word)
            isKnown = !entries.isEmpty
            if isKnown {
                let isMeanings = source == .meanings
                article = isMeanings ? Article(entries, size: size, onWord) : Article(thesaurus: entries, size: size, onWord)
                printable = { isMeanings ? Article(entries, size: 11, { _ in }) : Article(thesaurus: entries, size: 11, { _ in }) }
            }
            if article?.isEmpty == true { (article, printable) = (nil, nil) }
        }
        if let article {
            holder.show(article)
            DictionarySettings.store.change { $0.saw(word) }
        } else if isKnown, source == .thesaurus { holder.show(Note(tr("No Other Words"), tr("The thesaurus has nothing that goes with “\(word)”."))) } else {
            let near = file == nil && !isKnown ? WordNet.shared.near(word) : []
            holder.show(Note(tr("“\(word)” Was Not Found"), near.isEmpty ? tr("There is nothing about it in this dictionary.") : tr("Did you mean one of these?"), near, size: size, onWord))
        }
    }
    private func prepare(_ file: DictionaryFile) {
        guard preparing.insert(file.id).inserted else { return }
        Application.shared.loop.inBackground({ file.prepare() }) { [weak self] isReady in
            guard let self else { return }
            if isReady { preparing.remove(file.id); if file === self.file || source == .all { typed(field.text); show() } }
            else if file === self.file { holder.show(Note(tr("“\(file.name)” Cannot Be Read"), tr("Its files are damaged or incomplete."))) }
        }
    }
    func edit() { field.edit() }
    func changeSize(_ by: Double?) {
        let sizes = DictionarySettings.sizes, new = by.map { min(max(DictionarySettings.store.settings.size + $0, sizes.lowerBound), sizes.upperBound) } ?? DictionarySettings().size
        DictionarySettings.store.change { $0.size = new }
        show()
    }
    func forget() { DictionarySettings.store.change { $0.recent = [] }; if isRecent { typed("") } }
    /// After one was added.
    static func reopen() {
        let word = current?.word ?? ""
        current?.window.close()
        show()
        if !word.isEmpty { current?.look(up: word) }
    }
}

private final class Holder: View {
    private var scroller: ScrollView?
    func show(_ view: View) {
        scroller?.removeFromSuperview()
        let new = ScrollView(view)
        new.background = { $0.fieldBackground }
        scroller = new
        addSubview(new)
        setNeedsLayout()
        new.frame = bounds
        window?.accessibilityNeedsUpdate()
    }
    override func layout() { scroller?.frame = bounds }
}

/// When there is no article, with words to go on to.
private final class Note: View {
    private let title: Label, text: Label, links: [WordLink]
    init(_ title: String, _ text: String, _ words: [String] = [], size: Double = 15, _ onWord: @escaping (String) -> Void = { _ in }) {
        self.title = Label(title, font: Font(size: 20, weight: 600), alignment: .center, maxLines: 2)
        self.text = Label(text, font: Font(size: 13), isSecondary: true, alignment: .center, maxLines: 4)
        links = words.map { word in WordLink(word, font: Font(size: size)) { onWord(word) } }
        super.init()
        ([self.title, self.text] + links).forEach(addSubview)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 250 + Double(links.count) * 28) }
    override func layout() {
        let w = bounds.width - 60
        var y = 110.0
        for label in [title, text] { let h = label.naturalSize(forWidth: w).height; label.frame = Rect(30, y, w, h); y += h + 8 }
        y += 8
        for link in links { let size = link.naturalSize(); link.frame = Rect(((bounds.width - size.width) / 2).rounded(), y, size.width, size.height); y += 28 }
    }
}
