import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum Page: Int, CaseIterable { case samples, characters, facts; var title: String { switch self { case .samples: tr("Samples"); case .characters: tr("Characters"); case .facts: tr("Information") } } }

/// Everything about one typeface.
final class Detail: View {
    let family: Family
    private(set) var page: Page
    private let title: Label, note: Label, buttons: Stack, styles: PopUpButton, sample: TextField, size: Slider
    private var body: View?, face: Face
    init(_ family: Family, page: Page, note: String, buttons: [View]) {
        (self.family, self.page, face) = (family, page, family.main)
        title = Label(family.name, font: Font(size: 22, weight: 600))
        title.isHeading = true
        self.note = Label(note, font: Font(size: 12), isSecondary: true)
        self.buttons = Stack(.horizontal, spacing: 8, buttons)
        styles = PopUpButton(family.faces.map(\.style), selected: family.faces.firstIndex(of: family.main) ?? 0)
        styles.accessibilityLabel = tr("Style")
        let settings = FontsSettings.store.settings
        sample = TextField(settings.sample, placeholder: tr("Type a sample"))
        sample.accessibilityLabel = tr("Sample")
        size = Slider(log(settings.size), in: log(FontsSettings.sizes.lowerBound)...log(FontsSettings.sizes.upperBound))
        size.accessibilityLabel = tr("Size")
        super.init()
        ([title, self.note, self.buttons, styles, sample, size] as [View]).forEach(addSubview)
        styles.onChange = { [unowned self] i in face = family.faces[i]; show(self.page) }
        sample.onChange = { [unowned self] text in FontsSettings.store.change { $0.sample = text }; show(self.page) }
        size.onChange = { [unowned self] value in FontsSettings.store.change { $0.size = exp(value).rounded() }; show(self.page) }
        show(page)
    }
    func show(_ page: Page) {
        let isSame = page == self.page && body != nil, old = (body as? ScrollView)?.offset
        self.page = page
        body?.removeFromSuperview()
        let scroller: ScrollView
        switch page {
        case .samples: scroller = ScrollView(Samples(family, FontsSettings.store.settings))
        case .characters:
            let characters = Characters(face)
            scroller = ScrollView(characters)
            scroller.onScroll = { [unowned characters] in characters.scrolled() }
        case .facts: scroller = ScrollView(Inset(Facts.view(face), Insets(top: 8, left: 24, bottom: 24, right: 24)))
        }
        scroller.background = { $0.fieldBackground }
        body = scroller
        addSubview(scroller)
        (sample.isHidden, size.isHidden, styles.isHidden) = (page != .samples, page != .samples, page == .samples || family.faces.count < 2)
        setNeedsLayout()
        layout()
        if isSame, let old, page == .samples { scroller.scroll(to: old, animated: false) }
        window?.accessibilityNeedsUpdate()
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground); canvas.fill(Rect(0, Self.head - 1, bounds.width, 1), theme.separator) }
    private static let head = 104.0
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft, side = buttons.naturalSize()
        func put(_ view: View, _ x: Double, _ y: Double, _ width: Double, _ height: Double) { view.frame = Rect(rtl ? w - x - width : x, y, width, height) }
        put(title, 24, 12, w - side.width - 64, 28)
        put(note, 24, 40, w - side.width - 64, 16)
        put(buttons, w - 24 - side.width, 18, side.width, side.height)
        put(sample, 24, 67, max(120, w - 24 - 24 - 200), 26)
        put(size, w - 24 - 176, 69, 176, 22)
        put(styles, 24, 67, 240, 26)
        body?.frame = Rect(0, Self.head, w, max(0, bounds.height - Self.head))
    }
}

/// The sample in each of the styles, on as many lines as it needs.
private final class Samples: View {
    private let family: Family, settings: FontsSettings
    private var names: [CachedText], rows: [TextLayout?] = [], made: (width: Double, color: Color)?
    init(_ family: Family, _ settings: FontsSettings) {
        (self.family, self.settings) = (family, settings)
        names = family.faces.map { _ in CachedText() }
        super.init()
    }
    private func text(_ face: Face) -> String { settings.sample.trimmingCharacters(in: .whitespaces).isEmpty ? Files.sample(face) : settings.sample }
    private func make(_ width: Double) {
        guard made == nil || made! != (width, theme.text) else { return }
        made = (width, theme.text)
        rows = family.faces.map { face in Files.file(face).map { TextLayout(text(face), font: Font($0, size: settings.size), color: theme.text, maxLines: 8, maxWidth: max(40, width - 48)) } }
    }
    private func height(_ i: Int) -> Double { (rows[i]?.height ?? settings.size * 1.4).rounded(.up) + 40 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { make(width ?? 500); return Size(width ?? 500, rows.indices.reduce(16) { $0 + height($1) }) }
    override func draw(_ canvas: Canvas) {
        make(bounds.width)
        let seen = (superview?.superview as? ScrollView ?? superview as? ScrollView)?.visibleRect ?? bounds
        var y = 8.0
        for (i, face) in family.faces.enumerated() {
            let high = height(i)
            defer { y += high }
            guard y + high > seen.y, y < seen.y + seen.height else { continue }
            names[i].draw(face.style, in: Rect(24, y + 8, bounds.width - 48, 16), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
            if let layout = rows[i] { canvas.draw(layout, at: Point(24, y + 28)) }
            if i > 0 { canvas.fill(Rect(24, y, bounds.width - 48, 1), theme.separator) }
        }
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: family.faces.map { "\($0.style): \(text($0))" }.joined(separator: "; ")) }
}

/// All characters of one style. A click shows one large, with its name.
final class Characters: Control {
    private let file: FontFile?, characters: [UInt32]
    private var chosen: Int? { didSet { if chosen != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private var texts = [CachedText(), CachedText(), CachedText()]
    private static let cell = 52.0, margin = 24.0, foot = 92.0
    init(_ face: Face) {
        file = Files.file(face)
        characters = (file?.characters ?? []).filter { c in Unicode.Scalar(c).map { !$0.properties.isWhitespace && ![.control, .format].contains($0.properties.generalCategory) } ?? false }
        super.init()
    }
    private var columns: Int { max(1, Int((bounds.width - 2 * Self.margin) / Self.cell)) }
    private var scroller: ScrollView? { superview?.superview as? ScrollView ?? superview as? ScrollView }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let columns = max(1, Int(((width ?? 600) - 2 * Self.margin) / Self.cell))
        return Size(width ?? 600, Double((characters.count + columns - 1) / columns) * Self.cell + 2 * Self.margin + Self.foot)
    }
    private func place(_ i: Int) -> Rect {
        let column = Theme.isRightToLeft ? columns - 1 - i % columns : i % columns, left = ((bounds.width - Double(columns) * Self.cell) / 2).rounded()
        return Rect(left + Double(column) * Self.cell, Self.margin + Double(i / columns) * Self.cell, Self.cell, Self.cell)
    }
    static func name(_ c: UInt32) -> String {
        guard let scalar = Unicode.Scalar(c) else { return "" }
        let name = scalar.properties.name ?? scalar.properties.nameAlias ?? ""
        return name.isEmpty ? tr("No Name") : name.lowercased().split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    static func code(_ c: UInt32) -> String { let hex = String(c, radix: 16, uppercase: true); return "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex }
    override func draw(_ canvas: Canvas) {
        guard let file else { return }
        let seen = scroller?.visibleRect ?? bounds, first = max(0, Int((seen.y - Self.margin) / Self.cell)) * columns, last = min(characters.count, (Int((seen.y + seen.height - Self.margin) / Self.cell) + 1) * columns)
        if first < last {
            for i in first..<last {
                let r = place(i)
                if i == chosen { canvas.fill(r.insetBy(2), radius: 8, theme.accent) } else { canvas.stroke(r.insetBy(2), radius: 8, width: 1, theme.separator) }
                canvas.draw(characters[i], of: file, size: 24, in: r, i == chosen ? theme.onAccent : theme.text)
            }
        }
        // Below what is seen, about the one that was chosen.
        guard let chosen else { return }
        let foot = Rect(0, seen.y + seen.height - Self.foot, bounds.width, Self.foot), c = characters[chosen], rtl = Theme.isRightToLeft, w = bounds.width - 140
        canvas.fill(foot, theme.windowBackground)
        canvas.fill(Rect(0, foot.y, foot.width, 1), theme.separator)
        canvas.draw(c, of: file, size: 50, in: Rect(rtl ? bounds.width - 104 : 16, foot.y, 88, foot.height), theme.text)
        texts[0].draw(Self.name(c), in: Rect(rtl ? 24 : 116, foot.y + 24, w, 20), font: Font(size: 15, weight: 600), color: theme.text, on: canvas)
        texts[1].draw(Self.code(c), in: Rect(rtl ? 24 : 116, foot.y + 46, w, 18), font: Font(size: 12), color: theme.secondaryText, on: canvas)
    }
    override func mouseDown(_ event: MouseEvent) {
        window?.focus(self)
        let seen = scroller?.visibleRect ?? bounds
        if chosen != nil, event.location.y > seen.y + seen.height - Self.foot { return }
        let first = max(0, Int((event.location.y - Self.margin) / Self.cell)) * columns
        chosen = (first..<(first + columns)).first { $0 < characters.count && place($0).contains(event.location) }
    }
    override func menu(for event: MouseEvent) -> Menu? { mouseDown(event); return chosen.map { _ in Menu([MenuItem(tr("Copy Character")) { [unowned self] in copy() }]) } }
    private func copy() { if let chosen, let scalar = Unicode.Scalar(characters[chosen]) { Clipboard.shared.copy(String(Character(scalar))) } }
    override func canPerform(_ command: EditCommand) -> Bool { command == .copy && chosen != nil }
    override func perform(_ command: EditCommand) { if command == .copy { copy() } }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, !characters.isEmpty else { return false }
        let forward = Theme.isRightToLeft ? -1 : 1
        let by = switch event.key { case .left: -forward; case .right: forward; case .up: -columns; case .down: columns; default: 0 }
        guard by != 0 else { return false }
        let to = chosen.map { $0 + by } ?? 0
        if characters.indices.contains(to) {
            chosen = to
            let r = place(to)
            scroller?.scrollToVisible(Rect(r.x, r.y - 4, r.width, r.height + Self.foot + 8))
        }
        return true
    }
    /// What is above all the rest moves along with it.
    func scrolled() { if chosen != nil { setNeedsDisplay() } }
    override var accessibility: Accessibility? { Accessibility(.label, label: tr("Characters"), value: chosen.map { "\(Self.name(characters[$0])), \(Self.code(characters[$0]))" } ?? tr("\(characters.count) characters", one: "\(characters.count) character", count: characters.count)) }
}

enum Facts {
    static func view(_ face: Face) -> View {
        let file = Files.file(face), names = FontNames(file?.table("name") ?? [])
        func row(_ name: String, _ value: String?) -> View? { value.flatMap { $0.isEmpty ? nil : LongFact(name, $0) } }
        let languages = Script.allCases.filter { face.languages.contains($0.rawValue) }.map(\.title)
        let kind = file.map { $0.table("CFF ").isEmpty && $0.table("CFF2").isEmpty ? "TrueType" : "OpenType" }.map { file!.table("fvar").isEmpty ? $0 : tr("\($0), variable") }
        let count = file.map { tr("\($0.characters.count.formatted()) characters", one: "\($0.characters.count.formatted()) character", count: $0.characters.count) + ", " + tr("\($0.glyphCount.formatted()) shapes", one: "\($0.glyphCount.formatted()) shape", count: $0.glyphCount) }
        let place = face.path.hasPrefix(NSHomeDirectory() + "/") ? "~" + face.path.dropFirst(NSHomeDirectory().count) : face.path
        return Stack(.vertical, spacing: 9, alignment: .fill, [
            row(tr("Full name"), face.name), row(tr("PostScript name"), names[.postscript]), row(tr("Style"), face.style), row(tr("Kind"), kind), row(tr("Version"), names[.version]), row(tr("Has"), count),
            row(tr("Languages"), languages.joined(separator: ", ")), row(tr("Designer"), names[.designer]), row(tr("Maker"), names[.maker]), row(tr("About"), names[.about]), row(tr("Copyright"), names[.copyright]), row(tr("Trademark"), names[.trademark]),
            row(tr("License"), names[.license]), row(tr("License at"), names[.licenseAddress]), row(tr("File"), place)].compactMap { $0 })
    }
}
/// A name, and something about it that may be long.
private final class LongFact: View {
    private let name: Label, value: Label
    private static let column = 130.0
    init(_ name: String, _ value: String) {
        (self.name, self.value) = (Label(name, font: Font(size: 13), isSecondary: true, alignment: .trailing), Label(value, font: Font(size: 13), maxLines: 14))
        super.init()
        addSubview(self.name); addSubview(self.value)
    }
    private func room(_ width: Double) -> Double { min(width - Self.column - 14, 620) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, value.naturalSize(forWidth: room(width ?? 500)).height) }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = room(bounds.width)
        name.frame = Rect(rtl ? bounds.width - Self.column : 0, 0, Self.column, name.naturalSize().height)
        value.frame = Rect(rtl ? bounds.width - Self.column - 14 - w : Self.column + 14, 0, w, bounds.height)
    }
}
