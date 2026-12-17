import Foundation

/// The small drawings beside well-known menu items. An item that has none of
/// its own gets the one that goes with its title, so that the same thing looks
/// the same in every app, also in those that know nothing of Larkspur.
enum MenuSymbols {
    static func find(_ title: String) -> Symbol? {
        if let found = cache[title] { return found }
        // By the English of a translated title.
        var plain = Language.english(of: title).trimmingCharacters(in: .whitespaces)
        while let last = plain.last, last == "…" || last == "." { plain.removeLast() }
        let words = plain.lowercased()
        let found = exact[words] ?? starts.first { words.hasPrefix($0.0) }?.1
        // Titles with names of files in them would pile up.
        if cache.count > 2000 { cache = [:] }
        cache[title] = .some(found)
        return found
    }
    nonisolated(unsafe) private static var cache: [String: Symbol?] = [:]

    private static let starts: [(String, Symbol)] = [
        ("about ", .info), ("hide others", .eyeClosed), ("hide ", .eyeClosed), ("quit ", .power), ("force quit", .crossCircle),
        ("open “", .openArrow), ("copy ", .copy), ("cut ", .scissors), ("eject ", .eject), ("log out", .userCircle), ("new window", .newWindow),
        ("undo ", .undo), ("redo ", .redo), ("export ", .export), ("print ", .printer), ("compress ", .archive), ("remove “", .trash), ("save as", .save), ("close ", .cross), ("open with", .openArrow),
    ]

    private static let exact: [String: Symbol] = {
        var out: [String: Symbol] = [:]
        func add(_ symbol: Symbol, _ titles: String...) { for title in titles { out[title] = symbol } }
        // The system menu.
        add(.info, "about", "get info", "show info", "info", "properties", "document properties", "page info")
        add(.gear, "settings", "preferences", "options", "dock settings", "keyboard settings", "menu bar settings", "configure")
        add(.store, "app store")
        add(.clock, "recent items", "recents", "open recent", "recent folders", "recent files", "history", "reopen with", "revert to saved")
        add(.crossCircle, "force quit", "stop")
        add(.sleep, "sleep", "suspend")
        add(.triangleLeft, "restart", "reboot")
        add(.power, "shut down", "quit", "exit")
        add(.lock, "lock screen")
        add(.userCircle, "log out")
        // App and window.
        add(.eyeClosed, "hide", "hide others")
        add(.eye, "show all", "quick preview", "show hidden files", "show hidden", "preview", "print preview")
        add(.minimizeWindow, "minimize")
        add(.zoomWindow, "zoom")
        add(.fullScreen, "enter full screen", "exit full screen", "full screen", "fullscreen", "presentation")
        add(.layers, "bring all to front")
        add(.previousTab, "show previous tab", "previous tab")
        add(.nextTab, "show next tab", "next tab")
        add(.windowPlus, "move tab to new window")
        // File.
        add(.newWindow, "new window", "new files window", "open in new window", "new private window")
        add(.tabPlus, "new tab", "open in new tab")
        add(.documentPlus, "new", "new document", "new file", "new from clipboard")
        add(.folderPlus, "new folder", "new folder with selection")
        add(.terminal, "new terminal at folder", "open terminal", "open in terminal")
        add(.openArrow, "open", "open link", "open file")
        add(.cross, "close", "close window", "close tab", "close other tabs", "close all")
        add(.save, "save", "save as", "save all", "save a copy", "save page as", "save with")
        add(.export, "export", "export page as picture", "export text", "export as", "share", "send to")
        add(.envelope, "mail", "email", "send by mail", "email link", "mail link to this page") // never shown
        add(.importArrow, "import")
        add(.printer, "print", "print test page", "page setup")
        add(.pencil, "rename", "edit", "markup", "change name", "show markup toolbar")
        add(.archive, "compress", "create archive", "extract here", "extract", "extract to")
        add(.duplicate, "duplicate")
        add(.link, "make link", "make alias", "create link", "copy link", "link", "insert link", "show original")
        add(.folderArrow, "show in files", "show in enclosing folder", "show folder in files", "go to folder", "open containing folder")
        add(.dock, "add to dock", "keep in dock", "remove from dock")
        add(.trash, "move to trash", "delete", "delete immediately", "empty trash", "remove", "trash", "clear menu")
        add(.putBack, "put back", "restore")
        add(.eject, "eject", "unmount")
        add(.tag, "tags")
        // Edit.
        add(.undo, "undo", "undo typing")
        add(.redo, "redo")
        add(.scissors, "cut")
        add(.copy, "copy")
        add(.paste, "paste", "paste and match style", "paste special", "paste without formatting")
        add(.selectAll, "select all", "remember last selection")
        add(.clipboard, "show clipboard", "clipboard")
        add(.search, "find", "find and replace", "search", "use selection for find", "find selection", "replace", "find in page")
        add(.chevronDown, "find next", "next")
        add(.chevronUp, "find previous", "previous")
        add(.line, "go to line", "go to page")
        add(.smile, "emoji & symbols", "insert emoji", "emoji")
        add(.microphone, "start dictation")
        add(.letters, "transformations", "format", "font", "fonts", "default font size", "text encoding")
        // View.
        add(.grid, "as icons", "icons", "icon view", "grid view")
        add(.list, "as list", "list view")
        add(.columns, "as columns", "columns", "column view")
        add(.gallery, "as gallery", "thumbnails")
        add(.sort, "sort by", "arrange items", "sort")
        add(.sidebar, "add to sidebar", "remove from sidebar", "show sidebar", "hide sidebar", "sidebar", "side pane")
        add(.zoomIn, "zoom in", "bigger", "enlarge")
        add(.zoomOut, "zoom out", "smaller", "shrink")
        add(.actualSize, "actual size", "normal size", "original size", "reset zoom", "zoom to fit", "zoom to width", "zoom to selection")
        add(.restart, "reload", "refresh", "reload page")
        add(.rotateLeft, "rotate left", "rotate counterclockwise")
        add(.rotateRight, "rotate right", "rotate clockwise")
        add(.crop, "crop", "adjust size")
        // Go.
        add(.chevronLeft, "back")
        add(.chevronRight, "forward")
        add(.chevronUp, "enclosing folder", "up")
        add(.home, "home", "home page")
        add(.document, "documents")
        add(.desktop, "desktop")
        add(.download, "downloads")
        add(.picture, "pictures", "image", "picture")
        add(.computer, "computer", "this computer", "about this computer")
        add(.globe, "network")
        add(.store, "apps", "applications")
        add(.server, "connect to server", "connect")
        add(.question, "help", "contents", "user manual", "documentation", "help contents")
        add(.keyboard, "keyboard shortcuts")
        add(.bookmark, "bookmarks", "bookmark", "add bookmark", "bookmark this page", "bookmark current tab")
        return out
    }()
}

extension Symbol {
    public static let info = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M8.8 9.2 H10.2 V13.6 M8.6 13.6 H11.8 M10 6.4 V6.5")
    public static let question = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M7.9 8.2 A2.1 2.1 0 1 1 10.9 10 C10.2 10.4 10 10.8 10 11.6 M10 13.8 V13.9")
    public static let crossCircle = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M7.6 7.6 L12.4 12.4 M12.4 7.6 L7.6 12.4")
    public static let userCircle = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M12.3 8 A2.3 2.3 0 1 1 7.7 8 A2.3 2.3 0 1 1 12.3 8 M5.4 15.2 A5 5 0 0 1 14.6 15.2")
    public static let clock = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 5.6 V10 H6.8")
    public static let download = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 6.2 V13.2 M7.2 10.6 L10 13.4 L12.8 10.6")
    public static let smile = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M7.6 7.8 V8.4 M12.4 7.8 V8.4 M6.6 11.4 A3.6 3.6 0 0 0 13.4 11.4 Z")
    public static let sleep = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M3.4 12 H16.6")
    public static let triangleLeft = Symbol(path: "M14.5 4.2 V15.8 L4.4 10 Z")
    /// A piece of a puzzle, for extensions.
    public static let puzzle = Symbol(path: "M4 7 H7.2 A1.8 1.8 0 1 1 10.8 7 H14 V9.7 A1.8 1.8 0 1 1 14 13.3 V16.5 H10.6 A1.8 1.8 0 1 0 7.4 16.5 H4 Z")
    public static let gear = Symbol(path: "M15 10 A5 5 0 1 1 5 10 A5 5 0 1 1 15 10 M12 10 A2 2 0 1 1 8 10 A2 2 0 1 1 12 10 M10 5 V3 M10 15 V17 M5 10 H3 M15 10 H17 M6.46 6.46 L5.05 5.05 M13.54 13.54 L14.95 14.95 M13.54 6.46 L14.95 5.05 M6.46 13.54 L5.05 14.95")
    public static let store = Symbol(path: "M11.4 4 L6.2 13 M8.8 4.2 L14.9 14.8 M3.2 13 H10.8 M13 13 H16.8 M5 15 L4.4 16")
    public static let eye = Symbol(path: "M2.6 10 C5 6.4 7.4 5 10 5 C12.6 5 15 6.4 17.4 10 C15 13.6 12.6 15 10 15 C7.4 15 5 13.6 2.6 10 Z M12.4 10 A2.4 2.4 0 1 1 7.6 10 A2.4 2.4 0 1 1 12.4 10")
    public static let eyeClosed = Symbol(path: "M2.6 10 C5 6.4 7.4 5 10 5 C12.6 5 15 6.4 17.4 10 C15 13.6 12.6 15 10 15 C7.4 15 5 13.6 2.6 10 Z M4.4 15.6 L15.6 4.4")
    public static let openArrow = Symbol(path: "M5.5 4 H14.5 A1.5 1.5 0 0 1 16 5.5 V14.5 A1.5 1.5 0 0 1 14.5 16 H5.5 A1.5 1.5 0 0 1 4 14.5 V5.5 A1.5 1.5 0 0 1 5.5 4 Z M7.6 12.4 L12.4 7.6 M8.8 7.6 H12.4 V11.2")
    public static let newWindow = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M10 7.4 V12.6 M7.4 10 H12.6")
    public static let windowPlus = Symbol(path: "M3 9.4 V6 A1.5 1.5 0 0 1 4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H9.4 M5 11.6 V16.8 M2.4 14.2 H7.6 M3.2 7.6 H16.8")
    public static let minimizeWindow = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M7.4 10 H12.6")
    public static let zoomWindow = Symbol(path: "M7 7 H13 V13 H7 Z M3.4 6.6 V4.6 A1.2 1.2 0 0 1 4.6 3.4 H6.6 M13.4 3.4 H15.4 A1.2 1.2 0 0 1 16.6 4.6 V6.6 M16.6 13.4 V15.4 A1.2 1.2 0 0 1 15.4 16.6 H13.4 M6.6 16.6 H4.6 A1.2 1.2 0 0 1 3.4 15.4 V13.4")
    public static let fullScreen = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M6 10 V7.4 H8.6 M6.2 7.6 L8.8 10 M14 10 V12.6 H11.4 M13.8 12.4 L11.2 10")
    public static let layers = Symbol(path: "M10 3.6 L16.6 7 L10 10.4 L3.4 7 Z M3.4 10 L10 13.4 L16.6 10 M3.4 13 L10 16.4 L16.6 13")
    public static let previousTab = Symbol(path: "M4.5 4.5 H15.5 V15.5 H4.5 Z M11.4 7.4 L8.6 10 L11.4 12.6")
    public static let nextTab = Symbol(path: "M4.5 4.5 H15.5 V15.5 H4.5 Z M8.6 7.4 L11.4 10 L8.6 12.6")
    public static let tabPlus = Symbol(path: "M7.5 6.5 H15 A1.5 1.5 0 0 1 16.5 8 V15 A1.5 1.5 0 0 1 15 16.5 H8 A1.5 1.5 0 0 1 6.5 15 V8 A1.5 1.5 0 0 1 8 6.5 M4 13 A1 1 0 0 1 3.5 12 V5 A1.5 1.5 0 0 1 5 3.5 H12 A1 1 0 0 1 13 4 M11.5 9 V14 M9 11.5 H14")
    public static let duplicate = Symbol(path: "M8 6.5 H15 A1.5 1.5 0 0 1 16.5 8 V15 A1.5 1.5 0 0 1 15 16.5 H8 A1.5 1.5 0 0 1 6.5 15 V8 A1.5 1.5 0 0 1 8 6.5 Z M4 13 A1 1 0 0 1 3.5 12 V5 A1.5 1.5 0 0 1 5 3.5 H12 A1 1 0 0 1 13 4 M11.5 9 V14 M9 11.5 H14")
    public static let documentPlus = Symbol(path: "M9 17 H5.5 V3 H11.5 L15 6.5 V9 M11.5 3 V6.5 H15 M14 11.4 V17 M11.2 14.2 H16.8")
    public static let folderPlus = Symbol(path: "M9.4 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V9 M14 11 V16.6 M11.2 13.8 H16.8")
    public static let folderArrow = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M7 11 H13 M10.8 8.8 L13 11 L10.8 13.2")
    public static let terminal = Symbol(path: "M3 4.5 H17 V15.5 H3 Z M5.8 7.6 L8.4 10 L5.8 12.4 M9.8 12.6 H13.4")
    public static let save = Symbol(path: "M10 3 V11.6 M6.8 8.6 L10 11.8 L13.2 8.6 M4 11.5 V15 A1.5 1.5 0 0 0 5.5 16.5 H14.5 A1.5 1.5 0 0 0 16 15 V11.5")
    public static let export = Symbol(path: "M10 12 V3 M6.8 6 L10 2.8 L13.2 6 M7 8.5 H5 V17 H15 V8.5 H13")
    public static let importArrow = Symbol(path: "M10 3 V12 M6.8 9 L10 12.2 L13.2 9 M7 7 H5 V17 H15 V7 H13")
    public static let pencil = Symbol(path: "M4 16 L4.8 12.8 L13.4 4.2 A1.2 1.2 0 0 1 15.1 4.2 L15.8 4.9 A1.2 1.2 0 0 1 15.8 6.6 L7.2 15.2 Z M12 5.6 L14.4 8")
    public static let archive = Symbol(path: "M5.5 3 H14.5 V17 H5.5 Z M10 3 V4 M10 5.6 V6.6 M10 8.2 V9.2 M8.8 11 H11.2 V14 H8.8 Z")
    public static let link = Symbol(path: "M8.6 11.4 A3 3 0 0 0 12.8 11.4 L15.4 8.8 A3 3 0 0 0 11.2 4.6 L10.2 5.6 M11.4 8.6 A3 3 0 0 0 7.2 8.6 L4.6 11.2 A3 3 0 0 0 8.8 15.4 L9.8 14.4")
    public static let putBack = Symbol(path: "M4 8.5 H12.5 A3.75 3.75 0 0 1 12.5 16 H8 M7 5.5 L4 8.5 L7 11.5")
    public static let undo = Symbol(path: "M4 7.5 H12.5 A4 4 0 0 1 12.5 15.5 H8 M7.2 4.3 L4 7.5 L7.2 10.7")
    public static let redo = Symbol(path: "M16 7.5 H7.5 A4 4 0 0 0 7.5 15.5 H12 M12.8 4.3 L16 7.5 L12.8 10.7")
    public static let eject = Symbol(path: "M10 4.4 L16 11.4 H4 Z M4 14.8 H16")
    public static let tag = Symbol(path: "M4 9.6 V5 A1 1 0 0 1 5 4 H9.6 L16.2 10.6 A1.2 1.2 0 0 1 16.2 12.3 L12.3 16.2 A1.2 1.2 0 0 1 10.6 16.2 Z M7.2 7.2 H7.3")
    public static let scissors = Symbol(path: "M7.4 6 A2 2 0 1 1 3.4 6 A2 2 0 1 1 7.4 6 M7.4 14 A2 2 0 1 1 3.4 14 A2 2 0 1 1 7.4 14 M7.2 7 L16.8 13 M7.2 13 L16.8 7")
    public static let copy = Symbol(path: "M8.5 6.5 H12.8 L15.5 9.2 V16.5 H8.5 Z M6 13.5 H4.5 V3.5 H10 L12 5.2")
    public static let paste = Symbol(path: "M7 15.5 H4.5 V5 H6.5 M11.5 5 H13.5 V7 M6.5 3.6 H11.5 V6.2 H6.5 Z M9.5 9 H16 V16.5 H9.5 Z")
    public static let clipboard = Symbol(path: "M7.5 5 H5.5 V16.5 H14.5 V5 H12.5 M7.5 3.5 H12.5 V6.3 H7.5 Z")
    public static let selectAll = Symbol(path: "M3 7.4 V6 A1.5 1.5 0 0 1 4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V7.4 M17 12.6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V12.6 M7.6 12.8 L10 7.2 L12.4 12.8 M8.5 11 H11.5")
    public static let line = Symbol(path: "M4 5.5 H16 M4 14.5 H16 M4 10 H12.4 M10.4 7.8 L12.6 10 L10.4 12.2")
    public static let letters = Symbol(path: "M3 14.5 L7 5 L11 14.5 M4.4 11.4 H9.6 M17 14.5 V9.6 M17 12 A2.4 2.4 0 1 1 12.2 12 A2.4 2.4 0 1 1 17 12")
    public static let columns = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M7.7 4.5 V15.5 M12.3 4.5 V15.5")
    public static let gallery = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V10.5 A1.5 1.5 0 0 1 15.5 12 H4.5 A1.5 1.5 0 0 1 3 10.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M4 15.2 H5.2 M7.6 15.2 H8.8 M11.2 15.2 H12.4 M14.8 15.2 H16")
    public static let sort = Symbol(path: "M6.6 15.5 V4.5 M3.6 7.4 L6.6 4.4 L9.6 7.4 M13.4 4.5 V15.5 M10.4 12.6 L13.4 15.6 L16.4 12.6")
    public static let zoomIn = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16 M8.5 6.6 V10.4 M6.6 8.5 H10.4")
    public static let zoomOut = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16 M6.6 8.5 H10.4")
    public static let actualSize = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16 M7.4 7.6 L8.7 6.6 V10.6")
    public static let rotateLeft = Symbol(path: "M5 7 A6 6 0 1 1 4 11 M4.6 3.6 V7.2 H8.2")
    public static let rotateRight = Symbol(path: "M15 7 A6 6 0 1 0 16 11 M15.4 3.6 V7.2 H11.8")
    public static let crop = Symbol(path: "M6 2.8 V14 H17.2 M2.8 6 H14 V17.2")
    public static let home = Symbol(path: "M3 10 L10 3.8 L17 10 M5 8.6 V16 H8.4 V11.6 H11.6 V16 H15 V8.6")
    public static let desktop = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M3.2 7.2 H16.8 M6.4 12.8 H13.6")
    public static let server = Symbol(path: "M4.5 3.5 H15.5 V11.5 H4.5 Z M10 11.5 V15 M4.5 15.6 H8.6 M11.4 15.6 H15.5 M11.4 15.6 A1.4 1.4 0 1 1 8.6 15.6 A1.4 1.4 0 1 1 11.4 15.6")
    public static let bookmark = Symbol(path: "M6 3.5 H14 V16.5 L10 13.2 L6 16.5 Z")
    public static let cloud = Symbol(path: "M6 15 A3.2 3.2 0 0 1 5.6 8.7 A4.6 4.6 0 0 1 14.4 8 A3.6 3.6 0 0 1 14 15 Z")
    /// Windows side by side: Overview.
    public static let windows = Symbol(path: "M3 4.5 H10.5 V9.5 H3 Z M12.5 4.5 H17 V11.5 H12.5 Z M3 11.5 H7.5 V15.5 H3 Z M12.5 13.5 H17 V15.5 H12.5 Z")
    public static let note = Symbol(path: "M7.5 14.5 A2 2 0 1 1 3.5 14.5 A2 2 0 1 1 7.5 14.5 M16 13 A2 2 0 1 1 12 13 A2 2 0 1 1 16 13 M7.5 14.5 V5.2 L16 3.5 V13 M7.5 8.2 L16 6.5")
    public static let camera = Symbol(path: "M3 7.5 A1.5 1.5 0 0 1 4.5 6 H6.6 L7.8 4.4 H12.2 L13.4 6 H15.5 A1.5 1.5 0 0 1 17 7.5 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M12.8 10.6 A2.8 2.8 0 1 1 7.2 10.6 A2.8 2.8 0 1 1 12.8 10.6")
}
