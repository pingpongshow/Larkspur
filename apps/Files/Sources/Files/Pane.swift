import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What shows files that the menus work with: a window, or the desktop.
protocol FilesPane: ItemsOwner {
    var place: Place { get }
    /// The folder whose files are shown, or nil if they come from several.
    var folder: String? { get }
    var activeView: ItemsView? { get }
    /// The window that dialogs belong to.
    var dialogWindow: Window? { get }
    func open(_ files: [FileEntry], with app: DesktopEntry?)
    /// Shows files where they are.
    func show(_ files: [String])
    func newFolder(with files: [String])
    func sortItems() -> [MenuItem]
}

extension FilesPane {
    var selection: [FileEntry] { activeView?.selectedFiles ?? [] }
    var canChangeFolder: Bool { folder.map { access($0, W_OK) == 0 } ?? false }
    func open(_ files: [FileEntry]) { open(files, with: nil) }
    func open(_ files: [FileEntry], from view: ItemsView) { open(files) }
    func newFolder() { newFolder(with: []) }

    /// Opens everything that is no folder.
    func openFiles(_ files: [FileEntry], with app: DesktopEntry?) {
        // Archives are unpacked beside themselves.
        let archives = app == nil && place != .trash ? files.filter { ArchiveWork.canUnpack($0.name) } : []
        if !archives.isEmpty { Operations.shared.unpack(archives.map(\.path), on: dialogWindow) }
        let others = files.filter { file in !archives.contains { $0.path == file.path } }
        guard !others.isEmpty else { return }
        if let broken = others.first(where: \.isBroken) {
            Alert(tr("“\(broken.name)” can’t be opened because the original can’t be found."), style: .warning).show(on: Operations.usable(dialogWindow))
            return
        }
        if place.search != nil { for file in others.prefix(20) { SearchService.used(file.path) } }
        FileApps.open(others.map(\.path), with: app) { [weak self] in Alert($0, message: $1, style: .warning).show(on: Operations.usable(self?.dialogWindow)) }
    }

    func quickPreview() { QuickPreview.toggle(for: self) }
    func escape(in view: ItemsView) -> Bool { QuickPreview.close(for: self) }
    func rename(_ file: FileEntry, to name: String) { Operations.shared.rename(file, to: name, on: dialogWindow) }
    func moveToTrash() {
        let files = selection.filter { !$0.isDisk }.map(\.path)
        guard !files.isEmpty, !isChoosing else { return }
        if place == .trash { Operations.shared.askToErase(files, on: dialogWindow) } else { Operations.shared.trash(files, on: dialogWindow) }
    }

    func canPerform(_ command: EditCommand, in view: ItemsView) -> Bool {
        switch command {
        case .undo: Operations.shared.canUndo
        case .redo: Operations.shared.canRedo
        case .copy: !view.selection.isEmpty
        case .cut, .delete: !view.selection.isEmpty && !isChoosing
        case .paste: Clipboard.shared.hasFiles && canChangeFolder && !isChoosing
        case .selectAll: true
        }
    }
    func title(of command: EditCommand, in view: ItemsView) -> String? {
        let files = view.selectedFiles, what = files.count == 1 ? "“\(files[0].name)”" : tr("\(files.count) Items")
        switch command {
        case .undo: return Operations.shared.undoSteps.last.map { tr("Undo \($0.title)") }
        case .redo: return Operations.shared.redoSteps.last.map { tr("Redo \($0.title)") }
        case .copy: return files.isEmpty ? nil : tr("Copy \(what)")
        case .cut: return files.isEmpty ? nil : tr("Cut \(what)")
        default: return nil
        }
    }
    func perform(_ command: EditCommand, in view: ItemsView) {
        let files = view.selectedFiles.map(\.path)
        switch command {
        case .undo: Operations.shared.undo(on: dialogWindow)
        case .redo: Operations.shared.redo(on: dialogWindow)
        case .copy: Operations.shared.copy(files)
        case .cut: Operations.shared.copy(files, isCut: true)
        case .paste: if let folder { Operations.shared.paste(into: folder, on: dialogWindow) }
        case .delete: moveToTrash()
        case .selectAll: break
        }
    }
}
