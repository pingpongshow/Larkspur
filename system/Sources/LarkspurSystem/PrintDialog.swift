import Foundation
@_spi(Shell) import LarkspurKit

/// Asks how to print something, and prints it.
public final class PrintDialog {
    private static var open: [PrintDialog] = []
    private let window: Window, title: String, pages: Int, current: Int
    private let prepare: (@escaping (Data?) -> Void) -> Void, ending: String
    private let printer = PopUpButton([]), copies = TextField("1"), range: PopUpButton, from: TextField, twoSided = Switch()
    private let words = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 2), go: Button
    private var shown: [Printers.Printer] = [], watching: Observation?
    private var isPrinting = false { didSet { refresh() } }

    /// `prepare` makes the file to print, a PDF document or a picture with the
    /// given ending. `current` is the page one is at, from 1.
    public static func show(_ title: String, pages: Int = 1, current: Int = 1, ending: String, on parent: Window, _ prepare: @escaping (@escaping (Data?) -> Void) -> Void) {
        let dialog = PrintDialog(title, pages, current, ending, parent, prepare)
        open.append(dialog)
        dialog.window.activate()
    }
    private init(_ title: String, _ pages: Int, _ current: Int, _ ending: String, _ parent: Window, _ prepare: @escaping (@escaping (Data?) -> Void) -> Void) {
        (self.title, self.pages, self.current, self.ending, self.prepare) = (title, pages, current, ending, prepare)
        range = PopUpButton(["All", "Current Page", "Some Pages"])
        from = TextField("1–\(pages)")
        go = Button("Print", style: .prominent) {}
        let cancel = Button("Cancel") {}
        (go.isDefault, cancel.isCancel) = (true, true)
        (printer.accessibilityLabel, copies.accessibilityLabel, range.accessibilityLabel, from.accessibilityLabel, twoSided.accessibilityLabel) = ("Printer", "Copies", "Pages", "Which Pages", "Two-sided")
        let some = Row("Which pages", note: "Such as 1–3, 7", Sized(from, Size(130, 28)))
        from.isEnabled = false
        let card = Card([Row("Printer", share: 0.6, printer), Row("Copies", Sized(copies, Size(60, 28)))] + (pages > 1 ? [Row("Pages", range), some, Row("Print on both sides", twoSided)] : []))
        let heading = Label("Print “\(title)”", font: Font(size: 13, weight: 700))
        heading.isHeading = true
        let buttons = Stack(.horizontal, spacing: 8, [words, cancel, go]).stretching(words)
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [heading, card, buttons])
        let size = Size(420, stack.naturalSize(forWidth: 420).height.rounded(.up))
        window = Window(title: "Print", size: size, minimumSize: size, kind: .sheet(on: parent))
        window.shouldClose = { false }
        window.content.addSubview(Filling(stack))
        range.onChange = { [unowned self] choice in
            from.isEnabled = choice == 2
            refresh()
            if choice == 2 { window.focus(from); from.selectAll() }
        }
        (copies.onChange, from.onChange) = ({ [unowned self] _ in refresh() }, { [unowned self] _ in refresh() })
        printer.onChange = { [unowned self] _ in refresh() }
        cancel.action = { [unowned self] in close() }
        go.action = { [unowned self] in print() }
        watching = Printers.shared.observe { [weak self] in self?.refresh() }
        Printers.shared.read()
        refresh()
        window.focus(copies)
        copies.selectAll()
    }
    private func close() {
        window.close()
        Self.open.removeAll { $0 === self }
    }
    private var copyCount: Int? { Int(copies.text.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? $0 : nil } }
    private var chosenPages: String? { range.selected == 0 ? "" : range.selected == 1 ? "\(current)" : Self.pages(from.text, of: pages) }
    private func refresh() {
        let all = Printers.shared.all
        if all != shown || all.isEmpty {
            let id = shown.indices.contains(printer.selected) ? shown[printer.selected].id : nil
            shown = all
            printer.choices = all.isEmpty ? [Printers.shared.hasLooked ? "No Printer" : "Looking for printers…"] : all.map(\.title)
            printer.selected = all.firstIndex { $0.id == id } ?? all.firstIndex(where: \.isUsual) ?? 0
            printer.superview?.setNeedsLayout()
        }
        printer.isEnabled = !shown.isEmpty
        let hasNone = Printers.shared.hasLooked && shown.isEmpty
        go.title = hasNone ? "Printers…" : "Print"
        go.isEnabled = hasNone || !shown.isEmpty && copyCount != nil && chosenPages != nil && !isPrinting
        words.text = isPrinting ? "Printing…" : hasNone ? "Add a printer in Settings first." : copyCount == nil ? "Copies can be 1 to 999." : chosenPages == nil ? "The pages go from 1 to \(pages)."
            : shown.indices.contains(printer.selected) ? shown[printer.selected].problem.map { $0 + "." } ?? "" : ""
        window.accessibilityNeedsUpdate()
    }
    private func print() {
        guard !shown.isEmpty else { close(); return SettingsApp.open(.printers) }
        guard shown.indices.contains(printer.selected), let copyCount, let chosenPages, !isPrinting else { return }
        let to = shown[printer.selected], isTwoSided = twoSided.isOn && pages > 1
        isPrinting = true
        func failed(_ why: String) {
            isPrinting = false
            Alert("“\(title)” can’t be printed.", message: why, style: .warning).show(on: window)
        }
        prepare { [self] data in
            guard let data else { return failed("It could not be read.") }
            let path = NSTemporaryDirectory() + "larkspur-print-\(getpid())-\(UInt32.random(in: 0 ... .max)).\(ending)"
            guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else { return failed("There is not enough room for it.") }
            Printers.shared.print(path, on: to, title: title, copies: copyCount, pages: chosenPages, twoSided: isTwoSided) { [self] problem in
                unlink(path)
                if let problem { failed(problem.isEmpty ? "The printer did not accept it." : problem) } else { close() }
            }
        }
    }
    /// Pages as people write them, the way CUPS wants them, or nil if there are no such.
    static func pages(_ text: String, of count: Int) -> String? {
        var out: [ClosedRange<Int>] = []
        for part in text.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let ends = part.replacingOccurrences(of: "–", with: "-").split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard ends.count <= 2, let first = ends[0], let last = ends[ends.count - 1], first >= 1, last <= count, first <= last else { return nil }
            out.append(first...last)
        }
        guard !out.isEmpty else { return nil }
        // CUPS prints them in their order in the document, and wants them so.
        var merged: [ClosedRange<Int>] = []
        for range in out.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1 { merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound) } else { merged.append(range) }
        }
        return merged.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",")
    }
}
