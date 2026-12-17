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
                MenuItem(tr("New Message"), shortcut: Shortcut("n")) { ComposeWindow.write(to: []) },
                MenuItem(tr("New Folder…"), shortcut: Shortcut("n", [.command, .option]), isEnabled: has, action: with { $0.newFolder() }), .separator,
                MenuItem(tr("Open Message File…"), shortcut: Shortcut("o")) { FileDialog.open(tr("Open Message"), kinds: tr("Messages"), endings: ["eml"], several: true, on: MailWindow.current?.window) { $0.forEach(MessageWindow.open) } },
                MenuItem(tr("Keep Draft"), shortcut: Shortcut("s"), isEnabled: c != nil) { c?.save() }, .separator,
                MenuItem(tr("Get New Mail"), shortcut: Shortcut("n", [.command, .shift]), isEnabled: has) { Post.shared.refresh() },
                MenuItem(tr("Add Account…"), action: with { _ in AccountSheet.add() }), .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: printable != nil) { if let (pages, window) = printable { PrintDialog.saveAsPDF(pages, on: window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: printable != nil) { if let (pages, window) = printable { PrintDialog.show(pages, on: window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = MailWindow.current, c = ComposeWindow.front
            func filter(_ t: String, _ f: Store.Filter) -> MenuItem { MenuItem(t, state: w?.filterNow == f ? .on : .off, action: with { $0.set(f) }) }
            return [
                filter(tr("All Messages"), .all), filter(tr("Unread Only"), .unread), filter(tr("Flagged Only"), .flagged), filter(tr("With Attachments Only"), .files), .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f", [.command, .option]), action: with { $0.editSearch() }),
                MenuItem(c?.showsHidden == true ? tr("Hide Bcc Field") : tr("Show Bcc Field"), shortcut: Shortcut("b", [.command, .option]), isEnabled: c != nil) { c?.toggleHidden() }, .separator,
                MenuItem(tr("Show Mail Categories"), state: MailSettings.store.settings.showsCategories ? .on : .off) { MailWindow.toggleCategories() },
                MenuItem(tr("Show Contact Photos"), state: MailSettings.store.settings.showsPhotos ? .on : .off) { MailSettings.store.change { $0.showsPhotos.toggle() }; MailWindow.current?.refresh() }, .separator,
                MenuItem(MailSettings.store.settings.showsSidebar ? tr("Hide Sidebar") : tr("Show Sidebar"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        func fillBoxes() -> [MenuItem] {
            let all: [(String, Place)] = [(Post.shared.accounts.count > 1 ? tr("All Inboxes") : tr("Inbox"), .inboxes), (tr("Flagged"), .flagged), (tr("Drafts"), .drafts), (tr("Sent"), .sent)]
            var more: [(String, Place)] = []
            if !Post.shared.vips.isEmpty { more.append((tr("VIPs"), .vip)) }
            if !Post.shared.reminders.isEmpty { more.append((tr("Remind Me"), .reminders)) }
            if !Post.shared.later.isEmpty { more.append((tr("Send Later"), .later)) }
            more += MailSettings.store.settings.smart.map { ($0.name, .smart($0.id)) }
            return all.enumerated().map { i, p in MenuItem(p.0, shortcut: Shortcut(Character("\(i + 1)")), state: MailWindow.current?.place == p.1 ? .on : .off, action: with { $0.show(p.1) }) }
                + more.map { p in MenuItem(p.0, state: MailWindow.current?.place == p.1 ? .on : .off, action: with { $0.show(p.1) }) }
                + [.separator, MenuItem(tr("New Smart Mailbox…"), isEnabled: !Post.shared.active.isEmpty) { SmartSheet.edit(nil) }]
        }
        func fillMessage() -> [MenuItem] {
            let c = ComposeWindow.front, w = c == nil ? MailWindow.current : nil, some = w?.selectedLetters ?? [], has = !some.isEmpty, one = w?.main != nil
            let hasNew = some.contains { !$0.isRead }, isFlagged = some.contains { $0.flags.contains(.flagged) }, isJunk = has && some.allSatisfy { Post.shared.role(of: $0) == .junk }
            return [
                MenuItem(tr("Send"), symbol: .send, shortcut: Shortcut("d", [.command, .shift]), isEnabled: c?.canSend == true) { c?.send() },
                MenuItem(tr("Take Back"), symbol: .undo, isEnabled: Post.shared.waiting != nil) { if let l = Post.shared.waiting { ComposeWindow.takeBack(l) } },
                MenuItem(tr("Attach Files…"), symbol: .clip, shortcut: Shortcut("a", [.command, .shift]), isEnabled: c != nil) { c?.chooseFiles() }, .separator,
                MenuItem(tr("Reply"), symbol: .reply, shortcut: Shortcut("r"), isEnabled: one) { w?.answer(toAll: false) },
                MenuItem(tr("Reply All"), symbol: .replyAll, shortcut: Shortcut("r", [.command, .shift]), isEnabled: one) { w?.answer(toAll: true) },
                MenuItem(tr("Forward"), symbol: .forwardMail, shortcut: Shortcut("f", [.command, .shift]), isEnabled: one) { w?.forward() }, .separator,
                MenuItem(has && !hasNew ? tr("Mark as Unread") : tr("Mark as Read"), symbol: .mail, shortcut: Shortcut("u", [.command, .shift]), isEnabled: has) { w?.markRead() },
                MenuItem(isFlagged ? tr("Remove Flag") : tr("Flag"), symbol: .flag, shortcut: Shortcut("l", [.command, .shift]), isEnabled: has) { w?.flag() },
                MenuItem(isJunk ? tr("Not Junk") : tr("Mark as Junk"), symbol: .junk, shortcut: Shortcut("j", [.command, .shift]), isEnabled: has) { MailWindow.junk(some) }, .separator,
            ] + (has ? MailWindow.laterItems(some) + MailWindow.senderItems(some) : [MenuItem(tr("Remind Me"), symbol: .clock, isEnabled: false) {}, MenuItem(tr("Add to VIPs"), symbol: .star, isEnabled: false) {}, MenuItem(tr("Block Sender"), symbol: .blocked, isEnabled: false) {}]) + [.separator,
                MenuItem(tr("Archive"), symbol: .archive, shortcut: Shortcut("a", [.command, .control]), isEnabled: has) { w?.archive() },
                has ? MenuItem(tr("Move to"), symbol: .folder, submenu: MailWindow.moves(some)) : MenuItem(tr("Move to"), symbol: .folder, isEnabled: false) {},
                MenuItem(tr("Delete"), symbol: .trash, shortcut: Shortcut(.deleteBackward), isEnabled: has) { w?.delete() }, .separator,
                MenuItem(tr("Next"), shortcut: Shortcut(.down, [.command, .option]), isEnabled: w != nil) { w?.step(1) },
                MenuItem(tr("Previous"), shortcut: Shortcut(.up, [.command, .option]), isEnabled: w != nil) { w?.step(-1) },
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), boxes = MenuItem(tr("Mailbox"), submenu: Menu(fillBoxes())), message = MenuItem(tr("Message"), submenu: Menu(fillMessage()))
        let parts: [(MenuItem, () -> [MenuItem])] = [(file, fillFile), (view, fillView), (boxes, fillBoxes), (message, fillMessage)]
        for (i, f) in parts { i.submenu!.willOpen = { $0.items = f() } }
        // Many things change at once when mail comes.
        var isWaiting = false
        refresh = { if !isWaiting { isWaiting = true; Application.shared.loop.schedule(after: 0.05) { isWaiting = false; for (i, f) in parts { i.submenu!.items = f() } } } }
        return Menu([file, .edit([]), view, boxes, message, .window([MenuItem(tr("Mail"), shortcut: Shortcut("0")) { MailWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}
