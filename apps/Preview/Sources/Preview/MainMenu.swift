import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: PreviewWindow? { PreviewWindow.front }
    private static let shift: Modifiers = [.command, .shift], option: Modifiers = [.command, .option]

    private static func item(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { window != nil }, on: (() -> Bool)? = nil, _ action: @escaping () -> Void) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut, action: action)
        item.update = { $0.isEnabled = enabled(); if let on { $0.state = on() ? .on : .off } }
        return item
    }

    static func make() -> Menu {
        let always = { true }, isPDF = { window?.pdf != nil }, picture = { window?.picture?.canEdit == true }, marks = { window?.pdf?.canEdit == true && window?.desk.hasText == true }, turns = { window?.canRotate == true }, draws = { window?.desk.canDraw == true }
        let recent = Menu()
        recent.willOpen = {
            let files = PreviewSettings.now.recent.filter { FileManager.default.fileExists(atPath: $0) }
            $0.items = files.map { path in MenuItem((path as NSString).lastPathComponent) { PreviewWindow.open([path]) } } + (files.isEmpty ? [] : [.separator]) + [MenuItem(tr("Clear Menu"), isEnabled: !files.isEmpty) { PreviewSettings.change { $0.recent = [] } }]
        }
        let file = MenuItem.file([
            item(tr("New from Clipboard"), Shortcut("n"), if: { Clipboard.shared.hasPicture }) { PreviewWindow.newFromClipboard() },
            item(tr("Open…"), Shortcut("o"), if: always) { PreviewWindow.askToOpen() },
            MenuItem(tr("Open Recent"), submenu: recent),
            .separator,
            item(tr("Save"), Shortcut("s"), if: { window?.document.isEdited == true }) { if let window { window.save(window.document) } },
            item(tr("Duplicate"), Shortcut("s", shift)) { window?.duplicate() },
            item(tr("Rename…")) { window?.rename() },
            item(tr("Move To…")) { window?.moveTo() },
            { let item = item(tr("Lock")) { window?.toggleLock() }; let update = item.update; item.update = { update?($0); $0.title = window?.isFileLocked == true ? tr("Unlock") : tr("Lock") }; return item }(),
            item(tr("Revert to Saved"), if: { window?.document.isEdited == true }) { window?.revert() }, .separator,
            item(tr("Export…"), Shortcut("s", [.command, .shift, .option])) { if let window { window.export(window.document) } },
            item(tr("Export as PDF…")) { if let window { if window.picture != nil { window.exportAsPDF() } else { window.export(window.document) } } },
            item(tr("Export Page as Picture…"), if: isPDF) { window?.exportPage() },
            .separator,
            item(tr("Show in Home"), Shortcut("r", shift)) { if let window { FilesApp.show([window.document.path]) } },
            item(tr("Print…"), Shortcut("p")) { window?.print() },
        ])
        let edit = MenuItem.edit([
            .separator,
            MenuItem(tr("Insert"), submenu: Menu([
                item(tr("Page from File…"), if: { window?.canInsert == true }) { window?.insertFromFile() },
                item(tr("Blank Page"), if: { window?.canInsert == true }) { window?.insertBlankPage() },
            ])),
            item(tr("Delete Page"), if: { window?.canDeletePage == true }) { window?.deletePage() }, .separator,
            MenuItem(tr("Find"), submenu: Menu([
                item(tr("Find…"), Shortcut("f"), if: isPDF) { window?.beginFinding() },
                item(tr("Find Next"), Shortcut("g"), if: isPDF) { window?.findNext(1) },
                item(tr("Find Previous"), Shortcut("g", shift), if: isPDF) { window?.findNext(-1) },
                item(tr("Use Selection for Find"), Shortcut("e"), if: { isPDF() && window?.desk.hasText == true }) { window?.findSelection() },
            ])),
        ])
        func arrange(_ title: String, _ key: Character, _ new: Desk.Arrangement) -> MenuItem {
            item(title, Shortcut(key), if: isPDF, on: { isPDF() && window?.desk.arrangement == new }) { window?.desk.arrangement = new; PreviewSettings.change { $0.arrangement = new } }
        }
        func side(_ title: String, _ key: Character, _ new: PreviewWindow.Side?, _ enabled: @escaping () -> Bool = { window != nil }) -> MenuItem {
            item(title, Shortcut(key, option), if: enabled, on: { window.map { new == nil ? !$0.isSideShown : $0.isSideShown && $0.showing == new } ?? false }) { window?.showSide(new) }
        }
        let view = MenuItem.view([
            side(tr("Hide Sidebar"), "1", nil), side(tr("Thumbnails"), "2", .pages), side(tr("Table of Contents"), "3", .contents, isPDF),
            side(tr("Highlights and Notes"), "4", .notes, isPDF), side(tr("Bookmarks"), "5", .bookmarks, isPDF),
            item(tr("Contact Sheet"), Shortcut("6", option), on: { window?.isSheet == true }) { if let window { window.setSheet(!window.isSheet) } }, .separator,
            arrange(tr("Continuous Scroll"), "1", .scrolling), arrange(tr("Single Page"), "2", .single), arrange(tr("Two Pages"), "3", .pairs), .separator,
            item(tr("Actual Size"), Shortcut("0")) { window?.desk.setZoom(1) },
            item(tr("Zoom to Fit"), Shortcut("9"), on: { window?.desk.fit == .whole }) { window?.desk.show(.whole) },
            item(tr("Zoom to Width"), on: { window?.desk.fit == .width }) { window?.desk.show(.width) },
            item(tr("Zoom In"), Shortcut("=")) { window?.desk.zoomStep(in: true) },
            item(tr("Zoom Out"), Shortcut("-")) { window?.desk.zoomStep(in: false) },
            item(tr("Zoom to Selection"), Shortcut("8"), if: { window?.desk.area != nil }) { window?.desk.zoomToArea() }, .separator,
            item(tr("Slideshow"), Shortcut("f", shift)) { if let window { Slideshow.start(window) } }, .separator,
            item(tr("Show Markup Toolbar"), Shortcut("a", shift), if: { window != nil }, on: { window?.isMarkupShown == true }) { window?.toggleMarkup() },
        ])
        let go = MenuItem(tr("Go"), submenu: Menu([
            item(tr("Previous"), Shortcut(.up, option), if: { window?.canStep.back == true }) { window?.step(-1) },
            item(tr("Next"), Shortcut(.down, option), if: { window?.canStep.on == true }) { window?.step(1) },
            item(tr("Go to Page…"), Shortcut("g", option), if: isPDF) { window?.goToPage() }, .separator,
            item(tr("Add Bookmark"), Shortcut("d"), if: { isPDF() && window?.isBookmarked == false }) { window?.addBookmark() },
        ]))
        func tool(_ title: String, _ kind: Drawn.Kind?, _ shortcut: Shortcut? = nil) -> MenuItem {
            let wanted: Desk.Tool = kind.map { .draw($0) } ?? .sketch
            return item(title, shortcut, if: { draws() && (kind != .note || isPDF()) }, on: { window?.desk.tool == wanted }) { if let window { if !window.isMarkupShown { window.toggleMarkup() }; window.choose(wanted) } }
        }
        let tools = MenuItem(tr("Tools"), submenu: Menu([
            item(tr("Show Info"), Shortcut("i")) { if let window { InfoWindow.show(window.document) } }, .separator,
            item(tr("Highlight Text"), Shortcut("h", [.command, .control]), if: marks) { window?.mark("highlight") },
            item(tr("Underline Text"), Shortcut("u", [.command, .control]), if: marks) { window?.mark("underline") },
            item(tr("Strike Through Text"), Shortcut("s", [.command, .control]), if: marks) { window?.mark("strike") }, .separator,
            item(tr("Rotate Left"), Shortcut("l"), if: turns) { window?.rotate(-1) },
            item(tr("Rotate Right"), Shortcut("r"), if: turns) { window?.rotate(1) },
            item(tr("Flip Horizontal"), if: picture) { window?.picture?.turn(.mirrored) },
            item(tr("Flip Vertical"), if: picture) { window?.picture?.turn(.upsideDown) },
            item(tr("Crop"), Shortcut("k"), if: { picture() && window?.desk.area != nil }) { window?.desk.crop() },
            item(tr("Adjust Color…"), Shortcut("c", option), if: picture) { if let document = window?.picture { AdjustColorPanel.show(document) } },
            item(tr("Adjust Size…"), if: picture) { window?.adjustSize() },
            item(tr("Instant Alpha"), if: picture, on: { window?.desk.tool == .instantAlpha }) { if let window { if !window.isMarkupShown { window.toggleMarkup() }; window.choose(window.desk.tool == .instantAlpha ? .select : .instantAlpha) } }, .separator,
            MenuItem(tr("Annotate"), submenu: Menu([
                tool(tr("Rectangle"), .box), tool(tr("Rounded Rectangle"), .roundedBox), tool(tr("Oval"), .oval), tool(tr("Line", context: "shape"), .line), tool(tr("Arrow"), .arrow),
                tool(tr("Polygon"), .polygon), tool(tr("Star"), .star), tool(tr("Speech Bubble"), .bubble), tool(tr("Highlight", context: "shape"), .highlight), tool(tr("Loupe"), .loupe), .separator,
                tool(tr("Text"), .text), tool(tr("Note"), .note, Shortcut("n", [.command, .control])), .separator,
                tool(tr("Sketch"), nil), tool(tr("Draw"), .pen),
            ])),
        ]))
        return Menu([file, edit, view, go, tools, MenuItem.window([])])
    }
}
