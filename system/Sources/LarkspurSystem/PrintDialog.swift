import Foundation
@_spi(Shell) import LarkspurKit

/// Asks how to print something, and prints it or saves it as a PDF document.
public final class PrintDialog {
    private static var open: [PrintDialog] = []

    /// What is printed: pages the app lays out here, or a file it makes.
    private enum Source {
        case pages(PrintPages)
        /// A PDF document or a picture with the given ending, and the page one is at, from 1.
        case file(pages: Int, current: Int, ending: String, prepare: (@escaping (Data?) -> Void) -> Void)
        /// A PDF document that is laid out anew for the paper, such as a web page, with how many pages it has.
        case flowing(Flowing)
    }
    public typealias Flowing = (_ paper: PaperSize, _ isLandscape: Bool, _ done: @escaping (Data?, Int) -> Void) -> Void
    /// The document for the paper that is chosen, once it is made.
    private var flowed: (paper: String, isLandscape: Bool, pdf: Data?)?

    // Made last, once its rows are known.
    private var window: Window!
    private let title: String, source: Source
    private var pages: Int, current: Int
    private let printer = PopUpButton([]), copies = TextField("1"), range: PopUpButton, from: TextField, twoSided = Switch()
    private let paper = PopUpButton(PaperSize.all.map(\.name)), orientation = PopUpButton([tr("Portrait"), tr("Landscape")])
    private let words = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 2), go: Button, savePDF: Button
    private let card: Card, some: Row
    private var shown: [Printers.Printer] = [], watching: Observation?
    private var isBusy = false { didSet { refresh() } }

    /// Prints pages that the app has laid out. Paper and orientation can be chosen,
    /// and the pages are laid out again for them.
    public static func show(_ pages: PrintPages, current: Int = 1, on parent: Window) {
        present(PrintDialog(pages.title, .pages(pages), parent, current: current))
    }
    /// `prepare` makes the file to print, a PDF document or a picture with the
    /// given ending. `current` is the page one is at, from 1.
    public static func show(_ title: String, pages: Int = 1, current: Int = 1, ending: String, on parent: Window, _ prepare: @escaping (@escaping (Data?) -> Void) -> Void) {
        present(PrintDialog(title, .file(pages: pages, current: current, ending: ending, prepare: prepare), parent, current: current))
    }
    /// Prints what lays itself out for the paper, such as a web page. `prepare` gives a
    /// PDF document for the paper, and how many pages it has.
    public static func show(_ title: String, flowing prepare: @escaping Flowing, on parent: Window) {
        let dialog = PrintDialog(title, .flowing(prepare), parent, current: 1)
        present(dialog)
        dialog.relayout()
    }
    /// Saves what lays itself out as a PDF document on the usual paper, after asking where.
    public static func saveAsPDF(_ title: String, flowing prepare: @escaping Flowing, on parent: Window) {
        FileDialog.save(tr("Export as PDF"), name: fileName(title), [FileDialog.Kind(tr("PDF Document"), ["pdf"])], in: UserFolder.documents.path, on: parent) { [weak parent] answer in
            guard let path = answer?.files.first else { return }
            prepare(PaperSize.usual, false) { pdf, _ in
                Application.shared.loop.inBackground({ () -> String? in
                    guard let pdf else { return tr("The pages could not be made.") }
                    do { try pdf.write(to: URL(fileURLWithPath: path), options: .atomic); return nil } catch { return error.localizedDescription }
                }) { problem in
                    if let problem { Alert(tr("“\(title)” can’t be saved."), message: problem, style: .warning).show(on: parent) }
                }
            }
        }
    }
    /// Saves pages as a PDF document without printing, after asking where.
    public static func saveAsPDF(_ pages: PrintPages, on parent: Window) {
        FileDialog.save(tr("Export as PDF"), name: fileName(pages.title), [FileDialog.Kind(tr("PDF Document"), ["pdf"])], in: UserFolder.documents.path, on: parent) { [weak parent] answer in
            guard let path = answer?.files.first else { return }
            let pdf = pages.pdf()
            Application.shared.loop.inBackground({ () -> String? in
                guard let pdf else { return tr("The pages could not be made.") }
                do { try pdf.write(to: URL(fileURLWithPath: path), options: .atomic); return nil } catch { return error.localizedDescription }
            }) { problem in
                if let problem { Alert(tr("“\(pages.title)” can’t be saved."), message: problem, style: .warning).show(on: parent) }
            }
        }
    }
    private static func present(_ dialog: PrintDialog) {
        open.append(dialog)
        dialog.window.activate()
    }

    private init(_ title: String, _ source: Source, _ parent: Window, current: Int) {
        (self.title, self.source, self.current) = (title, source, max(1, current))
        switch source {
        case .pages(let laid): pages = laid.pageCount
        case .file(let count, _, _, _): pages = max(1, count)
        case .flowing: pages = 1
        }
        range = PopUpButton([tr("All"), tr("Current Page"), tr("Some Pages")])
        from = TextField(tr("1–\(pages)"))
        go = Button(tr("Print"), style: .prominent) {}
        savePDF = Button(tr("Save as PDF…")) {}
        let cancel = Button(tr("Cancel")) {}
        (go.isDefault, cancel.isCancel) = (true, true)
        (printer.accessibilityLabel, copies.accessibilityLabel, range.accessibilityLabel, from.accessibilityLabel, twoSided.accessibilityLabel) = (tr("Printer"), tr("Copies"), tr("Pages"), tr("Which Pages"), tr("Two-sided"))
        (paper.accessibilityLabel, orientation.accessibilityLabel) = (tr("Paper Size"), tr("Orientation"))
        some = Row(tr("Which pages"), note: tr("Such as 1–3, 7"), Sized(from, Size(130, 28)))
        from.isEnabled = false
        card = Card([])
        let heading = Label(tr("Print “\(title)”"), font: Font(size: 13, weight: 700))
        heading.isHeading = true
        let buttons = Stack(.horizontal, spacing: 8, [savePDF, words, cancel, go]).stretching(words)
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [heading, card, buttons])
        if case .pages(let laid) = source {
            paper.selected = PaperSize.all.firstIndex(of: laid.setup.paper) ?? 0
            orientation.selected = laid.setup.isLandscape ? 1 : 0
        } else if case .flowing = source { paper.selected = PaperSize.all.firstIndex(of: PaperSize.usual) ?? 0 }
        card.show(rows)
        let size = Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up))
        window = Window(title: tr("Print"), size: size, minimumSize: size, kind: .sheet(on: parent))
        window.shouldClose = { false }
        window.content.addSubview(Filling(stack))
        range.onChange = { [unowned self] choice in
            from.isEnabled = choice == 2
            refresh()
            if choice == 2 { window.focus(from); from.selectAll() }
        }
        (copies.onChange, from.onChange) = ({ [unowned self] _ in refresh() }, { [unowned self] _ in refresh() })
        printer.onChange = { [unowned self] _ in refresh() }
        paper.onChange = { [unowned self] _ in relayout() }
        orientation.onChange = { [unowned self] _ in relayout() }
        cancel.action = { [unowned self] in close() }
        go.action = { [unowned self] in print() }
        savePDF.action = { [unowned self] in save() }
        watching = Printers.shared.observe { [weak self] in self?.refresh() }
        Printers.shared.read()
        refresh()
        window.focus(copies)
        copies.selectAll()
    }

    /// New rows each time, for the controls that stay: those leave the rows they were in.
    private var rows: [View] {
        for control: View in [printer, copies, paper, orientation, range, some, twoSided] { control.removeFromSuperview() }
        var rows: [View] = [Row(tr("Printer"), share: 0.6, printer), Row(tr("Copies"), Sized(copies, Size(60, 28)))]
        switch source { case .pages, .flowing: rows += [Row(tr("Paper size"), paper), Row(tr("Orientation"), orientation)]; case .file: break }
        if pages > 1 { rows += [Row(tr("Pages"), note: tr("\(pages) in all"), range), some, Row(tr("Print on both sides"), twoSided)] }
        return rows
    }
    private func showRows() {
        card.show(rows)
        // What is in it says how tall it wants to be; what fills the window, only how tall it is.
        guard let stack = (window.content.subviews.first as? Filling)?.inner else { return }
        window.resizeContent(to: Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up)))
    }

    /// Paper or orientation changed: the pages are laid out for them again.
    private func relayout() {
        if case .flowing(let prepare) = source {
            let chosen = (PaperSize.all[paper.selected], orientation.selected == 1)
            isBusy = true
            prepare(chosen.0, chosen.1) { [weak self] pdf, count in
                guard let self, PaperSize.all[paper.selected] == chosen.0, (orientation.selected == 1) == chosen.1 else { return }
                flowed = (chosen.0.name, chosen.1, pdf)
                let before = pages
                pages = max(1, count)
                current = min(current, pages)
                if range.selected != 2 { from.text = tr("1–\(pages)") }
                isBusy = false
                if before != pages { showRows() }
            }
            return
        }
        guard case .pages(let laid) = source else { return }
        laid.setup.paper = PaperSize.all[paper.selected]
        laid.setup.isLandscape = orientation.selected == 1
        let before = pages
        pages = laid.pageCount
        current = min(current, pages)
        if range.selected != 2 { from.text = tr("1–\(pages)") }
        if before != pages { showRows() }
        refresh()
    }

    private func close() {
        window.close()
        Self.open.removeAll { $0 === self }
    }
    private var copyCount: Int? { Int(copies.text.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? $0 : nil } }
    private var chosenPages: String? { pages == 1 || range.selected == 0 ? "" : range.selected == 1 ? "\(current)" : Self.pages(from.text, of: pages) }
    private func refresh() {
        let all = Printers.shared.all
        if all != shown || all.isEmpty {
            let id = shown.indices.contains(printer.selected) ? shown[printer.selected].id : nil
            shown = all
            printer.choices = all.isEmpty ? [Printers.shared.hasLooked ? tr("No Printer") : tr("Looking for printers…")] : all.map(\.title)
            printer.selected = all.firstIndex { $0.id == id } ?? all.firstIndex(where: \.isUsual) ?? 0
            printer.superview?.setNeedsLayout()
        }
        printer.isEnabled = !shown.isEmpty
        let hasNone = Printers.shared.hasLooked && shown.isEmpty
        go.title = hasNone ? tr("Printers…") : tr("Print")
        go.isEnabled = hasNone || !shown.isEmpty && copyCount != nil && chosenPages != nil && !isBusy
        savePDF.isEnabled = !isBusy
        words.text = isBusy ? tr("Making the pages…") : hasNone ? tr("No printer yet: save it as a PDF.") : copyCount == nil ? tr("Copies can be 1 to 999.") : chosenPages == nil ? tr("The pages go from 1 to \(pages).")
            : shown.indices.contains(printer.selected) ? shown[printer.selected].problem.map { $0 + "." } ?? "" : ""
        window.accessibilityNeedsUpdate()
    }

    private func failed(_ why: String, saving: Bool = false) {
        isBusy = false
        Alert(saving ? tr("“\(title)” can’t be saved.") : tr("“\(title)” can’t be printed."), message: why, style: .warning).show(on: window)
    }

    /// The document as a file of its kind: a PDF, or a picture for a picture.
    private func make(_ done: @escaping (Data?, String) -> Void) {
        switch source {
        case .pages(let laid): done(laid.pdf(), "pdf")
        case .file(_, _, let ending, let prepare): prepare { done($0, ending) }
        case .flowing(let prepare):
            let paper = PaperSize.all[self.paper.selected], isLandscape = orientation.selected == 1
            if let flowed, flowed.paper == paper.name, flowed.isLandscape == isLandscape { return done(flowed.pdf, "pdf") }
            prepare(paper, isLandscape) { pdf, _ in done(pdf, "pdf") }
        }
    }

    private func print() {
        guard !shown.isEmpty else { close(); return SettingsApp.open(.printers) }
        guard shown.indices.contains(printer.selected), let copyCount, let chosenPages, !isBusy else { return }
        let to = shown[printer.selected], isTwoSided = twoSided.isOn && pages > 1
        var media: String?
        if case .pages(let laid) = source { media = Self.media(laid.setup.paper) }
        if case .flowing = source { media = Self.media(PaperSize.all[paper.selected]) }
        isBusy = true
        make { [self] data, ending in
            guard let data else { return failed(tr("It could not be read.")) }
            let path = NSTemporaryDirectory() + "larkspur-print-\(getpid())-\(UInt32.random(in: 0 ... .max)).\(ending)"
            guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else { return failed(tr("There is not enough room for it.")) }
            Printers.shared.print(path, on: to, title: title, copies: copyCount, pages: chosenPages, twoSided: isTwoSided, media: media) { [self] problem in
                unlink(path)
                if let problem { failed(problem.isEmpty ? tr("The printer did not accept it.") : problem) } else { close() }
            }
        }
    }

    /// Saves it as a PDF document; a picture goes on a page of its own size.
    private func save() {
        guard !isBusy else { return }
        let name = Self.fileName(title)
        FileDialog.save(tr("Save as PDF"), name: name, [FileDialog.Kind(tr("PDF Document"), ["pdf"])], in: UserFolder.documents.path, on: window) { [weak self] answer in
            guard let self, let path = answer?.files.first else { return }
            self.write(to: path)
        }
    }
    private func write(to path: String) {
        isBusy = true
        make { [self] data, ending in
            guard let data else { return failed(tr("It could not be read."), saving: true) }
            let pdf = ending == "pdf" ? data : Self.pictureAsPDF(data, title: title)
            guard let pdf else { return failed(tr("The picture could not be read."), saving: true) }
            Application.shared.loop.inBackground({ () -> String? in
                do { try pdf.write(to: URL(fileURLWithPath: path), options: .atomic); return nil } catch { return error.localizedDescription }
            }) { [self] problem in
                if let problem { failed(problem, saving: true) } else { close() }
            }
        }
    }

    /// How many pages a PDF document has: the page tree's root counts them all, and
    /// failing that, the pages themselves are counted.
    public static func pageCount(_ pdf: Data) -> Int {
        let text = String(decoding: pdf, as: UTF8.self)
        func numbers(after key: String) -> [Int] {
            var found: [Int] = [], rest = text[...]
            while let r = rest.range(of: key) {
                rest = rest[r.upperBound...]
                let digits = rest.drop { $0 == " " || $0 == "\n" || $0 == "\r" }.prefix { $0.isNumber }
                if let n = Int(digits) { found.append(n) }
            }
            return found
        }
        if let most = numbers(after: "/Count").max(), most > 0 { return most }
        let pages = text.components(separatedBy: "/Type /Page").count - 1 - (text.components(separatedBy: "/Type /Pages").count - 1)
        let tight = text.components(separatedBy: "/Type/Page").count - 1 - (text.components(separatedBy: "/Type/Pages").count - 1)
        return max(1, pages + tight)
    }

    /// A name for the file, without characters that can't be in one.
    static func fileName(_ title: String) -> String {
        var base = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        for ending in [".pdf", ".PDF"] where base.hasSuffix(ending) { base.removeLast(ending.count) }
        if let dot = base.lastIndex(of: "."), base.distance(from: dot, to: base.endIndex) <= 5, dot != base.startIndex { base = String(base[..<dot]) }
        return (base.isEmpty ? tr("Untitled") : String(base.prefix(200))) + ".pdf"
    }

    /// A picture on one page, as large as it fits on the usual paper.
    static func pictureAsPDF(_ data: Data, title: String) -> Data? {
        guard let image = Image(data: data, fitting: 6000, 6000) else { return nil }
        let pages = PrintPages(title: title)
        pages.picture(image)
        return pages.pdf()
    }

    /// The name CUPS knows the paper by.
    static func media(_ paper: PaperSize) -> String {
        switch paper {
        case .letter: "na_letter_8.5x11in"
        case .legal: "na_legal_8.5x14in"
        case .a5: "iso_a5_148x210mm"
        default: "iso_a4_210x297mm"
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
