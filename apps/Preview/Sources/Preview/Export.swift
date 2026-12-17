import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension PreviewWindow {
    private static let formats: [(id: String, title: String, ending: String, format: Image.Format)] = [("png", "PNG", "png", .png), ("jpeg", "JPEG", "jpg", .jpeg), ("webp", "WebP", "webp", .webp)]
    private static let qualities = [("100", tr("Best", context: "quality")), ("92", tr("High", context: "quality")), ("80", tr("Medium", context: "quality")), ("60", tr("Low", context: "quality"))]

    /// Keeps a document elsewhere, a picture also in another format.
    func export(_ document: Document, then: @escaping () -> Void = {}) {
        desk.endText()
        let folder = (document.path as NSString).deletingLastPathComponent, stem = (document.name as NSString).deletingPathExtension
        guard let picture = document as? PictureDocument else {
            let encrypt = FileDialog.Choice("encrypt", tr("Encrypt"), options: [], selected: "false")
            return FileDialog.save(tr("Save a Copy"), name: tr("\(stem) copy") + ".pdf", [.init(tr("PDF Document"), ["pdf"])], in: folder, choices: [encrypt], on: window) { [weak self] answer in
                guard let self, let answer, var path = answer.files.first else { return }
                if (path as NSString).pathExtension.isEmpty { path += ".pdf" }
                let isEncrypted = answer.choices["encrypt"] == "true"
                withRoom(answer.files[0], path) { [weak self] in
                    guard isEncrypted else { return document.write(to: path) { self?.report($0, then) } }
                    document.content { result in
                        guard let self else { return }
                        switch result {
                        case .success(let data): self.encryptedCopy(data, to: path) { [weak self] in self?.report($0, then) }
                        case .failure(let problem): self.report(problem, then)
                        }
                    }
                }
            }
        }
        askForFormat(tr("Export"), stem, Self.formats.first { $0.format == PictureDocument.format(picture.path) }?.id ?? "png", folder) { [weak self] path, format, quality in
            picture.content(as: format, quality: quality) { self?.keep($0, path, then) }
        }
    }
    /// The page one is at, as a picture that is good enough to print.
    func exportPage() {
        guard let pdf else { return }
        let page = desk.current, name = (pdf.name as NSString).deletingPathExtension + (pdf.count > 1 ? tr(" – Page \(pdf.label(page))") : "")
        askForFormat(tr("Export Page"), name, "png", (pdf.path as NSString).deletingLastPathComponent) { [weak self] path, format, quality in
            let size = pdf.extent(page), scale = min(300 / 72, 8192 / max(size.width, size.height))
            pdf.raster(page, scale: scale) { raster in
                Application.shared.loop.inBackground({ () -> Result<Data, SafeFile.Problem> in
                    let temporary = NSTemporaryDirectory() + "larkspur-\(getpid())-\(UInt32.random(in: 0 ... .max))"
                    defer { unlink(temporary) }
                    guard let raster, raster.write(to: temporary, as: format, quality: quality), let data = FileManager.default.contents(atPath: temporary) else {
                        return .failure(.init(title: tr("The page can’t be exported."), message: tr("It may be damaged, or there is not enough room.")))
                    }
                    return .success(data)
                }) { self?.keep($0, path, {}) }
            }
        }
    }
    private func askForFormat(_ title: String, _ stem: String, _ now: String, _ folder: String, _ done: @escaping (String, Image.Format, Double) -> Void) {
        let formats = Self.formats, start = formats.first { $0.id == now }!
        let choices = [FileDialog.Choice("format", tr("Format"), options: formats.map { ($0.id, $0.title) }, selected: now), FileDialog.Choice("quality", tr("Quality"), options: Self.qualities.map { ($0.0, $0.1) }, selected: "92")]
        FileDialog.save(title, name: stem + "." + start.ending, in: folder, choices: choices, on: window) { [weak self] answer in
            guard let self, let answer, let path = answer.files.first else { return }
            var chosen = formats.first { $0.id == answer.choices["format"] } ?? start, new = path
            // What was typed counts if only that was changed; the ending always says what it is.
            if let typed = PictureDocument.format(path) {
                if chosen.id == start.id { chosen = formats.first { $0.format == typed }! }
                if typed != chosen.format { new = (path as NSString).deletingPathExtension + "." + chosen.ending }
            } else { new = path + "." + chosen.ending }
            withRoom(path, new) { done(new, chosen.format, answer.choices["quality"].flatMap(Double.init) ?? 92) }
        }
    }
    /// The dialog has asked about replacing a file, but only for the name that was typed.
    private func withRoom(_ asked: String, _ path: String, _ go: @escaping () -> Void) {
        guard path != asked, FileManager.default.fileExists(atPath: path) else { return go() }
        Alert(tr("“\((path as NSString).lastPathComponent)” already exists. Do you want to replace it?"), message: tr("What it contains now will be lost."), style: .warning)
            .button(tr("Replace"), role: .destructive) { go() }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func keepFile(_ data: Data, _ path: String) { keep(.success(data), path, {}) }
    private func keep(_ made: Result<Data, SafeFile.Problem>, _ path: String, _ then: @escaping () -> Void) {
        Application.shared.loop.inBackground({ () -> SafeFile.Problem? in
            do { try SafeFile.write(try made.get(), to: path); return nil }
            catch { return error as? SafeFile.Problem ?? .init(title: tr("“\((path as NSString).lastPathComponent)” can’t be saved."), message: error.localizedDescription) }
        }) { [weak self] in self?.report($0, then) }
    }
    private func report(_ problem: SafeFile.Problem?, _ then: () -> Void) {
        if let problem { Alert(problem.title, message: problem.message, style: .warning).show(on: window) } else { then() }
    }

    func print() {
        desk.endText()
        if let pdf { return PrintDialog.show(pdf.name, pages: pdf.count, current: desk.current + 1, ending: "pdf", on: window) { pdf.printable($0) } }
        guard let picture else { return }
        PrintDialog.show(picture.name, ending: "png", on: window) { done in
            picture.pixels { raster in Application.shared.loop.inBackground({ raster?.png }, then: done) }
        }
    }

    // MARK: Questions

    func goToPage() {
        guard let pdf else { return }
        let field = TextField(pdf.label(desk.current)), alert = Alert(tr("Go to Page"), message: tr("1 to \(pdf.count.formatted())"))
        field.accessibilityLabel = tr("Page")
        alert.extra = field
        alert.button(tr("Go")) { [weak self] in
            let text = field.text.trimmingCharacters(in: .whitespaces)
            // What is printed on the page comes first, then where it lies.
            guard let i = (0..<pdf.count).first(where: { pdf.label($0) == text }) ?? Int(text).flatMap({ (1...pdf.count).contains($0) ? $0 - 1 : nil }) else { return Sound.alert() }
            self?.desk.go(to: i)
        }.button(tr("Cancel"), role: .cancel).show(on: window)
        field.window?.focus(field)
        field.selectAll()
    }
    func adjustSize() {
        guard let picture, picture.canEdit else { return }
        let (w, h) = (picture.width, picture.height), width = TextField("\(w)"), height = TextField("\(h)"), alert = Alert(tr("Adjust Size"), message: tr("It has \(w.formatted()) × \(h.formatted()) pixels now."))
        (width.accessibilityLabel, height.accessibilityLabel) = (tr("Width"), tr("Height"))
        func value(_ field: TextField) -> Int? { Int(field.text.trimmingCharacters(in: .whitespaces)).flatMap { (1...30_000).contains($0) ? $0 : nil } }
        var isLocked = true
        func check() { alert.setReady(value(width).flatMap { w in value(height).map { w * $0 <= 200_000_000 } } ?? false) }
        func other(_ from: TextField, _ to: TextField, _ factor: Double) { if isLocked, let v = value(from) { to.text = "\(max(1, Int((Double(v) * factor).rounded())))" }; check() }
        let across = Double(h) / Double(w)
        width.onChange = { _ in other(width, height, across) }
        height.onChange = { _ in other(height, width, 1 / across) }
        let lock = Checkbox(tr("Scale proportionally"), state: .on) { isOn in isLocked = isOn; if isOn { other(width, height, across) } }
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, [Card([Row(tr("Width"), Sized(width, Size(90, 28))), Row(tr("Height"), Sized(height, Size(90, 28)))]), lock])
        alert.button(tr("OK")) { if let w = value(width), let h = value(height), (w, h) != (picture.width, picture.height) { picture.resize(to: w, h) } }.button(tr("Cancel"), role: .cancel).show(on: window)
        width.window?.focus(width)
        width.selectAll()
    }
    func revert() {
        let document = document
        Alert(tr("Do you want to go back to the saved version of “\(document.name)”?"), message: tr("What you changed since then will be lost."), style: .warning)
            .button(tr("Revert"), role: .destructive) { document.revert() }.button(tr("Cancel"), role: .cancel).show(on: window)
    }

    /// Keeps the picture that was copied in a file of its own and opens it.
    static func newFromClipboard() {
        Clipboard.shared.readPicture { data in
            guard let data else { return Sound.alert() }
            let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
            FileDialog.save(tr("Save Picture"), name: "Picture.png", [.init(tr("PNG Picture"), ["png"])], in: folder, on: front?.window) { answer in
                guard var path = answer?.files.first else { return }
                if (path as NSString).pathExtension.lowercased() != "png" { path += ".png" }
                do { try SafeFile.write(data, to: path); open([path]) }
                catch { let problem = error as? SafeFile.Problem; Alert(problem?.title ?? tr("The picture can’t be saved."), message: problem?.message ?? error.localizedDescription, style: .warning).show(on: front?.window) }
            }
        }
    }
}
