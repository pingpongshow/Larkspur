import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum Ink {
    /// Blue whatever the accent is, as yellow words could not be read.
    static var link: Color { Color(hex: Theme.appearance == .dark ? 0x74B4FF : 0x0B62D0) }
}

/// Text in which every word can be looked up with a click.
final class WordsView: View {
    private let text: String, font: Font, isSecondary: Bool, onWord: (String) -> Void
    private var laidOut: (layout: TextLayout, width: Double, color: Color)?
    private var hovered: Range<Int>? { didSet { if hovered != oldValue { setNeedsDisplay() } } }
    private var pressed: Range<Int>?
    private let editor: TextEditor
    init(_ text: String, font: Font, isSecondary: Bool = false, _ onWord: @escaping (String) -> Void) {
        (self.text, self.font, self.isSecondary, self.onWord, editor) = (text, font, isSecondary, onWord, TextEditor(text))
        super.init()
    }
    private func layout(_ width: Double) -> TextLayout {
        let color = isSecondary ? theme.secondaryText : theme.text
        if let laidOut, laidOut.width == width, laidOut.color == color { return laidOut.layout }
        let new = TextLayout(text, font: font, color: color, maxLines: 1000, maxWidth: width)
        laidOut = (new, width, color)
        return new
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, layout(width ?? 400).height.rounded(.up)) }
    private func word(at p: Point) -> Range<Int>? {
        let layout = layout(bounds.width), range = editor.word(at: layout.offset(at: p))
        // Beyond the end of a line there is none.
        guard !range.isEmpty, layout.rects(for: range).contains(where: { $0.contains(p) }), string(range).contains(where: \.isLetter) else { return nil }
        return range
    }
    private func string(_ range: Range<Int>) -> String { String(decoding: Array(text.utf16)[range], as: UTF16.self) }
    override var cursor: CursorShape { hovered == nil ? .arrow : .pointingHand }
    override func mouseMoved(_ event: MouseEvent) { hovered = word(at: event.location) }
    override func mouseExited() { hovered = nil }
    override func mouseDown(_ event: MouseEvent) { pressed = word(at: event.location) }
    override func mouseUp(_ event: MouseEvent) {
        if let pressed, word(at: event.location) == pressed { onWord(string(pressed)) }
        pressed = nil
    }
    override func menu(for event: MouseEvent) -> Menu? {
        let text = text
        return Menu((word(at: event.location).map { [string($0)] } ?? []).map { word in MenuItem(tr("Look Up “\(word)”")) { [weak self] in self?.onWord(word) } } + [MenuItem(tr("Copy")) { Clipboard.shared.copy(text) }])
    }
    override func draw(_ canvas: Canvas) {
        let layout = layout(bounds.width)
        canvas.draw(layout, at: Point(0, 0))
        if let hovered { for r in layout.rects(for: hovered) { canvas.fill(Rect(r.x, r.y + r.height - 1.5, r.width, 1), isSecondary ? theme.secondaryText : theme.text) } }
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: text) }
}

/// A word to go on to.
final class WordLink: PressControl {
    private let word: String, font: Font, action: () -> Void
    private var laidOut: (TextLayout, Color)?, isHovered = false
    init(_ word: String, font: Font, _ action: @escaping () -> Void) { (self.word, self.font, self.action) = (word, font, action); super.init() }
    override func press() { action() }
    override var cursor: CursorShape { .pointingHand }
    override func mouseEntered() { isHovered = true; setNeedsDisplay() }
    override func mouseExited() { isHovered = false; setNeedsDisplay() }
    private func layout(_ color: Color) -> TextLayout {
        if let laidOut, laidOut.1 == color { return laidOut.0 }
        let new = TextLayout(control: word, font: font, color: color)
        laidOut = (new, color)
        return new
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let l = layout(Ink.link); return Size(l.width.rounded(.up), l.height.rounded(.up)) }
    override func menu(for event: MouseEvent) -> Menu? { let word = word; return Menu([MenuItem(tr("Copy")) { Clipboard.shared.copy(word) }]) }
    override func draw(_ canvas: Canvas) {
        let l = layout(Ink.link)
        canvas.draw(l, at: Point(0, 0))
        if isHovered { canvas.fill(Rect(0, bounds.height - 1.5, l.width, 1), Ink.link) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: word); out.actions = [.press]; return out }
}

/// Words one after another, on as many lines as they need, after a small title.
final class WordsRow: View {
    private let title: Label, links: [WordLink], inset: Double
    init(_ title: String, _ words: [String], size: Double, _ onWord: @escaping (String) -> Void) {
        self.title = Label(title, font: Font(size: size - 2, weight: 600), isSecondary: true)
        links = words.map { word in WordLink(word, font: Font(size: size)) { onWord(word) } }
        inset = (size * 6.2).rounded()
        super.init()
        addSubview(self.title)
        links.forEach(addSubview)
    }
    @discardableResult private func arrange(_ width: Double, _ places: Bool) -> Double {
        var x = inset, y = 0.0, height = 0.0
        for link in links {
            let size = link.naturalSize()
            if x > inset, x + size.width > width { x = inset; y += height + 4 }
            height = size.height
            let w = min(size.width, width - inset)
            if places { link.frame = Rect(Theme.isRightToLeft ? width - x - w : x, y, w, size.height) }
            x += size.width + 14
        }
        if places { let size = title.naturalSize(); title.frame = Rect(Theme.isRightToLeft ? width - inset + 8 : 0, max(0, (height - size.height) / 2), inset - 8, size.height) }
        return y + height
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, arrange(width ?? 400, false)) }
    override func layout() { arrange(bounds.width, true) }
}

/// Everything about one word, from one source.
final class Article: View {
    private struct Part { var view: View, inset: Double, gap: Double }
    private var parts: [Part] = []
    private static let margin = 32.0

    private func add(_ view: View, inset: Double = 0, gap: Double) { parts.append(Part(view: view, inset: inset, gap: gap)); addSubview(view) }
    private func head(_ word: String, _ size: Double) {
        let label = Label(word, font: Font(size: (size * 2.1).rounded(), weight: 600, family: "Noto Serif"), maxLines: 3)
        label.isHeading = true
        add(label, gap: parts.isEmpty ? 24 : parts.last?.view is SectionBar ? size * 0.6 : size * 2.4)
    }
    private func title(_ text: String, _ size: Double, gap: Double) { let label = Label(text, font: Font(size: size, weight: 700)); label.color = Ink.link; label.isHeading = true; add(label, gap: gap) }

    /// What a word means.
    init(_ entries: [WordNet.Entry], size: Double, _ onWord: @escaping (String) -> Void) {
        super.init()
        meanings(entries, size, onWord)
    }
    private func meanings(_ entries: [WordNet.Entry], _ size: Double, _ onWord: @escaping (String) -> Void) {
        var last: String?
        for entry in entries {
            if entry.word != last { head(entry.word, size); last = entry.word }
            title(entry.kind.title, size, gap: size)
            for (i, sense) in entry.senses.enumerated() {
                let many = entry.senses.count > 1
                if many { add(Number(i + 1, size: size), gap: size * 0.75) }
                add(WordsView(sense.definition, font: Font(size: size), onWord), inset: size * 2.1, gap: many ? -1 : size * 0.6)
                for example in sense.examples { add(WordsView("“\(example)”", font: Font(size: size - 1), isSecondary: true, onWord), inset: size * 2.1, gap: 3) }
            }
        }
        source("WordNet 3.0 © 2006 Princeton University", size)
    }
    /// Which words mean the same, the opposite, and so on.
    init(thesaurus entries: [WordNet.Entry], size: Double, _ onWord: @escaping (String) -> Void) {
        super.init()
        thesaurus(entries, size, onWord)
    }
    private func thesaurus(_ entries: [WordNet.Entry], _ size: Double, _ onWord: @escaping (String) -> Void) {
        let start = parts.count
        var last: String?
        for entry in entries {
            let senses = entry.senses.filter { !$0.synonyms.isEmpty || !$0.others.isEmpty }
            guard !senses.isEmpty else { continue }
            if entry.word != last { head(entry.word, size); last = entry.word }
            title(entry.kind.title, size, gap: size)
            for sense in senses {
                add(WordsView(sense.definition, font: Font(size: size - 1), isSecondary: true, onWord), gap: size)
                if !sense.synonyms.isEmpty { add(WordsRow(tr("The same"), sense.synonyms, size: size, onWord), gap: 6) }
                for relation in WordNet.Relation.allCases { if let words = sense.others[relation] { add(WordsRow(relation.title, words, size: size, onWord), gap: 6) } }
            }
        }
        if parts.count > start { source("WordNet 3.0 © 2006 Princeton University", size) }
    }
    var isEmpty: Bool { parts.isEmpty }
    /// From a dictionary that only has text.
    init(_ word: String, texts: [String], from name: String, size: Double, _ onWord: @escaping (String) -> Void) {
        super.init()
        text(texts, from: name, size, onWord)
    }
    private func text(_ texts: [String], from name: String, _ size: Double, _ onWord: @escaping (String) -> Void) {
        for text in texts {
            var lines = text.components(separatedBy: "\n")
            head(lines.removeFirst().replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: ""), size * 0.72)
            for line in lines where !line.allSatisfy(\.isWhitespace) {
                let depth = Double(line.prefix { $0 == " " }.count)
                add(WordsView(line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: ""), font: Font(size: size), isSecondary: depth > 0, onWord), inset: min(depth, 8) * 6, gap: 5)
            }
        }
        source(name, size)
    }
    /// One source after another, as All on the Mac, each under its name.
    init(all entries: [WordNet.Entry], files: [(name: String, texts: [String])], size: Double, _ onWord: @escaping (String) -> Void) {
        super.init()
        func section(_ name: String, _ fill: () -> Void) {
            let start = parts.count
            add(SectionBar(name, size: size), gap: parts.isEmpty ? 18 : size * 2.4)
            fill()
            // A source with nothing to say about the word is left out.
            if parts.count == start + 1 { parts.removeLast().view.removeFromSuperview() }
        }
        if !entries.isEmpty {
            section(tr("Dictionary")) { meanings(entries, size, onWord) }
            section(tr("Thesaurus")) { thesaurus(entries, size, onWord) }
        }
        for file in files where !file.texts.isEmpty { section(file.name) { text(file.texts, from: file.name, size, onWord) } }
    }
    private func source(_ text: String, _ size: Double) { add(Label(text, font: Font(size: 11.5), isSecondary: true, maxLines: 2), gap: size * 2.4) }

    @discardableResult private func arrange(_ whole: Double, _ places: Bool) -> Double {
        let width = min(whole - 2 * Self.margin, 760), rtl = Theme.isRightToLeft
        var y = 0.0, before = 0.0
        for part in parts {
            // A negative gap: beside the one before.
            let top = part.gap < 0 ? before : y + part.gap.rounded(), inset = part.inset.rounded(), w = width - inset
            let height = part.view.naturalSize(forWidth: w).height
            if places { part.view.frame = Rect(rtl ? whole - Self.margin - inset - w : Self.margin + inset, top, w, height) }
            (before, y) = (top, max(y, top + height))
        }
        return y + 28
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 600, arrange(width ?? 600, false)) }
    override func layout() { arrange(bounds.width, true) }
}

/// The name of a source in All, over a line.
private final class SectionBar: View {
    private let title: String, size: Double
    private var text = CachedText()
    init(_ title: String, size: Double) {
        (self.title, self.size) = (title, size)
        super.init()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, (size * 1.9).rounded()) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
        text.draw(title.uppercased(), in: Rect(0, 0, bounds.width, bounds.height - 4), font: Font(size: (size * 0.78).rounded(), weight: 700), color: theme.secondaryText, alignment: Theme.isRightToLeft ? .trailing : .leading, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.heading, label: title) }
}

/// The number of a meaning.
private final class Number: View {
    private let number: Int, size: Double
    private var text = CachedText()
    init(_ number: Int, size: Double) { (self.number, self.size) = (number, size); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(size * 1.6, TextLayout("1", font: Font(size: size), color: .init(0, 0, 0)).height.rounded(.up)) }
    override func draw(_ canvas: Canvas) {
        let w = size * 1.6
        text.draw("\(number)", in: Rect(Theme.isRightToLeft ? bounds.width - w : 0, 0, w, bounds.height), font: Font(size: size, weight: 600), color: theme.secondaryText, alignment: .trailing, on: canvas)
    }
}
