import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: EditorWindow? { EditorWindow.front }
    private static let shift: Modifiers = [.command, .shift], option: Modifiers = [.command, .option]
    /// Format › Font › Copy Style and Text › Copy Ruler, for pasting elsewhere.
    nonisolated(unsafe) static var copiedStyle: RichText.Style?, copiedRuler: RichText.Paragraph?

    private static func item(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { window != nil }, _ action: @escaping () -> Void) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut, action: action)
        item.update = { $0.isEnabled = enabled() }
        return item
    }
    private static func toggle(_ title: String, _ shortcut: Shortcut? = nil, _ setting: WritableKeyPath<EditorSettings, Bool>) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut) { EditorSettings.change { $0[keyPath: setting].toggle() } }
        item.update = { $0.state = EditorSettings.now[keyPath: setting] ? .on : .off }
        return item
    }
    /// A submenu that is made when it opens.
    private static func list(_ title: String, _ items: @escaping () -> [MenuItem]) -> MenuItem {
        let menu = Menu()
        menu.willOpen = { $0.items = items() }
        let item = MenuItem(title, submenu: menu)
        item.update = { $0.isEnabled = !items().isEmpty }
        return item
    }

    static func make() -> Menu {
        let always = { true }, hasFile = { window?.document.path != nil }, tabs = { (window?.tabs.count ?? 0) > 1 }, hasSelection = { window?.document.selectedRange.isEmpty == false }
        let file = MenuItem.file([
            item(tr("New"), Shortcut("n"), if: always) { EditorWindow.new() },
            item(tr("New Tab"), Shortcut("t"), if: always) { EditorWindow.new(inTab: true) },
            item(tr("Open…"), Shortcut("o"), if: always) { EditorWindow.askToOpen() },
            list(tr("Open Recent")) {
                let recent = EditorSettings.now.recent.filter { FileManager.default.fileExists(atPath: $0) }
                return recent.isEmpty ? [] : recent.map { path in MenuItem((path as NSString).lastPathComponent) { EditorWindow.open([path]) } }
                    + [.separator, MenuItem(tr("Clear Menu")) { EditorSettings.change { $0.recent = [] } }]
            },
            .separator,
            item(tr("Save"), Shortcut("s")) { if let window { window.save(window.document) } },
            item(tr("Duplicate"), Shortcut("s", shift)) { window?.duplicate() },
            item(tr("Rename…"), if: hasFile) { window?.rename() },
            item(tr("Move To…"), if: hasFile) { window?.moveTo() },
            item(tr("Save As…"), Shortcut("s", [.command, .option, .shift])) { if let window { window.saveAs(window.document) } },
            item(tr("Revert to Saved"), if: { hasFile() && window?.document.isEdited == true }) { window?.revert() },
            .separator,
            item(tr("Show in Home"), Shortcut("r", shift), if: hasFile) { if let path = window?.document.path { FilesApp.show([path]) } },
            .separator,
            item(tr("Export as PDF…")) { window?.exportPDF() },
            item(tr("Print…"), Shortcut("p")) { window?.print() },
        ])
        let edit = MenuItem.edit([
            .separator,
            MenuItem(tr("Find"), submenu: Menu([
                item(tr("Find…"), Shortcut("f")) { window?.beginFinding() },
                item(tr("Find and Replace…"), Shortcut("f", option)) { window?.beginFinding(replaces: true) },
                item(tr("Find Next"), Shortcut("g")) { window?.findNext(up: false) },
                item(tr("Find Previous"), Shortcut("g", shift)) { window?.findNext(up: true) },
                item(tr("Use Selection for Find"), Shortcut("e"), if: hasSelection) { window?.findSelection() },
            ])),
            item(tr("Go to Line…"), Shortcut("l")) { window?.goToLine() },
            MenuItem(tr("Transformations"), submenu: Menu([
                item(tr("Make Upper Case")) { window?.transform { $0.uppercased() } },
                item(tr("Make Lower Case")) { window?.transform { $0.lowercased() } },
                item(tr("Capitalize")) { window?.transform { $0.capitalized } },
            ])),
        ])
        let rich = { window?.document.isRich == true }, plain = { window?.document.isRich == false }
        func on(_ action: @escaping (RichTextView) -> Void) -> () -> Void { { if let window, window.document.isRich { action(window.document.rich) } } }
        func style(_ title: String, _ shortcut: Shortcut?, _ key: WritableKeyPath<RichText.Style, Bool>) -> MenuItem {
            let made = item(title, shortcut, if: rich, on { $0.toggle(key) })
            made.update = { $0.isEnabled = rich(); $0.state = rich() && window!.document.rich.has { $0[keyPath: key] } ? .on : .off }
            return made
        }
        func align(_ title: String, _ shortcut: Shortcut?, _ a: RichText.Paragraph.Alignment) -> MenuItem {
            let made = item(title, shortcut, if: rich, on { $0.setAlignment(a) })
            made.update = { $0.isEnabled = rich(); $0.state = rich() && window!.document.rich.currentParagraph.alignment == a ? .on : .off }
            return made
        }
        let font = MenuItem(tr("Font"), submenu: Menu([
            style(tr("Bold"), Shortcut("b"), \.isBold), style(tr("Italic"), Shortcut("i"), \.isItalic), style(tr("Underline"), Shortcut("u"), \.isUnderlined), style(tr("Strikethrough"), nil, \.isStruck),
            .separator,
            item(tr("Bigger"), Shortcut("="), if: rich, on { $0.resize(by: 1) }),
            item(tr("Smaller"), Shortcut("-"), if: rich, on { $0.resize(by: -1) }),
            .separator,
            item(tr("Copy Style"), Shortcut("c", option), if: rich, on { MainMenu.copiedStyle = $0.currentStyle }),
            item(tr("Paste Style"), Shortcut("v", option), if: { rich() && MainMenu.copiedStyle != nil }, on { if let s = MainMenu.copiedStyle { $0.apply(s) } }),
        ]))
        let spacing = MenuItem(tr("Spacing"), submenu: Menu(FormatBar.spacings.map { v in
            let made = item(String(format: v == 1 || v == 2 ? "%.1f" : "%g", v), if: rich, on { $0.setSpacing(v) })
            made.update = { $0.isEnabled = rich(); $0.state = rich() && abs(window!.document.rich.currentParagraph.spacing - v) < 0.01 ? .on : .off }
            return made
        }))
        let text = MenuItem(tr("Text"), submenu: Menu([
            align(tr("Align Left"), Shortcut("[", shift), .leading), align(tr("Center"), Shortcut("\\", shift), .center), align(tr("Justify"), nil, .justified), align(tr("Align Right"), Shortcut("]", shift), .trailing),
            .separator,
            item(tr("Copy Ruler"), Shortcut("c", [.command, .control]), if: rich, on { MainMenu.copiedRuler = $0.currentParagraph }),
            item(tr("Paste Ruler"), Shortcut("v", [.command, .control]), if: { rich() && MainMenu.copiedRuler != nil }, on { if let p = MainMenu.copiedRuler { $0.apply(p) } }),
            .separator, spacing,
        ]))
        let lists = MenuItem(tr("List"), submenu: Menu(FormatBar.listKinds.map { kind, title in
            let made = item(title, if: rich, on { t in
                if kind == .body { if t.currentParagraph.kind.isList { t.setKind(t.currentParagraph.kind) } } else if t.currentParagraph.kind != kind { t.setKind(kind) }
            })
            made.update = { m in
                m.isEnabled = rich()
                let now = rich() ? window!.document.rich.currentParagraph.kind : nil
                m.state = now == kind || (kind == .body && now?.isList == false) ? .on : .off
            }
            return made
        }))
        let styles = MenuItem(tr("Paragraph Style"), submenu: Menu(FormatBar.kinds.map { kind, title in
            let made = item(title, if: rich, on { $0.setKind(kind) })
            made.update = { $0.isEnabled = rich(); $0.state = rich() && window!.document.rich.currentParagraph.kind == kind ? .on : .off }
            return made
        }))
        let convert = item(tr("Make Plain Text"), Shortcut("t", shift), if: { window != nil }) { if let window { if window.document.isRich { window.makePlain() } else { window.makeRich() } } }
        convert.update = { $0.isEnabled = window != nil; $0.title = window?.document.isRich == false ? tr("Make Rich Text") : tr("Make Plain Text") }
        let format = MenuItem(tr("Format"), submenu: Menu([
            font, text, styles, lists,
            .separator,
            convert,
            .separator,
            item(tr("Shift Right"), Shortcut("]"), if: plain) { window?.document.view.shiftLines(right: true) },
            item(tr("Shift Left"), Shortcut("["), if: plain) { window?.document.view.shiftLines(right: false) },
            .separator,
            list(tr("Indentation")) { plain() ? window?.tabItems ?? [] : [] },
            list(tr("Line Endings")) { plain() ? window?.endingItems ?? [] : [] },
            list(tr("Text Encoding")) { plain() ? window?.encodingItems ?? [] : [] },
        ]))
        func size(_ title: String, _ key: Character, _ new: @escaping (Double) -> Double) -> MenuItem {
            func next() -> Double { max(EditorSettings.sizes.lowerBound, min(EditorSettings.sizes.upperBound, new(EditorSettings.now.size))) }
            return item(title, Shortcut(key), if: { plain() && next() != EditorSettings.now.size }) { EditorSettings.change { $0.size = next() } }
        }
        let view = MenuItem.view([
            size(tr("Bigger"), "=") { $0 + 1 }, size(tr("Smaller"), "-") { $0 - 1 }, size(tr("Default Font Size"), "0") { _ in EditorSettings().size }, .separator,
            toggle(tr("Wrap Lines"), Shortcut("w", option), \.wraps), toggle(tr("Show Line Numbers"), Shortcut("l", shift), \.showsNumbers), toggle(tr("Show Status Bar"), Shortcut("/"), \.showsStatus),
        ])
        let windows = MenuItem.window([
            item(tr("Show Next Tab"), Shortcut(.tab, .control), if: tabs) { window?.step(1) },
            item(tr("Show Previous Tab"), Shortcut(.tab, [.control, .shift]), if: tabs) { window?.step(-1) },
            item(tr("Move Tab to New Window"), if: tabs) { if let window { window.moveToWindow(window.current) } },
        ])
        return Menu([file, edit, format, view, windows])
    }
}
