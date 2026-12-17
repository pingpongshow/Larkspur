import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Edit › Insert: pages of another PDF document, or a blank page, after the page one is at.
extension PreviewWindow {
    func insertBlankPage() { insert(nil) }
    func insertFromFile() {
        FileDialog.open(tr("Insert Pages"), [.init(tr("PDF Documents"), ["pdf"])], several: false, in: (document.path as NSString).deletingLastPathComponent, on: window) { [weak self] answer in
            if let file = answer?.files.first { self?.insert(file) }
        }
    }
    var canInsert: Bool { pdf?.canArrange == true }

    /// The document with the pages is read from a file of its own until it is saved. Undo shows the one before again.
    private func insert(_ other: String?) {
        guard let old = pdf, old.canArrange else { return Sound.alert() }
        desk.endText()
        let after = desk.current + 1, count = old.count, blank = old.extent(desk.current), password = old.password
        let title = other == nil ? tr("Insert Blank Page", context: "undo") : tr("Insert Pages", context: "undo")
        let failed = { [weak self] in
            Alert(other == nil ? tr("A blank page can’t be inserted.") : tr("The pages can’t be inserted."), message: tr("The other document may be damaged or protected with a password."), style: .warning).show(on: self?.window)
            return
        }
        old.content { [weak self] result in
            guard let data = try? result.get() else { return failed() }
            Application.shared.loop.inBackground({ () -> String? in
                guard let merged = PDFDocument.inserted(data, password: password, after: after, count: count, other: other, blank: blank) else { return nil }
                let temporary = NSTemporaryDirectory() + "larkspur-preview-\(getpid())-\(UInt32.random(in: 0 ... .max)).pdf"
                return FileManager.default.createFile(atPath: temporary, contents: merged, attributes: [.posixPermissions: 0o600]) ? temporary : nil
            }) { temporary in
                guard let self, let temporary else { return failed() }
                PDFDocument.open(old.path, from: temporary, password: password) { [weak self] new, _ in
                    // It stays open, and so it can go.
                    unlink(temporary)
                    guard let self, let new else { return failed() }
                    swap(old, for: new)
                    desk.go(to: after, animated: true)
                    old.did(title, undo: {}, redo: { [weak self] in self?.swap(old, for: new); new.redo() })
                    new.did(title, undo: { [weak self] in self?.swap(new, for: old); old.undo() }, redo: {})
                }
            }
        }
    }
}
