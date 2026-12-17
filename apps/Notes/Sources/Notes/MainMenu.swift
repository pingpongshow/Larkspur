import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: NotesWindow? { NotesWindow.current }
    private static var text: RichTextView? { window.flatMap { $0.editor.isOpen ? $0.editor.text : nil } }
    /// Whether the note that is open can be changed.
    private static var canEdit: Bool { text?.allowsEditing == true }
    private static func with(_ action: @escaping (NotesWindow) -> Void) -> () -> Void { { NotesWindow.show(); action(NotesWindow.current!) } }
    private static func on(_ action: @escaping (RichTextView) -> Void) -> () -> Void { { if let text { action(text) } } }

    static func make() -> Menu {
        let file = MenuItem.file(fillFile()), edit = MenuItem.edit(fillEdit()), view = MenuItem.view(fillView()), format = MenuItem(tr("Format"), submenu: Menu(formatItems()))
        file.submenu!.willOpen = { $0.items = fillFile() }
        edit.submenu!.willOpen = { $0.items = fillEdit() }
        view.submenu!.willOpen = { $0.items = fillView() }
        format.submenu!.willOpen = { $0.items = formatItems() }
        refresh = {
            file.submenu!.items = fillFile(); edit.submenu!.items = fillEdit(); view.submenu!.items = fillView(); format.submenu!.items = formatItems()
        }
        return Menu([file, edit, view, format, .window([MenuItem(tr("Notes"), shortcut: Shortcut("0")) { NotesWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}

    private static func fillFile() -> [MenuItem] {
        let some = window?.selected ?? [], note = window?.editor.note, isLocal = note.map { Library.shared.account(of: $0) == nil } ?? false
        return [
            MenuItem(tr("New Note"), shortcut: Shortcut("n"), action: with { $0.newNote() }),
            MenuItem(tr("New Folder"), shortcut: Shortcut("n", [.command, .shift]), action: with { $0.newFolder() }),
            MenuItem(tr("New Smart Folder"), action: with { $0.newSmartFolder() }), .separator,
            MenuItem(tr("Import to Notes…"), action: with { $0.importFiles() }),
            MenuItem(tr("Export as"), submenu: Menu([
                MenuItem(tr("PDF…"), isEnabled: window?.editor.isOpen == true) { window?.exportPDF() },
                MenuItem(tr("Markdown…"), isEnabled: window?.editor.isOpen == true) { window?.exportMarkdown() },
            ])), .separator,
            MenuItem(!some.isEmpty && some.allSatisfy(\.isPinned) ? tr("Unpin Note") : tr("Pin Note"), isEnabled: !some.isEmpty && some.allSatisfy { $0.deleted == nil }) { window?.togglePin(some) },
            MenuItem(note?.isLocked == true ? tr("Remove Lock") : tr("Lock Note"), isEnabled: note != nil && isLocal && note?.deleted == nil) { if let note { window?.toggleLock(note) } },
            MenuItem(tr("Close All Locked Notes"), isEnabled: Lock.isOpen) { window?.editor.saveNow(); Lock.close(); window?.editor.reload() }, .separator,
            MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: window?.editor.isOpen == true) { window?.printNote() },
        ]
    }
    private static func fillEdit() -> [MenuItem] {
        let some = window?.selected ?? []
        return [
            MenuItem(tr("Paste and Match Style"), shortcut: Shortcut("v", [.command, .option, .shift]), isEnabled: canEdit, action: on { $0.pasteAndMatchStyle() }),
            MenuItem(tr("Duplicate Note"), shortcut: Shortcut("d"), isEnabled: some.count == 1 && some[0].deleted == nil) { window?.duplicate(some[0]) }, .separator,
            MenuItem(tr("Attach Files…"), shortcut: Shortcut("a", [.command, .shift]), isEnabled: canEdit) { window?.editor.chooseFiles() },
            MenuItem(tr("Add Link…"), shortcut: Shortcut("k"), isEnabled: canEdit) { addLink() }, .separator,
            MenuItem(tr("Find"), submenu: Menu([
                MenuItem(tr("Search Notes"), shortcut: Shortcut("f", [.command, .option]), action: with { $0.editSearch() }),
                MenuItem(tr("Find…"), shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(tr("Find Next"), shortcut: Shortcut("g")) { window?.nextFound(1) },
                MenuItem(tr("Find Previous"), shortcut: Shortcut("g", [.command, .shift])) { window?.nextFound(-1) },
            ])),
        ]
    }
    private static func fillView() -> [MenuItem] {
        let s = NotesSettings.now
        let sorts = NotesSettings.Sort.allCases.map { sort in MenuItem(sort.title, state: s.sort == sort ? .on : .off) { NotesSettings.store.change { $0.sort = sort }; window?.refresh() } }
        let order = [MenuItem(s.sort == .title ? tr("Ascending") : tr("Newest First"), state: s.newestFirst ? .on : .off) { NotesSettings.store.change { $0.newestFirst = true }; window?.refresh() },
                     MenuItem(s.sort == .title ? tr("Descending") : tr("Oldest First"), state: s.newestFirst ? .off : .on) { NotesSettings.store.change { $0.newestFirst = false }; window?.refresh() }]
        let papers = Paper.allCases.map { p in MenuItem(p.title, isEnabled: canEdit, state: window?.editor.isOpen == true && window?.editor.paper == p ? .on : .off) { window?.editor.setPaper(p) } }
        let zoom = window?.editor.text.textSize ?? s.textSize
        return [
            MenuItem(tr("as List"), shortcut: Shortcut("1"), state: s.look == .list ? .on : .off, action: with { $0.setLook(.list) }),
            MenuItem(tr("as Gallery"), shortcut: Shortcut("2"), state: s.look == .gallery ? .on : .off, action: with { $0.setLook(.gallery) }), .separator,
            MenuItem(tr("Sort By"), submenu: Menu(sorts + [.separator] + order)),
            MenuItem(tr("Group by Date"), isEnabled: s.sort != .title, state: s.groupsByDate ? .on : .off) { NotesSettings.store.change { $0.groupsByDate.toggle() }; window?.refresh() },
            MenuItem(tr("Show Note Count"), state: s.showsFolderCounts ? .on : .off) { NotesSettings.store.change { $0.showsFolderCounts.toggle() }; window?.refresh() }, .separator,
            MenuItem(s.showsSidebar ? tr("Hide Folders") : tr("Show Folders"), shortcut: Shortcut("s", [.command, .option]), action: with { $0.toggleSidebar() }), .separator,
            MenuItem(tr("Lines & Grids"), submenu: Menu(papers)),
            MenuItem(tr("Zoom In"), shortcut: Shortcut(">", [.command, .shift]), isEnabled: zoom < 32) { window?.editor.text.textSize = min(32, zoom + 1) },
            MenuItem(tr("Zoom Out"), shortcut: Shortcut("<", [.command, .shift]), isEnabled: zoom > 9) { window?.editor.text.textSize = max(9, zoom - 1) },
            MenuItem(tr("Actual Size"), isEnabled: zoom != s.textSize) { window?.editor.text.textSize = s.textSize }, .separator,
            MenuItem(tr("Collapse All Sections"), isEnabled: text?.hasHeadings == true, action: on { $0.setAllCollapsed(true) }),
            MenuItem(tr("Expand All Sections"), isEnabled: text?.hasHeadings == true, action: on { $0.setAllCollapsed(false) }),
        ]
    }

    /// The Format menu, which the Aa button shows too.
    static func formatItems() -> [MenuItem] {
        let can = canEdit, p = text?.currentParagraph, kind = p?.kind
        func style(_ title: String, _ k: RichText.Paragraph.Kind, _ key: Character) -> MenuItem {
            MenuItem(title, shortcut: Shortcut(key, [.command, .shift]), isEnabled: can, state: kind == k ? .on : .off, action: on { $0.setKind(k) })
        }
        func font(_ title: String, _ key: WritableKeyPath<RichText.Style, Bool>, _ shortcut: Shortcut) -> MenuItem {
            MenuItem(title, shortcut: shortcut, isEnabled: can, state: text?.has { $0[keyPath: key] } == true ? .on : .off, action: on { $0.toggle(key) })
        }
        let highlight = text?.currentStyle.highlight
        let colors = [MenuItem(tr("None", context: "highlight"), state: highlight == nil ? .on : .off, action: on { $0.setHighlight(nil) })] + RichText.Highlight.allCases.map { h in
            MenuItem(h.title, state: highlight == h ? .on : .off, action: on { $0.setHighlight(h) })
        }
        let checked = p?.isChecked == true
        return [
            style(tr("Title", context: "style"), .title, "t"), style(tr("Heading"), .heading, "h"), style(tr("Subheading"), .subheading, "j"),
            style(tr("Body"), .body, "b"), style(tr("Monostyled"), .mono, "m"), .separator,
            style(tr("Bulleted List"), .bullet, "7"), style(tr("Dashed List"), .dash, "8"), style(tr("Numbered List"), .number, "9"), .separator,
            MenuItem(tr("Block Quote"), shortcut: Shortcut("'"), isEnabled: can, state: p?.isQuote == true ? .on : .off, action: on { $0.toggleQuote() }), .separator,
            MenuItem(tr("Checklist"), shortcut: Shortcut("l", [.command, .shift]), isEnabled: can, state: kind == .checklist ? .on : .off, action: on { $0.setKind(kind == .checklist ? .body : .checklist) }),
            MenuItem(checked ? tr("Mark as Unchecked") : tr("Mark as Checked"), shortcut: Shortcut("u", [.command, .shift]), isEnabled: can && kind == .checklist, action: on { $0.toggleChecked() }),
            MenuItem(tr("More"), submenu: Menu([
                MenuItem(tr("Check All"), isEnabled: can, action: on { $0.setAllChecked(true) }),
                MenuItem(tr("Uncheck All"), isEnabled: can, action: on { $0.setAllChecked(false) }),
                MenuItem(tr("Move Checked to Bottom"), isEnabled: can, action: on { $0.moveCheckedToBottom() }),
                MenuItem(tr("Delete Checked Items"), isEnabled: can, action: on { deleteChecked($0) }),
            ])), .separator,
            MenuItem(tr("Table"), shortcut: Shortcut("t", [.command, .option]), isEnabled: can) { window?.editor.textToTable() }, .separator,
            MenuItem(tr("Font"), submenu: Menu([
                font(tr("Bold"), \.isBold, Shortcut("b")), font(tr("Italic"), \.isItalic, Shortcut("i")), font(tr("Underline"), \.isUnderlined, Shortcut("u")),
                font(tr("Strikethrough"), \.isStruck, Shortcut("x", [.command, .shift])), .separator,
                MenuItem(tr("Highlight"), submenu: Menu(colors)),
            ])),
            MenuItem(tr("Text"), submenu: Menu([
                MenuItem(tr("Align Left"), shortcut: Shortcut("{"), isEnabled: can, state: p?.alignment == .leading ? .on : .off, action: on { $0.setAlignment(.leading) }),
                MenuItem(tr("Center"), shortcut: Shortcut("|"), isEnabled: can, state: p?.alignment == .center ? .on : .off, action: on { $0.setAlignment(.center) }),
                MenuItem(tr("Align Right"), shortcut: Shortcut("}"), isEnabled: can, state: p?.alignment == .trailing ? .on : .off, action: on { $0.setAlignment(.trailing) }),
            ])),
            MenuItem(tr("Indentation"), submenu: Menu([
                MenuItem(tr("Increase"), shortcut: Shortcut("]"), isEnabled: can, action: on { $0.indent(1) }),
                MenuItem(tr("Decrease"), shortcut: Shortcut("["), isEnabled: can && (p?.indent ?? 0) > 0, action: on { $0.indent(-1) }),
            ])),
            MenuItem(tr("Move List Item"), submenu: Menu([
                MenuItem(tr("Up"), shortcut: Shortcut(.up, [.command, .control]), isEnabled: can, action: on { $0.moveParagraphs(up: true) }),
                MenuItem(tr("Down"), shortcut: Shortcut(.down, [.command, .control]), isEnabled: can, action: on { $0.moveParagraphs(up: false) }),
            ])),
            MenuItem(tr("Sections"), submenu: Menu([
                MenuItem(p?.isCollapsed == true ? tr("Expand Section") : tr("Collapse Section"), isEnabled: text != nil && kind?.level != nil, action: on { foldHere($0) }),
                MenuItem(tr("Collapse All Sections"), isEnabled: text?.hasHeadings == true, action: on { $0.setAllCollapsed(true) }),
                MenuItem(tr("Expand All Sections"), isEnabled: text?.hasHeadings == true, action: on { $0.setAllCollapsed(false) }),
            ])),
        ]
    }

    private static func deleteChecked(_ t: RichTextView) {
        let rich = t.richText
        let keep = rich.paragraphs.indices.filter { !(rich.paragraphs[$0].kind == .checklist && rich.paragraphs[$0].isChecked) }
        guard keep.count < rich.paragraphs.count else { return }
        t.change { r in r = keep.isEmpty ? RichText() : RichText.joined(keep.map { rich.paragraph($0) }) }
    }
    private static func foldHere(_ t: RichTextView) {
        let i = t.richText.paragraphIndex(at: t.selectedRange.lowerBound), on = !t.richText.paragraphs[i].isCollapsed
        t.change { $0.setParagraphs(i...i) { $0.isCollapsed = on } }
    }
    private static func addLink() {
        guard let w = window, let t = text else { return }
        w.ask(tr("Add Link"), tr("Address"), t.currentLink ?? "https://", button: tr("OK")) { address in
            var url = address
            if !url.contains(":") { url = "https://" + url }
            t.setLink(url)
        }
    }
}
