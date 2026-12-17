import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (ContactsWindow) -> Void) -> () -> Void { { ContactsWindow.show(); action(ContactsWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let window = ContactsWindow.current, some = window?.selected ?? [], isEditing = window?.isEditing ?? false, can = !isEditing && some.contains { !People.shared.isFixed($0.book) }
            return [
                MenuItem(tr("New Contact"), shortcut: Shortcut("n"), isEnabled: People.shared.bookForNew != nil, action: with { $0.create() }),
                MenuItem(tr("New Group…"), shortcut: Shortcut("n", [.command, .shift]), isEnabled: People.shared.bookForNew != nil, action: with { $0.newTeam() }),
                MenuItem(tr("New Smart Group…"), shortcut: Shortcut("n", [.command, .option]), action: with { $0.newSmartGroup() }),
                MenuItem(tr("New Address Book…"), action: with { $0.newBook() }), .separator,
                MenuItem(isEditing ? tr("Finish Editing") : tr("Edit Contact"), shortcut: Shortcut("l"), isEnabled: isEditing || can && some.count == 1) { if isEditing { window?.finish() } else { window?.edit() } },
                MenuItem(tr("Delete Contact…"), shortcut: Shortcut(.deleteBackward), isEnabled: can) { window?.delete() }, .separator,
                MenuItem(tr("Import…"), shortcut: Shortcut("o"), action: with { Sheets.importFiles($0) }),
                MenuItem(tr("Export…"), shortcut: Shortcut("e", [.command, .shift]), isEnabled: !some.isEmpty && !isEditing) { if let window { Sheets.export(some, window) } }, .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: !isEditing && some.contains { !$0.person.isGroup }) { if let window, let pages = window.printPages() { PrintDialog.saveAsPDF(pages, on: window.window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: !isEditing && some.contains { !$0.person.isGroup }) { if let window, let pages = window.printPages() { PrintDialog.show(pages, on: window.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let first = ContactsSettings.now.familyFirst
            return [
                MenuItem(tr("All Contacts"), shortcut: Shortcut("1"), action: with { $0.show(.all) }), .separator,
                MenuItem(tr("Sort by Last Name"), state: first ? .on : .off) { ContactsSettings.store.change { $0.familyFirst = true } },
                MenuItem(tr("Sort by First Name"), state: first ? .off : .on) { ContactsSettings.store.change { $0.familyFirst = false } }, .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(tr("Refresh Address Books"), shortcut: Shortcut("r")) { Books.shared.refresh() }, .separator,
                MenuItem(ContactsSettings.now.showsSidebar ? tr("Hide Address Books") : tr("Show Address Books"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillCard() -> [MenuItem] {
            let window = ContactsWindow.current, some = window?.selected ?? [], isEditing = window?.isEditing ?? false
            return [
                MenuItem(tr("Go to My Card"), shortcut: Shortcut("m", [.command, .shift]), isEnabled: window?.mine != nil) { window?.goToMine() },
                MenuItem(tr("Make This My Card"), isEnabled: !isEditing && some.count == 1 && ContactsSettings.now.me != some.first?.person.uid) { if let one = some.first { window?.makeMine(one) } }, .separator,
                MenuItem(tr("Look for Duplicates…"), isEnabled: !isEditing && window != nil) { window?.lookForDuplicates() },
                MenuItem(tr("Merge Selected Cards"), shortcut: Shortcut("|", [.command, .shift]), isEnabled: !isEditing && (window?.canMerge(some) ?? false)) { window?.merge(some) }, .separator,
                MenuItem(tr("Share"), submenu: Menu(!isEditing && !some.isEmpty ? window.map { $0.shareItems(some) } ?? [] : [MenuItem(tr("No Card Selected"), isEnabled: false) {}])),
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), card = MenuItem(tr("Card"), submenu: Menu(fillCard()))
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        card.submenu!.willOpen = { $0.items = fillCard() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView(); card.submenu!.items = fillCard() }
        return Menu([file, .edit([]), view, card, .window([MenuItem(tr("Contacts"), shortcut: Shortcut("0")) { ContactsWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}
