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
        let always = { true }, isPDF = { window?.pdf != nil }, picture = { window?.picture?.canEdit == true }, marks = { window?.pdf?.canEdit == true && window?.desk.hasText == true }, turns = { window?.canRotate == true }
        let recent = Menu()
        recent.willOpen = {
            let files = PreviewSettings.now.recent.filter { FileManager.default.fileExists(atPath: $0) }
            $0.items = files.map { path in MenuItem((path as NSString).lastPathComponent) { PreviewWindow.open([path]) } } + (files.isEmpty ? [] : [.separator]) + [MenuItem("Clear Menu", isEnabled: !files.isEmpty) { PreviewSettings.change { $0.recent = [] } }]
        }
        let file = MenuItem.file([
            item("New from Clipboard", Shortcut("n"), if: { Clipboard.shared.hasPicture }) { PreviewWindow.newFromClipboard() },
            item("Open…", Shortcut("o"), if: always) { PreviewWindow.askToOpen() },
            MenuItem("Open Recent", submenu: recent),
            .separator,
            item("Save", Shortcut("s"), if: { window?.document.isEdited == true }) { if let window { window.save(window.document) } },
            { let item = item("Export…", Shortcut("s", shift)) { if let window { window.export(window.document) } }; let update = item.update; item.update = { update?($0); $0.title = isPDF() ? "Save a Copy…" : "Export…" }; return item }(),
            item("Export Page as Picture…", if: isPDF) { window?.exportPage() },
            item("Revert to Saved", if: { window?.document.isEdited == true }) { window?.revert() },
            .separator,
            item("Show in Files", Shortcut("r", shift)) { if let window { FilesApp.show([window.document.path]) } },
            item("Print…", Shortcut("p")) { window?.print() },
        ])
        let edit = MenuItem.edit([
            .separator,
            MenuItem("Find", submenu: Menu([
                item("Find…", Shortcut("f"), if: isPDF) { window?.beginFinding() },
                item("Find Next", Shortcut("g"), if: isPDF) { window?.findNext(1) },
                item("Find Previous", Shortcut("g", shift), if: isPDF) { window?.findNext(-1) },
                item("Use Selection for Find", Shortcut("e"), if: { isPDF() && window?.desk.hasText == true }) { window?.findSelection() },
            ])),
        ])
        func arrange(_ title: String, _ key: Character, _ new: Desk.Arrangement) -> MenuItem {
            item(title, Shortcut(key), if: isPDF, on: { isPDF() && window?.desk.arrangement == new }) { window?.desk.arrangement = new; PreviewSettings.change { $0.arrangement = new } }
        }
        func side(_ title: String, _ key: Character, _ new: PreviewWindow.Side?, _ enabled: @escaping () -> Bool = { window != nil }) -> MenuItem {
            item(title, Shortcut(key, option), if: enabled, on: { window.map { new == nil ? !$0.isSideShown : $0.isSideShown && $0.showing == new } ?? false }) { window?.showSide(new) }
        }
        let view = MenuItem.view([
            side("Hide Sidebar", "1", nil), side("Thumbnails", "2", .pages), side("Table of Contents", "3", .contents, isPDF), .separator,
            arrange("Continuous Scroll", "1", .scrolling), arrange("Single Page", "2", .single), arrange("Two Pages", "3", .pairs), .separator,
            item("Actual Size", Shortcut("0")) { window?.desk.setZoom(1) },
            item("Zoom to Fit", Shortcut("9"), on: { window?.desk.fit == .whole }) { window?.desk.show(.whole) },
            item("Zoom to Width", on: { window?.desk.fit == .width }) { window?.desk.show(.width) },
            item("Zoom In", Shortcut("=")) { window?.desk.zoomStep(in: true) },
            item("Zoom Out", Shortcut("-")) { window?.desk.zoomStep(in: false) },
            item("Zoom to Selection", Shortcut("8"), if: { window?.desk.area != nil }) { window?.desk.zoomToArea() }, .separator,
            item("Show Markup Toolbar", Shortcut("a", shift), if: { window?.picture != nil }, on: { window?.isMarkupShown == true }) { window?.toggleMarkup() },
        ])
        let go = MenuItem("Go", submenu: Menu([
            item("Previous", Shortcut(.up, option), if: { window?.canStep.back == true }) { window?.step(-1) },
            item("Next", Shortcut(.down, option), if: { window?.canStep.on == true }) { window?.step(1) },
            item("Go to Page…", Shortcut("g", option), if: isPDF) { window?.goToPage() },
        ]))
        func tool(_ title: String, _ kind: Drawn.Kind) -> MenuItem {
            item(title, if: picture, on: { window?.desk.tool == .draw(kind) }) { if let window { if !window.isMarkupShown { window.toggleMarkup() }; window.choose(.draw(kind)) } }
        }
        let tools = MenuItem("Tools", submenu: Menu([
            item("Show Info", Shortcut("i")) { if let window { InfoWindow.show(window.document) } }, .separator,
            item("Highlight Text", Shortcut("h", [.command, .control]), if: marks) { window?.mark("highlight") },
            item("Underline Text", Shortcut("u", [.command, .control]), if: marks) { window?.mark("underline") },
            item("Strike Through Text", Shortcut("s", [.command, .control]), if: marks) { window?.mark("strike") }, .separator,
            item("Rotate Left", Shortcut("l"), if: turns) { window?.rotate(-1) },
            item("Rotate Right", Shortcut("r"), if: turns) { window?.rotate(1) },
            item("Flip Horizontal", if: picture) { window?.picture?.turn(.mirrored) },
            item("Flip Vertical", if: picture) { window?.picture?.turn(.upsideDown) },
            item("Crop", Shortcut("k"), if: { picture() && window?.desk.area != nil }) { window?.desk.crop() },
            item("Adjust Size…", if: picture) { window?.adjustSize() }, .separator,
            MenuItem("Draw", submenu: Menu([tool("Pen", .pen), tool("Line", .line), tool("Arrow", .arrow), tool("Rectangle", .box), tool("Oval", .oval), tool("Text", .text)])),
        ]))
        return Menu([file, edit, view, go, tools, MenuItem.window([])])
    }
}
