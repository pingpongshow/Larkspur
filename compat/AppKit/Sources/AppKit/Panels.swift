import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit
import LarkspurSystem
import UniformTypeIdentifiers

/// Holds AppKit views where Larkspur puts a view of its own, such as in an alert:
/// a window that is never shown, so the views still get clicks and keys.
final class EmbeddedViews: View {
    let holder: NSWindow
    init(_ view: NSView) {
        holder = NSWindow(contentRect: NSRect(origin: .zero, size: view.frame.size), styleMask: [], backing: .buffered, defer: true)
        holder.isEmbedded = true
        super.init()
        holder.contentView = view
        addSubview(holder.root)
    }
    override func naturalSize(forWidth width: Double?) -> Size {
        let s = holder.contentView?.frame.size ?? .zero
        return Size(Double(s.width), Double(s.height))
    }
    override func layout() { holder.root.frame = bounds }
}

// MARK: Alerts

public protocol NSAlertDelegate: AnyObject {
    func alertShowHelp(_ alert: NSAlert) -> Bool
}
extension NSAlertDelegate { public func alertShowHelp(_ alert: NSAlert) -> Bool { false } }

open class NSAlert: NSObject, @unchecked Sendable {
    public enum Style: UInt, Sendable { case warning, informational, critical }
    open var messageText = "Alert"
    open var informativeText = ""
    open var alertStyle = Style.warning
    open var icon: NSImage?
    public private(set) var buttons: [NSButton] = []
    open var showsHelp = false
    open var helpAnchor: String?
    open weak var delegate: NSAlertDelegate?
    open var showsSuppressionButton = false
    open var accessoryView: NSView?
    open lazy var suppressionButton: NSButton? = NSButton(checkboxWithTitle: "Don’t ask again", target: nil, action: nil)
    public private(set) lazy var window: NSWindow = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 140), styleMask: [.titled], backing: .buffered, defer: true)
    private var shown: Window? {
        didSet { if shown == nil { NSAlert.showing.removeAll { $0 === self } } else if !NSAlert.showing.contains(where: { $0 === self }) { NSAlert.showing.append(self) } }
    }
    /// Alerts on the screen, for the test dump.
    nonisolated(unsafe) static var showing: [NSAlert] = []

    public override init() { super.init() }
    public convenience init(error: Error) {
        self.init()
        let e = error as NSError
        messageText = e.localizedDescription
        informativeText = [e.localizedFailureReason, e.localizedRecoverySuggestion].compactMap { $0 }.joined(separator: "\n\n")
        for title in e.localizedRecoveryOptions ?? [] { addButton(withTitle: title) }
    }
    @discardableResult open func addButton(withTitle title: String) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.tag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + buttons.count
        if buttons.isEmpty { b.keyEquivalent = "\r" }
        else if title == "Cancel" || title == "Abbrechen" { b.keyEquivalent = "\u{1b}" }
        buttons.append(b)
        return b
    }
    open func layout() {}

    /// Makes Larkspur's alert; `answer` gets the button pressed.
    private func makeAlert(_ answer: @escaping (NSApplication.ModalResponse) -> Void) -> Alert {
        if buttons.isEmpty { addButton(withTitle: "OK") }
        let alert = Alert(messageText, message: informativeText, style: alertStyle == .informational ? .message : .warning)
        var extras: [View] = []
        if let accessoryView { extras.append(EmbeddedViews(accessoryView)) }
        if showsSuppressionButton, let s = suppressionButton {
            let check = Checkbox(s.title, state: s.state == .on ? .on : .off) { on in s.state = on ? .on : .off }
            extras.append(check)
        }
        if !extras.isEmpty { alert.extra = extras.count == 1 ? extras[0] : Stack(.vertical, spacing: 8, alignment: .leading, extras) }
        for (i, b) in buttons.enumerated() {
            let role: Alert.Role = b.keyEquivalent == "\u{1b}" ? .cancel : b.hasDestructiveAction ? .destructive : .normal
            alert.button(b.title, role: role) { [weak self] in
                guard let self else { return }
                let response = NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + i)
                // A button the app gave an action runs it, as on the Mac.
                if let action = b.action { b.sendAction(action, to: b.target) }
                shown = nil
                answer(response)
            }
        }
        return alert
    }
    /// Shows the alert by itself and waits for an answer.
    @discardableResult open func runModal() -> NSApplication.ModalResponse {
        var result: NSApplication.ModalResponse?
        let alert = makeAlert { result = $0 }
        NSApp.finishLaunching()
        shown = alert.show()
        kitApp.run(until: { result != nil || shown == nil })
        return result ?? .abort
    }
    /// Shows the alert on a window; `handler` gets the answer.
    open func beginSheetModal(for window: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        let alert = makeAlert { handler?($0) }
        guard let kit = window.kitWindow else { shown = alert.show(); return }
        shown = alert.show(on: kit)
    }
}

// MARK: Save and open panels

public protocol NSOpenSavePanelDelegate: AnyObject {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool
    func panel(_ sender: Any, validate url: URL) throws
    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?)
    func panelSelectionDidChange(_ sender: Any?)
}
extension NSOpenSavePanelDelegate {
    public func panel(_ sender: Any, shouldEnable url: URL) -> Bool { true }
    public func panel(_ sender: Any, validate url: URL) throws {}
    public func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {}
    public func panelSelectionDidChange(_ sender: Any?) {}
}

/// Asks where to keep a file, through Larkspur's file dialog.
open class NSSavePanel: NSPanel {
    open var url: URL?
    open var directoryURL: URL?
    open var nameFieldStringValue = ""
    open var nameFieldLabel = ""
    open var message = ""
    open var prompt = ""
    open var allowedContentTypes: [UTType] = []
    open var allowedFileTypes: [String]? {
        get { allowedContentTypes.isEmpty ? nil : allowedContentTypes.compactMap(\.preferredFilenameExtension) }
        set { allowedContentTypes = (newValue ?? []).compactMap { UTType(filenameExtension: $0) ?? UTType($0) } }
    }
    open var allowsOtherFileTypes = false
    open var canCreateDirectories = true
    open var canSelectHiddenExtension = false
    open var isExtensionHidden = false
    open var showsHiddenFiles = false
    open var showsTagField = false
    open var tagNames: [String]?
    open var treatsFilePackagesAsDirectories = false
    open var isExpanded: Bool { true }
    open var accessoryView: NSView?
    open weak var panelDelegate: NSOpenSavePanelDelegate?
    open override weak var delegate: NSWindowDelegate? { didSet { panelDelegate = delegate as? NSOpenSavePanelDelegate } }
    var isOpening: Bool { false }

    public convenience init() { self.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: true) }

    var kinds: [FileDialog.Kind] {
        guard !allowedContentTypes.isEmpty else { return [] }
        let endings = allowedContentTypes.flatMap { $0.tags[.filenameExtension] ?? [] }
        let name = allowedContentTypes.count == 1 ? (allowedContentTypes[0].localizedDescription ?? endings.first?.uppercased() ?? "Files") : "Supported Files"
        return endings.isEmpty ? [] : [FileDialog.Kind(name, endings)] + (allowsOtherFileTypes ? [FileDialog.Kind("All Files")] : [])
    }
    /// Asks; `done` gets the files, or nothing when the user cancels.
    func ask(on parent: NSWindow?, _ done: @escaping ([URL]?) -> Void) {
        let title = !message.isEmpty ? message : !title.isEmpty && title != "Window" ? title : isOpening ? "Open" : "Save"
        FileDialog.save(title, name: nameFieldStringValue.isEmpty ? "Untitled" : nameFieldStringValue, kinds, in: directoryURL?.path, on: parent?.kitWindow) { [weak self] answer in
            guard let self, let path = answer?.files.first else { return done(nil) }
            var u = URL(fileURLWithPath: path)
            if u.pathExtension.isEmpty, let ext = allowedContentTypes.first?.preferredFilenameExtension { u.appendPathExtension(ext) }
            url = u
            nameFieldStringValue = u.lastPathComponent
            directoryURL = u.deletingLastPathComponent()
            done([u])
        }
    }
    open func runModal() -> NSApplication.ModalResponse {
        var result: NSApplication.ModalResponse?
        NSApp.finishLaunching()
        ask(on: NSApp.keyWindow ?? NSApp.mainWindow) { [weak self] urls in self?.accept(urls); result = urls == nil ? .cancel : .OK }
        kitApp.run(until: { result != nil })
        return result ?? .cancel
    }
    open func begin(completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void) {
        ask(on: nil) { [weak self] urls in self?.accept(urls); handler(urls == nil ? .cancel : .OK) }
    }
    open func beginSheetModal(for window: NSWindow, completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void) {
        ask(on: window) { [weak self] urls in self?.accept(urls); handler(urls == nil ? .cancel : .OK) }
    }
    func accept(_ urls: [URL]?) {
        guard let urls else { return }
        for u in urls {
            do { try panelDelegate?.panel(self, validate: u) } catch { NSAlert(error: error).runModal() }
        }
    }
    open func validateVisibleColumns() {}
    open func ok(_ sender: Any?) {}
    open func cancel(_ sender: Any?) {}
}

open class NSOpenPanel: NSSavePanel {
    open var urls: [URL] = []
    open var canChooseFiles = true
    open var canChooseDirectories = false
    open var resolvesAliases = true
    open var allowsMultipleSelection = false
    open var isAccessoryViewDisclosed = false
    open var canDownloadUbiquitousContents = false
    open var canResolveUbiquitousConflicts = false
    override var isOpening: Bool { true }
    public convenience init() { self.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: true) }
    override func ask(on parent: NSWindow?, _ done: @escaping ([URL]?) -> Void) {
        let title = !message.isEmpty ? message : !prompt.isEmpty ? prompt : "Open"
        let finish: ([String]?) -> Void = { [weak self] files in
            guard let self, let files, !files.isEmpty else { return done(nil) }
            urls = files.map { URL(fileURLWithPath: $0) }
            url = urls.first
            directoryURL = url?.deletingLastPathComponent()
            done(urls)
        }
        if canChooseDirectories && !canChooseFiles {
            FileDialog.openFolder(title, in: directoryURL?.path, on: parent?.kitWindow) { finish($0.map { [$0] }) }
        } else {
            FileDialog.open(title, kinds, several: allowsMultipleSelection, in: directoryURL?.path, on: parent?.kitWindow) { finish($0?.files) }
        }
    }
}

// MARK: Colors and fonts

open class NSColorPanel: NSPanel {
    public struct Options: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue } }
    public enum Mode: Int, Sendable { case none = -1, gray, rgb, cmyk, hsb, customPalette, colorList, wheel, crayon }
    nonisolated(unsafe) private static var made: NSColorPanel?
    public static var shared: NSColorPanel { if let made { return made }; let p = NSColorPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 260), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true); made = p; p.setUp(); return p }
    public static var sharedColorPanelExists: Bool { made != nil }
    public static let colorDidChangeNotification = Notification.Name("NSColorPanelColorDidChangeNotification")
    open var color = NSColor.black { didSet { well?.color = color } }
    open var showsAlpha = false
    open var mode = Mode.wheel
    open var isContinuous = true
    open var alpha: CGFloat { color.alphaComponent }
    private var target: AnyObject?
    private var action: Selector?
    private var well: NSColorWell?
    open func setTarget(_ t: Any?) { target = t as AnyObject? }
    open func setAction(_ a: Selector?) { action = a }
    open func attachColorList(_ l: Any) {}
    open func detachColorList(_ l: Any) {}
    /// A grid of colors to choose from.
    private func setUp() {
        title = "Colors"
        let grid = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 260))
        let hues: [CGFloat] = [0, 0.08, 0.15, 0.33, 0.5, 0.6, 0.75, 0.9]
        for (row, brightness) in [1.0, 0.8, 0.6, 0.4].enumerated() {
            for (col, hue) in hues.enumerated() {
                let c = NSColor(hue: hue, saturation: 0.8, brightness: CGFloat(brightness), alpha: 1)
                let b = Swatch(frame: NSRect(x: 12 + CGFloat(col) * 27, y: 12 + CGFloat(row) * 27, width: 24, height: 24), color: c) { [weak self] in self?.choose(c) }
                grid.addSubview(b)
            }
        }
        for i in 0..<8 {
            let w = CGFloat(i) / 7
            let c = NSColor(white: w, alpha: 1)
            grid.addSubview(Swatch(frame: NSRect(x: 12 + CGFloat(i) * 27, y: 12 + 4 * 27, width: 24, height: 24), color: c) { [weak self] in self?.choose(c) })
        }
        let w = NSColorWell(frame: NSRect(x: 12, y: 12 + 5 * 27 + 8, width: 213, height: 40))
        well = w
        grid.addSubview(w)
        contentView = grid
    }
    private func choose(_ c: NSColor) {
        color = c
        if let action { NSApp.sendAction(action, to: target, from: self) }
        else { NSApp.sendAction(Selector("changeColor:"), to: nil, from: self) }
        NotificationCenter.default.post(name: NSColorPanel.colorDidChangeNotification, object: self)
    }
    private final class Swatch: NSView, @unchecked Sendable {
        let color: NSColor, pick: () -> Void
        init(frame: NSRect, color: NSColor, pick: @escaping () -> Void) { (self.color, self.pick) = (color, pick); super.init(frame: frame) }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) { color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill() }
        override func mouseUp(with event: NSEvent) { pick() }
    }
}

/// Chooses a family, a style and a size; each choice goes to the responder that answers `changeFont:`.
open class NSFontPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    nonisolated(unsafe) private static var made: NSFontPanel?
    public static var shared: NSFontPanel {
        if let made { return made }
        let p = NSFontPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        made = p
        p.setUp()
        return p
    }
    public static var sharedFontPanelExists: Bool { made != nil }
    private var families: [String] = []
    private let styles = ["Regular", "Italic", "Bold", "Bold Italic"]
    private let sizes: [CGFloat] = [9, 10, 11, 12, 13, 14, 18, 24, 36, 48, 64, 72]
    private var familyTable = NSTableView(), styleTable = NSTableView(), sizeTable = NSTableView()
    private let sizeField = NSTextField(string: "13")
    private let preview = NSTextField(labelWithString: "The quick brown fox")
    private weak var manager: NSFontManager?
    private var updating = false
    var chosen: NSFont?

    open func setPanelFont(_ font: NSFont, isMultiple: Bool) {
        updating = true
        defer { updating = false }
        chosen = font
        if let i = families.firstIndex(where: { $0.caseInsensitiveCompare(font.familyName ?? "") == .orderedSame }) {
            familyTable.selectRowIndexes([i], byExtendingSelection: false)
            familyTable.scrollRowToVisible(i)
        }
        let t = NSFontManager.shared.traits(of: font)
        styleTable.selectRowIndexes([(t.contains(.boldFontMask) ? 2 : 0) + (t.contains(.italicFontMask) ? 1 : 0)], byExtendingSelection: false)
        sizeField.stringValue = String(format: "%g", Double(font.pointSize))
        if let i = sizes.firstIndex(of: font.pointSize) { sizeTable.selectRowIndexes([i], byExtendingSelection: false) } else { sizeTable.deselectAll(nil) }
        preview.font = font
    }
    func show(for manager: NSFontManager) {
        self.manager = manager
        if let f = manager.selectedFont { setPanelFont(f, isMultiple: manager.isMultiple) }
        makeKeyAndOrderFront(nil)
    }
    private func column(_ table: NSTableView, _ title: String) -> NSScrollView {
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
        c.title = title
        table.addTableColumn(c)
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = false
        table.rowSizeStyle = .small
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        return scroll
    }
    private func setUp() {
        title = "Fonts"
        families = NSFontManager.shared.availableFontFamilies
        let root = NSView()
        let fam = column(familyTable, "Family"), sty = column(styleTable, "Typeface"), siz = column(sizeTable, "Size")
        sizeField.target = self
        sizeField.action = Selector("sizeTyped:")
        ObjCRuntime.register("sizeTyped:", NSFontPanel.self) { p, _ in p.choose(); return nil }
        preview.alignment = .center
        let sizeColumn = NSStackView(views: [sizeField, siz])
        sizeColumn.orientation = .vertical
        sizeColumn.spacing = 6
        let lists = NSStackView(views: [fam, sty, sizeColumn])
        lists.distribution = .fill
        lists.spacing = 8
        let all = NSStackView(views: [preview, lists])
        all.orientation = .vertical
        all.alignment = .width
        all.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        all.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(all)
        NSLayoutConstraint.activate([
            all.leadingAnchor.constraint(equalTo: root.leadingAnchor), all.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            all.topAnchor.constraint(equalTo: root.topAnchor), all.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            fam.widthAnchor.constraint(greaterThanOrEqualToConstant: 180), sty.widthAnchor.constraint(equalToConstant: 110), siz.widthAnchor.constraint(equalToConstant: 64),
            sizeField.widthAnchor.constraint(equalTo: siz.widthAnchor), preview.heightAnchor.constraint(equalToConstant: 44),
        ])
        contentView = root
        minSize = NSSize(width: 380, height: 240)
    }
    public func numberOfRows(in table: NSTableView) -> Int { table === familyTable ? families.count : table === styleTable ? styles.count : sizes.count }
    public func tableView(_ table: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? {
        table === familyTable ? families[row] : table === styleTable ? styles[row] : String(format: "%g", Double(sizes[row]))
    }
    public func tableViewSelectionDidChange(_ n: Notification) {
        guard !updating else { return }
        if (n.object as AnyObject?) === sizeTable, sizeTable.selectedRow >= 0 { sizeField.stringValue = String(format: "%g", Double(sizes[sizeTable.selectedRow])) }
        choose()
    }
    private func choose() {
        guard familyTable.selectedRow >= 0 else { return }
        let size = CGFloat(Double(sizeField.stringValue) ?? 13)
        var font = NSFont(name: families[familyTable.selectedRow], size: max(4, size)) ?? .systemFont(ofSize: size)
        let style = max(0, styleTable.selectedRow)
        var traits: NSFontTraitMask = []
        if style >= 2 { traits.insert(.boldFontMask) }
        if style % 2 == 1 { traits.insert(.italicFontMask) }
        if !traits.isEmpty { font = NSFontManager.shared.convert(font, toHaveTrait: traits) }
        chosen = font
        preview.font = font
        (manager ?? .shared).panelChose(font)
    }
}

// MARK: Printing

open class NSPrintInfo: NSObject, @unchecked Sendable {
    public enum PaperOrientation: Int, Sendable { case portrait, landscape }
    public enum PaginationMode: UInt, Sendable { case automatic, fit, clip }
    public struct AttributeKey: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let jobDisposition = AttributeKey(rawValue: "NSJobDisposition"), jobSavingURL = AttributeKey(rawValue: "NSJobSavingURL") }
    public struct JobDisposition: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let spool = JobDisposition(rawValue: "NSPrintSpoolJob"), save = JobDisposition(rawValue: "NSPrintSaveJob"), preview = JobDisposition(rawValue: "NSPrintPreviewJob") }
    nonisolated(unsafe) public static var shared = NSPrintInfo()
    open var setup = PageSetup()
    open var paperSize: NSSize { get { NSSize(width: setup.size.width, height: setup.size.height) } set { setup.paper = PaperSize("Custom", Double(newValue.width), Double(newValue.height)) } }
    open var orientation: PaperOrientation { get { setup.isLandscape ? .landscape : .portrait } set { setup.isLandscape = newValue == .landscape } }
    open var topMargin: CGFloat = 54, bottomMargin: CGFloat = 54, leftMargin: CGFloat = 54, rightMargin: CGFloat = 54
    open var horizontalPagination = PaginationMode.fit, verticalPagination = PaginationMode.automatic
    open var isHorizontallyCentered = true, isVerticallyCentered = false
    open var scalingFactor: CGFloat = 1
    open var jobDisposition = JobDisposition.spool
    open var dictionary_: [AttributeKey: Any] = [:]
    open func dictionary() -> NSMutableDictionary { NSMutableDictionary() }
    open var imageablePageBounds: NSRect { NSRect(x: leftMargin, y: bottomMargin, width: paperSize.width - leftMargin - rightMargin, height: paperSize.height - topMargin - bottomMargin) }
    open func updateFromPMPrintSettings() {}
    public override init() { super.init() }
}

open class NSPageLayout: NSObject, @unchecked Sendable {
    open func runModal() -> Int { 1 }
    open func runModal(with info: NSPrintInfo) -> Int { 1 }
    open func beginSheet(with info: NSPrintInfo, modalFor window: NSWindow, delegate: Any?, didEnd: Selector?, contextInfo: UnsafeMutableRawPointer?) {}
}

open class NSPrintPanel: NSObject, @unchecked Sendable {
    public struct Options: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let showsCopies = Options(rawValue: 1), showsPageRange = Options(rawValue: 2), showsPaperSize = Options(rawValue: 4), showsOrientation = Options(rawValue: 8), showsScaling = Options(rawValue: 16), showsPreview = Options(rawValue: 0x20000) }
    open var options: Options = []
    open func addAccessoryController(_ c: Any) {}
}

/// Prints a view: it is drawn into PDF pages, which Larkspur's print dialog prints or saves.
open class NSPrintOperation: NSObject, @unchecked Sendable {
    nonisolated(unsafe) public private(set) static var current: NSPrintOperation?
    public let view: NSView?
    open var printInfo: NSPrintInfo
    open var showsPrintPanel = true
    open var showsProgressPanel = true
    open var jobTitle: String?
    open var printPanel = NSPrintPanel()
    open var canSpawnSeparateThread = false
    open var pageOrder = 0
    public private(set) var currentPage = 0
    private var pdf: Data?
    public init(view: NSView, printInfo: NSPrintInfo = .shared) { self.view = view; self.printInfo = printInfo }
    public static func printOperation(with view: NSView, printInfo: NSPrintInfo = .shared) -> NSPrintOperation { NSPrintOperation(view: view, printInfo: printInfo) }
    public static func pdfOperation(with view: NSView, inside rect: NSRect, to data: NSMutableData, printInfo: NSPrintInfo = .shared) -> NSPrintOperation {
        let op = NSPrintOperation(view: view, printInfo: printInfo)
        op.pdfTarget = data
        op.pdfRect = rect
        op.showsPrintPanel = false
        return op
    }
    public static func pdfOperation(with view: NSView, inside rect: NSRect, toPath path: String, printInfo: NSPrintInfo = .shared) -> NSPrintOperation {
        let op = pdfOperation(with: view, inside: rect, to: NSMutableData(), printInfo: printInfo)
        op.pdfPath = path
        return op
    }
    private var pdfTarget: NSMutableData?
    private var pdfRect: NSRect?
    private var pdfPath: String?

    /// The view drawn into pages as tall as the paper's printable part, after the view's own pagination.
    func makePDF() -> Data? {
        guard let view else { return nil }
        let setup = printInfo.setup
        let pageSize = Size(setup.size.width, setup.size.height)
        let area = NSRect(x: printInfo.leftMargin, y: printInfo.topMargin, width: pageSize.width - printInfo.leftMargin - printInfo.rightMargin, height: pageSize.height - printInfo.topMargin - printInfo.bottomMargin)
        let whole = pdfRect ?? view.bounds
        let scale = printInfo.horizontalPagination == .fit && whole.width > area.width ? area.width / whole.width : printInfo.scalingFactor
        var range = NSRange(location: 1, length: 0)
        let known = view.knowsPageRange(&range)
        let count = known ? max(1, range.length) : max(1, Int(ceil(whole.height * scale / area.height)))
        guard let maker = PDFMaker(title: jobTitle ?? view.window?.title ?? NSApplication.shared.appName) else { return nil }
        NSPrintOperation.current = self
        defer { NSPrintOperation.current = nil }
        for page in 0..<count {
            currentPage = range.location + page
            let rect = known ? view.rectForPage(currentPage) : NSRect(x: whole.minX, y: whole.minY + CGFloat(page) * area.height / scale, width: whole.width, height: min(area.height / scale, whole.maxY - (whole.minY + CGFloat(page) * area.height / scale)))
            maker.page(pageSize) { canvas in
                canvas.translated(Double(area.minX), Double(area.minY)) {
                    canvas.scaled(Double(scale), around: Point(0, 0)) {
                        canvas.clipped(to: Rect(0, 0, Double(rect.width), Double(rect.height))) {
                            canvas.translated(-Double(rect.minX), -Double(rect.minY)) {
                                view.drawForPrinting(canvas, rect)
                            }
                        }
                    }
                }
            }
        }
        return maker.finish()
    }
    @discardableResult open func run() -> Bool {
        if let target = pdfTarget {
            guard let data = makePDF() else { return false }
            target.setData(data)
            if let pdfPath { return (try? data.write(to: URL(fileURLWithPath: pdfPath))) != nil }
            return true
        }
        guard let window = view?.window?.kitWindow ?? NSApp.keyWindow?.kitWindow ?? NSApp.mainWindow?.kitWindow else {
            return false
        }
        let title = jobTitle ?? view?.window?.title ?? NSApplication.shared.appName
        PrintDialog.show(title, pages: 1, ending: "pdf", on: window) { [weak self] done in done(self?.makePDF()) }
        return true
    }
    open func runModal(for window: NSWindow, delegate: Any?, didRun: Selector?, contextInfo: UnsafeMutableRawPointer?) { _ = run() }
    open func cleanUp() {}
}

