import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the File menu does to the file itself: a copy, another name or folder, locking it, and keeping
/// a picture as a PDF document or a document with a password.
extension PreviewWindow {
    /// A copy beside it, with what was changed, opened in a window of its own.
    func duplicate() {
        desk.endText()
        let document = document, folder = (document.path as NSString).deletingLastPathComponent
        let stem = (document.name as NSString).deletingPathExtension, ending = (document.name as NSString).pathExtension
        var copy = folder + "/" + tr("\(stem) copy") + (ending.isEmpty ? "" : "." + ending), n = 2
        while FileManager.default.fileExists(atPath: copy) {
            copy = folder + "/" + tr("\(stem) copy \(n)") + (ending.isEmpty ? "" : "." + ending)
            n += 1
        }
        let open = { [weak self] (problem: SafeFile.Problem?) -> Void in
            if let problem { Alert(problem.title, message: problem.message, style: .warning).show(on: self?.window); return }
            PreviewWindow.open([copy])
        }
        guard !document.isEdited else { return document.write(to: copy, open) }
        Application.shared.loop.inBackground({ () -> SafeFile.Problem? in
            guard let data = FileManager.default.contents(atPath: document.path) else { return .init(title: tr("“\(document.name)” can’t be duplicated."), message: tr("It can’t be read any more.")) }
            do { try SafeFile.write(data, to: copy); return nil } catch { return error as? SafeFile.Problem ?? .init(title: tr("“\(document.name)” can’t be duplicated."), message: error.localizedDescription) }
        }, then: open)
    }

    /// Gives the file another name, in the same folder.
    func rename() {
        let document = document, field = TextField(document.name), alert = Alert(tr("Rename “\(document.name)”"), message: tr("Enter a new name for the file."))
        field.accessibilityLabel = tr("Name")
        func name() -> String { field.text.trimmingCharacters(in: .whitespaces) }
        field.onChange = { _ in alert.setReady(!name().isEmpty && !name().contains("/") && name() != document.name) }
        alert.extra = Sized(field, Size(300, 28))
        alert.button(tr("Rename")) { [weak self] in
            self?.move(document, to: (document.path as NSString).deletingLastPathComponent + "/" + name())
        }.button(tr("Cancel"), role: .cancel).show(on: window)
        alert.setReady(false)
        field.window?.focus(field)
        // The name without its ending is chosen, as one usually changes that.
        field.select(0..<(document.name as NSString).deletingPathExtension.count)
    }
    /// Puts the file into another folder.
    func moveTo() {
        let document = document
        FileDialog.openFolder(tr("Move “\(document.name)” To"), in: (document.path as NSString).deletingLastPathComponent, on: window) { [weak self] folder in
            guard let folder, folder != (document.path as NSString).deletingLastPathComponent else { return }
            self?.move(document, to: folder + "/" + document.name)
        }
    }
    private func move(_ document: Document, to new: String) {
        let old = document.path
        guard new != old else { return }
        if FileManager.default.fileExists(atPath: new) {
            Alert(tr("“\((new as NSString).lastPathComponent)” already exists there."), message: tr("Choose another name, or move the other file away first."), style: .warning).show(on: window); return
        }
        do { try FileManager.default.moveItem(atPath: old, toPath: new) } catch {
            Alert(tr("“\(document.name)” can’t be moved."), message: tr("You may not have permission to change that folder."), style: .warning).show(on: window); return
        }
        document.moved(to: new)
        PreviewSettings.change { settings in
            settings.recent = settings.recent.map { $0 == old ? new : $0 }
            for i in settings.places.indices where settings.places[i].path == old { settings.places[i].path = new }
            for i in settings.bookmarks.indices where settings.bookmarks[i].path == old { settings.bookmarks[i].path = new }
        }
        titleChanged()
        reloadStrip()
    }

    /// Locked files can't be changed, by this app or any other, until they are unlocked.
    func toggleLock() {
        let document = document
        var info = stat()
        guard stat(document.path, &info) == 0 else { return Sound.alert() }
        let isLocked = document.isFileLocked, mode = isLocked ? info.st_mode | S_IWUSR : info.st_mode & ~(S_IWUSR | S_IWGRP | S_IWOTH)
        guard chmod(document.path, mode & 0o7777) == 0 else {
            Alert(isLocked ? tr("“\(document.name)” can’t be unlocked.") : tr("“\(document.name)” can’t be locked."), message: tr("It belongs to someone else, or lies where it can’t be changed."), style: .warning).show(on: window); return
        }
        desk.tool = .select
        desk.selectNothing()
        titleChanged()
        refreshMarkup()
    }
    var isFileLocked: Bool { document.isFileLocked }

    /// A picture as a PDF document, one point for each of its pixels.
    func exportAsPDF() {
        guard let picture else { return }
        desk.endText()
        let folder = (picture.path as NSString).deletingLastPathComponent, stem = (picture.name as NSString).deletingPathExtension
        FileDialog.save(tr("Export as PDF"), name: stem + ".pdf", [.init(tr("PDF Document"), ["pdf"])], in: folder, on: window) { [weak self] answer in
            guard let self, var path = answer?.files.first else { return }
            if (path as NSString).pathExtension.lowercased() != "pdf" { path += ".pdf" }
            picture.pixels { [weak self] raster in
                guard let raster, let image = raster.image, let maker = PDFMaker(title: stem) else {
                    Alert(tr("“\(picture.name)” can’t be exported."), message: tr("There is not enough memory."), style: .warning).show(on: self?.window); return
                }
                let size = Size(Double(raster.width), Double(raster.height))
                maker.page(size) { $0.draw(image, in: Rect(0, 0, size.width, size.height)) }
                guard let data = maker.finish() else { return Sound.alert() }
                self?.keepFile(data, path)
            }
        }
    }

    /// A copy of the PDF document that opens only with a password, as Save a Copy's choice asks.
    func encryptedCopy(_ data: Data, to path: String, _ done: @escaping (SafeFile.Problem?) -> Void) {
        let first = TextField(isSecure: true), second = TextField(isSecure: true), alert = Alert(tr("Encrypt “\((path as NSString).lastPathComponent)”"), message: tr("It will open only with this password."))
        (first.accessibilityLabel, second.accessibilityLabel) = (tr("Password"), tr("Verify"))
        func check() { alert.setReady(!first.text.isEmpty && first.text == second.text) }
        first.onChange = { _ in check() }
        second.onChange = { _ in check() }
        alert.extra = Card([Row(tr("Password"), Sized(first, Size(200, 28))), Row(tr("Verify"), Sized(second, Size(200, 28)))])
        let old = (document as? PDFDocument)?.password ?? ""
        alert.button(tr("Encrypt")) {
            let password = first.text
            Application.shared.loop.inBackground({ PDFDocument.encrypted(data, old: old, password: password) }) { encrypted in
                guard let encrypted else { return done(.init(title: tr("The document can’t be encrypted."), message: tr("qpdf is needed for this."))) }
                Application.shared.loop.inBackground({ () -> SafeFile.Problem? in
                    do { try SafeFile.write(encrypted, to: path); return nil } catch { return error as? SafeFile.Problem ?? .init(title: tr("“\((path as NSString).lastPathComponent)” can’t be saved."), message: error.localizedDescription) }
                }, then: done)
            }
        }.button(tr("Cancel"), role: .cancel).show(on: window)
        alert.setReady(false)
        first.window?.focus(first)
    }
}
