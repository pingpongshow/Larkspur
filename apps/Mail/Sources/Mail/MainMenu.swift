import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ f: @escaping (MailWindow) -> Void) -> () -> Void { { MailWindow.show(); f(MailWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let c = ComposeWindow.front, has = !Post.shared.active.isEmpty
            // What is shown in front: a message of its own, or the one in the main window.
            let printable: (PrintPages, Window)? = c != nil ? nil
                : MessageWindow.front.flatMap { w in w.printPages().map { ($0, w.window) } }
                ?? MailWindow.current.flatMap { w in w.main == nil ? nil : w.printPages().map { ($0, w.window) } }
            return [
                MenuItem("New Message", shortcut: Shortcut("n")) { ComposeWindow.write(to: []) },
                MenuItem("New Folder…", shortcut: Shortcut("n", [.command, .option]), isEnabled: has, action: with { $0.newFolder() }), .separator,
                MenuItem("Open Message File…", shortcut: Shortcut("o")) { FileDialog.open("Open Message", kinds: "Messages", endings: ["eml"], several: true, on: MailWindow.current?.window) { $0.forEach(MessageWindow.open) } },
                MenuItem("Keep Draft", shortcut: Shortcut("s"), isEnabled: c != nil) { c?.save() }, .separator,
                MenuItem("Get New Mail", shortcut: Shortcut("n", [.command, .shift]), isEnabled: has) { Post.shared.refresh() },
                MenuItem("Add Account…", action: with { _ in AccountSheet.add() }), .separator,
                MenuItem("Export as PDF…", isEnabled: printable != nil) { if let (pages, window) = printable { PrintDialog.saveAsPDF(pages, on: window) } },
                MenuItem("Print…", shortcut: Shortcut("p"), isEnabled: printable != nil) { if let (pages, window) = printable { PrintDialog.show(pages, on: window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = MailWindow.current, c = ComposeWindow.front
            func filter(_ t: String, _ f: Store.Filter) -> MenuItem { MenuItem(t, state: w?.filterNow == f ? .on : .off, action: with { $0.set(f) }) }
            return [
                filter("All Messages", .all), filter("Unread Only", .unread), filter("Flagged Only", .flagged), filter("With Attachments Only", .files), .separator,
                MenuItem("Find", shortcut: Shortcut("f", [.command, .option]), action: with { $0.editSearch() }),
                MenuItem(c?.showsHidden == true ? "Hide Bcc Field" : "Show Bcc Field", shortcut: Shortcut("b", [.command, .option]), isEnabled: c != nil) { c?.toggleHidden() }, .separator,
                MenuItem(MailSettings.store.settings.showsSidebar ? "Hide Sidebar" : "Show Sidebar", shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillBoxes() -> [MenuItem] {
            let all: [(String, Place)] = [(Post.shared.accounts.count > 1 ? "All Inboxes" : "Inbox", .inboxes), ("Flagged", .flagged), ("Drafts", .drafts), ("Sent", .sent)]
            return all.enumerated().map { i, p in MenuItem(p.0, shortcut: Shortcut(Character("\(i + 1)")), state: MailWindow.current?.place == p.1 ? .on : .off, action: with { $0.show(p.1) }) }
        }
        func fillMessage() -> [MenuItem] {
            let c = ComposeWindow.front, w = c == nil ? MailWindow.current : nil, some = w?.selectedLetters ?? [], has = !some.isEmpty, one = w?.main != nil
            let hasNew = some.contains { !$0.isRead }, isFlagged = some.contains { $0.flags.contains(.flagged) }, isJunk = has && some.allSatisfy { Post.shared.role(of: $0) == .junk }
            return [
                MenuItem("Send", symbol: .send, shortcut: Shortcut("d", [.command, .shift]), isEnabled: c?.canSend == true) { c?.send() },
                MenuItem("Take Back", symbol: .undo, isEnabled: Post.shared.waiting != nil) { if let l = Post.shared.waiting { ComposeWindow.takeBack(l) } },
                MenuItem("Attach Files…", symbol: .clip, shortcut: Shortcut("a", [.command, .shift]), isEnabled: c != nil) { c?.chooseFiles() }, .separator,
                MenuItem("Reply", symbol: .reply, shortcut: Shortcut("r"), isEnabled: one) { w?.answer(toAll: false) },
                MenuItem("Reply All", symbol: .replyAll, shortcut: Shortcut("r", [.command, .shift]), isEnabled: one) { w?.answer(toAll: true) },
                MenuItem("Forward", symbol: .forwardMail, shortcut: Shortcut("f", [.command, .shift]), isEnabled: one) { w?.forward() }, .separator,
                MenuItem(has && !hasNew ? "Mark as Unread" : "Mark as Read", symbol: .mail, shortcut: Shortcut("u", [.command, .shift]), isEnabled: has) { w?.markRead() },
                MenuItem(isFlagged ? "Remove Flag" : "Flag", symbol: .flag, shortcut: Shortcut("l", [.command, .shift]), isEnabled: has) { w?.flag() },
                MenuItem(isJunk ? "Not Junk" : "Mark as Junk", symbol: .junk, shortcut: Shortcut("j", [.command, .shift]), isEnabled: has) { MailWindow.junk(some) }, .separator,
                MenuItem("Archive", symbol: .archive, shortcut: Shortcut("a", [.command, .control]), isEnabled: has) { w?.archive() },
                has ? MenuItem("Move to", symbol: .folder, submenu: MailWindow.moves(some)) : MenuItem("Move to", symbol: .folder, isEnabled: false) {},
                MenuItem("Delete", symbol: .trash, shortcut: Shortcut(.deleteBackward), isEnabled: has) { w?.delete() }, .separator,
                MenuItem("Next", shortcut: Shortcut(.down, [.command, .option]), isEnabled: w != nil) { w?.step(1) },
                MenuItem("Previous", shortcut: Shortcut(.up, [.command, .option]), isEnabled: w != nil) { w?.step(-1) },
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), boxes = MenuItem("Mailbox", submenu: Menu(fillBoxes())), message = MenuItem("Message", submenu: Menu(fillMessage()))
        let parts: [(MenuItem, () -> [MenuItem])] = [(file, fillFile), (view, fillView), (boxes, fillBoxes), (message, fillMessage)]
        for (i, f) in parts { i.submenu!.willOpen = { $0.items = f() } }
        // Many things change at once when mail comes.
        var isWaiting = false
        refresh = { if !isWaiting { isWaiting = true; Application.shared.loop.schedule(after: 0.05) { isWaiting = false; for (i, f) in parts { i.submenu!.items = f() } } } }
        return Menu([file, .edit([]), view, boxes, message, .window([MenuItem("Mail", shortcut: Shortcut("0")) { MailWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}
