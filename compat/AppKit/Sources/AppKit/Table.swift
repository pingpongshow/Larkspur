import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

// Sort descriptors by key: Foundation on Linux has no key-value coding, so the key is kept here.
nonisolated(unsafe) private var sortKeys: [ObjectIdentifier: String] = [:]
nonisolated(unsafe) private var sortComparators: [ObjectIdentifier: Comparator] = [:]
private struct SortKeyHolder { var value = 0 }
extension NSSortDescriptor {
    public convenience init(key: String, ascending: Bool) {
        self.init(keyPath: \SortKeyHolder.value, ascending: ascending)
        sortKeys[ObjectIdentifier(self)] = key
    }
    public convenience init(key: String, ascending: Bool, selector: Selector?) { self.init(key: key, ascending: ascending) }
    /// With a comparator for the values, which is kept: `keyComparator`.
    public convenience init(key: String, ascending: Bool, comparator: @escaping Comparator) {
        self.init(key: key, ascending: ascending)
        sortComparators[ObjectIdentifier(self)] = comparator
    }
    /// The key it was made with; `key` on the Mac.
    public var sortKey: String? { sortKeys[ObjectIdentifier(self)] }
    /// As on the Mac (Foundation on Linux has the name, but only for key paths).
    public var key: String? { sortKey }
    public var keyComparator: Comparator? { sortComparators[ObjectIdentifier(self)] }
    /// The same key, the other way round.
    public var reversedByKey: NSSortDescriptor { sortKey.map { NSSortDescriptor(key: $0, ascending: !ascending) } ?? (reversedSortDescriptor as! NSSortDescriptor) }
}

// MARK: Columns and the header

open class NSTableColumn: NSObject, @unchecked Sendable {
    public struct ResizingOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let autoresizingMask = ResizingOptions(rawValue: 1), userResizingMask = ResizingOptions(rawValue: 2) }
    open var identifier: NSUserInterfaceItemIdentifier
    open weak var tableView: NSTableView?
    open var width: CGFloat = 100 { didSet { width = min(max(width, minWidth), maxWidth); if oldValue != width { tableView?.columnsChanged() } } }
    open var minWidth: CGFloat = 10
    open var maxWidth: CGFloat = 100000
    open var title: String { get { headerCell.stringValue } set { headerCell.stringValue = newValue; tableView?.headerView?.needsDisplay = true } }
    open var headerCell = NSTableHeaderCell(textCell: "")
    open var headerToolTip: String?
    open var dataCell: Any = NSTextFieldCell()
    open var isEditable = true
    open var isHidden = false { didSet { tableView?.columnsChanged() } }
    open var resizingMask: ResizingOptions = [.autoresizingMask, .userResizingMask]
    open var sortDescriptorPrototype: NSSortDescriptor?
    public init(identifier: NSUserInterfaceItemIdentifier) { self.identifier = identifier }
    public convenience override init() { self.init(identifier: NSUserInterfaceItemIdentifier("")) }
    open func sizeToFit() { width = max(minWidth, headerCell.cellSize.width + 16) }
    open func dataCell(forRow row: Int) -> Any { dataCell }
}
open class NSTableHeaderCell: NSTextFieldCell, @unchecked Sendable {}

open class NSTableHeaderView: NSView, @unchecked Sendable {
    open weak var tableView: NSTableView?
    open var draggedColumn: Int { -1 }
    open var draggedDistance: CGFloat { 0 }
    open var resizedColumn: Int { resizing?.column ?? -1 }
    var scrollOffset: CGFloat = 0 { didSet { needsDisplay = true } }
    private var resizing: (column: Int, start: CGFloat, width: CGFloat)?
    private var pressed: Int?
    open override var isFlipped: Bool { true }
    public override init(frame: NSRect) { super.init(frame: NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height > 0 ? frame.height : 28)) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
    open func headerRect(ofColumn c: Int) -> NSRect {
        guard let t = tableView else { return .zero }
        let r = t.rect(ofColumn: c)
        return NSRect(x: r.minX - scrollOffset, y: 0, width: r.width, height: bounds.height)
    }
    open func column(at p: NSPoint) -> Int { tableView?.column(at: NSPoint(x: p.x + scrollOffset, y: 0)) ?? -1 }
    open override func draw(_ dirtyRect: NSRect) {
        guard let t = tableView else { return }
        NSColor.windowBackgroundColor.setFill(); NSRectFill(bounds)
        let sorted = t.sortDescriptors.first
        for (i, c) in t.tableColumns.enumerated() where !c.isHidden {
            let r = headerRect(ofColumn: i)
            guard r.maxX > 0, r.minX < bounds.maxX else { continue }
            if pressed == i { NSColor.labelColor.withAlphaComponent(0.06).setFill(); NSRectFill(r) }
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
            let size = (c.title as NSString).size(withAttributes: attrs)
            let align = c.headerCell.alignment
            let x = align == .center ? r.midX - size.width / 2 : align == .right ? r.maxX - 8 - size.width : r.minX + 6
            (c.title as NSString).draw(at: NSPoint(x: x, y: r.midY - size.height / 2), withAttributes: attrs)
            if let sorted, let key = sorted.sortKey, key == c.sortDescriptorPrototype?.sortKey {
                Drawing.symbol(sorted.ascending ? .chevronUp : .chevronDown, in: NSRect(x: r.maxX - 18, y: r.midY - 5, width: 10, height: 10), color: .secondaryLabelColor)
            }
            NSColor.separatorColor.setFill()
            NSRectFill(NSRect(x: r.maxX - 1, y: r.minY + 6, width: 1, height: r.height - 12))
        }
        NSColor.separatorColor.setFill()
        NSRectFill(NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1))
    }
    private func edge(at p: NSPoint) -> Int? {
        guard let t = tableView else { return nil }
        for (i, c) in t.tableColumns.enumerated() where !c.isHidden && c.resizingMask.contains(.userResizingMask) && t.allowsColumnResizing {
            if abs(headerRect(ofColumn: i).maxX - p.x) < 4 { return i }
        }
        return nil
    }
    open override func resetCursorRects() {
        guard let t = tableView else { return }
        for (i, c) in t.tableColumns.enumerated() where !c.isHidden && t.allowsColumnResizing {
            addCursorRect(NSRect(x: headerRect(ofColumn: i).maxX - 3, y: 0, width: 6, height: bounds.height), cursor: .resizeLeftRight)
        }
    }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = edge(at: p), let t = tableView { resizing = (i, p.x, t.tableColumns[i].width); return }
        pressed = column(at: p)
        needsDisplay = true
    }
    open override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let r = resizing, let t = tableView {
            t.tableColumns[r.column].width = r.width + p.x - r.start
            t.postColumnResized(r.column)
        }
    }
    open override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; resizing = nil; needsDisplay = true }
        guard resizing == nil, let t = tableView, let i = pressed, i >= 0, i == column(at: convert(event.locationInWindow, from: nil)) else { return }
        t.headerClicked(i)
    }
    open override func rightMouseDown(with event: NSEvent) {
        if let m = menu ?? tableView?.headerMenuStore { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }
}
extension NSTableView { var headerMenuStore: NSMenu? { headerView?.menu } }

open class NSTableCornerView: NSView, @unchecked Sendable {}

// MARK: Rows and cells

open class NSTableRowView: NSView, @unchecked Sendable {
    public enum Style: Int, Sendable { case automatic, fullWidth, inset, sourceList, plain }
    open var isSelected = false { didSet { if oldValue != isSelected { needsDisplay = true; updateCells() } } }
    open var isEmphasized = true { didSet { needsDisplay = true; updateCells() } }
    open var isGroupRowStyle = false
    open var isFloating = false
    open var isTargetForDropOperation = false { didSet { needsDisplay = true } }
    open var isNextRowSelected = false
    open var isPreviousRowSelected = false
    open var selectionHighlightStyle = NSTableView.SelectionHighlightStyle.regular
    open var draggingDestinationFeedbackStyle = NSTableView.DraggingDestinationFeedbackStyle.regular
    open var indentationForDropOperation: CGFloat = 0
    open var backgroundColor = NSColor.clear { didSet { needsDisplay = true } }
    open var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected && isEmphasized ? .emphasized : .normal }
    open var numberOfColumns: Int { subviews.count }
    var row = -1
    weak var table: NSTableView?
    var cells: [Int: NSView] = [:]
    open override var isFlipped: Bool { true }
    open func view(atColumn c: Int) -> Any? { cells[c] }
    private func updateCells() {
        for v in cells.values { (v as? NSTableCellView)?.backgroundStyle = interiorBackgroundStyle }
    }
    var selectionRect: NSRect {
        let inset = table?.style == .inset || table?.style == .sourceList || table?.style == .automatic
        return inset ? bounds.insetBy(dx: 10, dy: 0) : bounds
    }
    open func drawBackground(in dirtyRect: NSRect) {
        if backgroundColor.alphaComponent > 0 { backgroundColor.setFill(); NSRectFill(bounds) }
    }
    open func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        let r = selectionRect
        let round = selectionRect != bounds
        let top = round && !isPreviousRowSelected, bottom = round && !isNextRowSelected
        if top || bottom {
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            path.fill()
            if !top { NSRectFill(NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)) }
            if !bottom { NSRectFill(NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)) }
        } else { NSRectFill(r) }
    }
    open func drawSeparator(in dirtyRect: NSRect) {}
    open func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.setStroke()
        let p = NSBezierPath(roundedRect: selectionRect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6); p.lineWidth = 2; p.stroke()
    }
    open override func draw(_ dirtyRect: NSRect) {
        drawBackground(in: dirtyRect)
        if isSelected { drawSelection(in: dirtyRect) }
        if isTargetForDropOperation { drawDraggingDestinationFeedback(in: dirtyRect) }
        drawSeparator(in: dirtyRect)
    }
    // Clicks on the row and its plain views go to the table.
    open override func mouseDown(with event: NSEvent) { table?.mouseDown(with: event) }
    open override func mouseDragged(with event: NSEvent) { table?.mouseDragged(with: event) }
    open override func mouseUp(with event: NSEvent) { table?.mouseUp(with: event) }
    open override func rightMouseDown(with event: NSEvent) { table?.rightMouseDown(with: event) }
}

extension NSView {
    public enum BackgroundStyle: Int, Sendable { case normal, emphasized, raised, lowered
        public static let light = BackgroundStyle.normal, dark = BackgroundStyle.emphasized }
}

open class NSTableCellView: NSView, @unchecked Sendable {
    open var objectValue: Any? { didSet { if let s = objectValue as? String, textField?.stringValue != s, rowSizeStyleSetsText { textField?.stringValue = s } } }
    private var rowSizeStyleSetsText: Bool { bindsText }
    /// Plain cells made by the table show their object value as text.
    var bindsText = false
    open var textField: NSTextField?
    open var imageView: NSImageView?
    open var backgroundStyle = NSView.BackgroundStyle.normal {
        didSet {
            guard oldValue != backgroundStyle else { return }
            for case let f as NSTextField in subviews where f.textColor == nil || f.textColor == NSColor.labelColor || f.textColor == NSColor.alternateSelectedControlTextColor || f.textColor == NSColor.secondaryLabelColor || (savedColors[ObjectIdentifier(f)].map { $0 === f.textColor } ?? false) {
                if backgroundStyle == .emphasized { savedColors[ObjectIdentifier(f)] = f.textColor; f.textColor = .alternateSelectedControlTextColor }
                else { f.textColor = savedColors.removeValue(forKey: ObjectIdentifier(f)) ?? nil }
            }
            for case let i as NSImageView in subviews { i.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : nil }
        }
    }
    private var savedColors: [ObjectIdentifier: NSColor?] = [:]
    open var rowSizeStyle = NSTableView.RowSizeStyle.default
    open var draggingImageComponents: [Any] { [] }
    open override var isFlipped: Bool { true }
    open override func mouseDown(with event: NSEvent) { (superview as? NSTableRowView)?.mouseDown(with: event) ?? super.mouseDown(with: event) }
    open override func mouseDragged(with event: NSEvent) { (superview as? NSTableRowView)?.mouseDragged(with: event) ?? super.mouseDragged(with: event) }
    open override func mouseUp(with event: NSEvent) { (superview as? NSTableRowView)?.mouseUp(with: event) ?? super.mouseUp(with: event) }
    open override func rightMouseDown(with event: NSEvent) { (superview as? NSTableRowView)?.rightMouseDown(with: event) ?? super.rightMouseDown(with: event) }
}

// MARK: Data source and delegate

public protocol NSTableViewDataSource: AnyObject {
    func numberOfRows(in tableView: NSTableView) -> Int
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any?
    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int)
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor])
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting?
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt p: NSPoint, forRowIndexes rows: IndexSet)
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation)
    func tableView(_ tableView: NSTableView, writeRowsWith rows: IndexSet, to pasteboard: NSPasteboard) -> Bool
}
extension NSTableViewDataSource {
    public func numberOfRows(in tableView: NSTableView) -> Int { 0 }
    public func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? { NSTableView.notImplemented = true; return nil }
    public func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {}
    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {}
    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { nil }
    public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation { [] }
    public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool { false }
    public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt p: NSPoint, forRowIndexes rows: IndexSet) {}
    public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {}
    public func tableView(_ tableView: NSTableView, writeRowsWith rows: IndexSet, to pasteboard: NSPasteboard) -> Bool { false }
}

public protocol NSTableViewDelegate: AnyObject {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView?
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int)
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int)
    func tableView(_ tableView: NSTableView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, row: Int)
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool
    func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet
    func selectionShouldChange(in tableView: NSTableView) -> Bool
    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool
    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn)
    func tableView(_ tableView: NSTableView, shouldReorderColumn c: Int, toColumn n: Int) -> Bool
    func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn c: Int) -> CGFloat
    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String?
    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction]
    func tableViewSelectionDidChange(_ n: Notification)
    func tableViewSelectionIsChanging(_ n: Notification)
    func tableViewColumnDidResize(_ n: Notification)
    func tableViewColumnDidMove(_ n: Notification)
    func tableView(_ tableView: NSTableView, toolTipFor cell: NSCell, rect: NSRectPointer, tableColumn: NSTableColumn?, row: Int, mouseLocation: NSPoint) -> String
}
extension NSTableViewDelegate {
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { NSTableView.notImplemented = true; return nil }
    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { nil }
    public func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {}
    public func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {}
    public func tableView(_ tableView: NSTableView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, row: Int) {}
    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { NSTableView.notImplemented = true; return tableView.rowHeight }
    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { false }
    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { true }
    public func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet { proposed }
    public func selectionShouldChange(in tableView: NSTableView) -> Bool { true }
    public func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { true }
    public func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {}
    public func tableView(_ tableView: NSTableView, shouldReorderColumn c: Int, toColumn n: Int) -> Bool { true }
    public func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn c: Int) -> CGFloat { tableView.tableColumns[c].width }
    public func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? { nil }
    public func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] { [] }
    public func tableViewSelectionDidChange(_ n: Notification) {}
    public func tableViewSelectionIsChanging(_ n: Notification) {}
    public func tableViewColumnDidResize(_ n: Notification) {}
    public func tableViewColumnDidMove(_ n: Notification) {}
    public func tableView(_ tableView: NSTableView, toolTipFor cell: NSCell, rect: NSRectPointer, tableColumn: NSTableColumn?, row: Int, mouseLocation: NSPoint) -> String { "" }
}

open class NSTableViewRowAction: NSObject, @unchecked Sendable {
    public enum Style: Int, Sendable { case regular, destructive }
    open var title: String
    open var style: Style
    open var backgroundColor: NSColor!
    let handler: (NSTableViewRowAction, Int) -> Void
    public init(style: Style, title: String, handler: @escaping (NSTableViewRowAction, Int) -> Void) { (self.style, self.title, self.handler) = (style, title, handler) }
}

// MARK: The table

/// A table that makes views only for the rows that can be seen, as AppKit's view-based tables do.
open class NSTableView: NSControl, NSUserInterfaceValidations, @unchecked Sendable {
    public enum SelectionHighlightStyle: Int, Sendable { case none = -1, regular = 0, sourceList = 1 }
    public enum DraggingDestinationFeedbackStyle: Int, Sendable { case none = -1, regular, sourceList, gap }
    public enum DropOperation: UInt, Sendable { case on, above }
    public enum RowSizeStyle: Int, Sendable { case `default` = -1, custom, small, medium, large }
    public enum Style: Int, Sendable { case automatic, fullWidth, inset, sourceList, plain }
    public enum ColumnAutoresizingStyle: UInt, Sendable { case noColumnAutoresizing, uniformColumnAutoresizingStyle, sequentialColumnAutoresizingStyle, reverseSequentialColumnAutoresizingStyle, lastColumnOnlyAutoresizingStyle, firstColumnOnlyAutoresizingStyle }
    public enum RowActionEdge: Int, Sendable { case leading, trailing }
    public struct GridLineStyle: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let solidVerticalGridLineMask = GridLineStyle(rawValue: 1), solidHorizontalGridLineMask = GridLineStyle(rawValue: 2), dashedHorizontalGridLineMask = GridLineStyle(rawValue: 8) }
    public struct AnimationOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let effectFade = AnimationOptions(rawValue: 1), effectGap = AnimationOptions(rawValue: 2), slideUp = AnimationOptions(rawValue: 0x10), slideDown = AnimationOptions(rawValue: 0x20), slideLeft = AnimationOptions(rawValue: 0x30), slideRight = AnimationOptions(rawValue: 0x40) }
    public static let selectionDidChangeNotification = Notification.Name("NSTableViewSelectionDidChangeNotification")
    public static let selectionIsChangingNotification = Notification.Name("NSTableViewSelectionIsChangingNotification")
    public static let columnDidResizeNotification = Notification.Name("NSTableViewColumnDidResizeNotification")
    public static let columnDidMoveNotification = Notification.Name("NSTableViewColumnDidMoveNotification")
    public static let rowViewKey = "NSTableRowViewKey"
    /// Set by the protocols' default methods: the delegate does not have the method asked for.
    nonisolated(unsafe) static var notImplemented = false

    /// Any object: the Mac's outline views take their own kind of data source here too.
    open weak var dataSource: AnyObject? {
        get { dataSourceStore }
        set { dataSourceStore = newValue; tableSource = newValue as? NSTableViewDataSource; needsReload = true; needsLayout = true }
    }
    open weak var delegate: AnyObject? {
        get { delegateStore }
        set { delegateStore = newValue; tableDelegate = newValue as? NSTableViewDelegate; needsReload = true; needsLayout = true }
    }
    private weak var dataSourceStore: AnyObject?
    private weak var delegateStore: AnyObject?
    weak var tableSource: NSTableViewDataSource?
    weak var tableDelegate: NSTableViewDelegate?
    public private(set) var tableColumns: [NSTableColumn] = []
    open var headerView: NSTableHeaderView? = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: 28)) { didSet { oldValue?.removeFromSuperview(); headerView?.tableView = self; (enclosingScrollView)?.tile() } }
    open var cornerView: NSView?
    open var rowHeight: CGFloat = 24 { didSet { needsReload = true; needsLayout = true } }
    open var usesAutomaticRowHeights = false
    open var rowSizeStyle = RowSizeStyle.default
    open var effectiveRowSizeStyle: RowSizeStyle { rowSizeStyle == .default ? .medium : rowSizeStyle }
    open var intercellSpacing = NSSize(width: 3, height: 0) { didSet { needsLayout = true } }
    open var style = Style.automatic { didSet { needsDisplay = true } }
    open var effectiveStyle: Style { style == .automatic ? (enclosingScrollView?.documentView === self ? .inset : .fullWidth) : style }
    open var selectionHighlightStyle = SelectionHighlightStyle.regular
    open var draggingDestinationFeedbackStyle = DraggingDestinationFeedbackStyle.regular
    open var usesAlternatingRowBackgroundColors = false { didSet { needsDisplay = true } }
    open var gridStyleMask: GridLineStyle = [] { didSet { needsDisplay = true } }
    open var gridColor = NSColor.gridColor
    open var backgroundColor = NSColor.controlBackgroundColor { didSet { needsDisplay = true } }
    open var allowsMultipleSelection = false
    open var allowsEmptySelection = true
    open var allowsColumnSelection = false
    open var allowsColumnResizing = true
    open var allowsColumnReordering = true
    open var allowsTypeSelect = true
    open var allowsExpansionToolTips_ = false
    open var columnAutoresizingStyle = ColumnAutoresizingStyle.uniformColumnAutoresizingStyle { didSet { needsLayout = true } }
    open var floatsGroupRows = true
    open var usesStaticContents = false
    open var verticalMotionCanBeginDrag = true
    open var doubleAction: Selector?
    open var sortDescriptors: [NSSortDescriptor] = [] {
        didSet {
            headerView?.needsDisplay = true
            let old = oldValue
            if !(old.map(\.sortKey) == sortDescriptors.map(\.sortKey) && old.map(\.ascending) == sortDescriptors.map(\.ascending)) { tableSource?.tableView(self, sortDescriptorsDidChange: old) }
        }
    }
    open var highlightedTableColumn: NSTableColumn?
    open var autosaveName: String?
    open var autosaveTableColumns = false
    open var userInterfaceLayoutDirection_ = NSUserInterfaceLayoutDirection.leftToRight
    open var hiddenRowIndexes: IndexSet { [] }
    public private(set) var selectedRowIndexes = IndexSet()
    public private(set) var selectedColumnIndexes = IndexSet()
    public private(set) var clickedRow = -1
    public private(set) var clickedColumn = -1
    public private(set) var editedRow = -1
    public private(set) var editedColumn = -1
    open var selectedRow: Int { selectedRowIndexes.last ?? -1 }
    open var selectedColumn: Int { selectedColumnIndexes.last ?? -1 }
    open var numberOfSelectedRows: Int { selectedRowIndexes.count }
    open var numberOfColumns: Int { tableColumns.count }
    open var numberOfRows: Int { if needsReload { reloadCounts() }; return rowCount }
    open override var isFlipped: Bool { true }
    open override var acceptsFirstResponder: Bool { true }
    override var kitFocusTarget: View { host }

    private var rowCount = 0
    /// The top of each row, and one past the last row.
    private var rowTops: [CGFloat] = [0]
    private var needsReload = true
    private var rowViews: [Int: NSTableRowView] = [:]
    private var reusable: [String: [NSView]] = [:]
    private var registeredNibs: [String: NSNib] = [:]
    private var registeredClasses: [String: AnyClass] = [:]
    private var anchorRow = -1
    private var dragStart: (row: Int, point: NSPoint, modifiers: NSEvent.ModifierFlags)?
    private var typed = "", typedAt = Date.distantPast
    private var updates = 0

    public override init(frame: NSRect) { super.init(frame: frame); headerView?.tableView = self }
    public required init?(coder: NSCoder) { super.init(coder: coder); headerView?.tableView = self }

    // MARK: Columns

    open func addTableColumn(_ c: NSTableColumn) { c.tableView = self; tableColumns.append(c); columnsChanged() }
    open func removeTableColumn(_ c: NSTableColumn) { tableColumns.removeAll { $0 === c }; columnsChanged() }
    open func moveColumn(_ from: Int, toColumn to: Int) {
        let c = tableColumns.remove(at: from); tableColumns.insert(c, at: to); columnsChanged()
        NotificationCenter.default.post(name: NSTableView.columnDidMoveNotification, object: self, userInfo: ["NSOldColumn": from, "NSNewColumn": to])
    }
    open func column(withIdentifier id: NSUserInterfaceItemIdentifier) -> Int { tableColumns.firstIndex { $0.identifier == id } ?? -1 }
    open func tableColumn(withIdentifier id: NSUserInterfaceItemIdentifier) -> NSTableColumn? { tableColumns.first { $0.identifier == id } }
    open func sizeLastColumnToFit() { fitColumns() }
    open override func sizeToFit() { fitColumns() }
    open func setIndicatorImage(_ image: NSImage?, in c: NSTableColumn) {}
    open func indicatorImage(in c: NSTableColumn) -> NSImage? { nil }
    func columnsChanged() {
        for r in rowViews.values { removeRowView(r) }
        rowViews = [:]
        needsLayout = true
        headerView?.needsDisplay = true
        headerView?.resetCursorRects()
    }
    func postColumnResized(_ c: Int) {
        let n = Notification(name: NSTableView.columnDidResizeNotification, object: self, userInfo: ["NSTableColumn": tableColumns[c]])
        tableDelegate?.tableViewColumnDidResize(n)
        NotificationCenter.default.post(n)
    }
    func headerClicked(_ i: Int) {
        let c = tableColumns[i]
        tableDelegate?.tableView(self, didClick: c)
        guard let proto = c.sortDescriptorPrototype, let key = proto.sortKey else { return }
        if let first = sortDescriptors.first, first.sortKey == key {
            sortDescriptors = [first.reversedByKey] + sortDescriptors.dropFirst()
        } else {
            sortDescriptors = [NSSortDescriptor(key: key, ascending: proto.ascending)] + sortDescriptors.filter { $0.sortKey != key }
        }
    }
    private var visibleColumns: [Int] { tableColumns.indices.filter { !tableColumns[$0].isHidden } }
    /// Grows a column so the columns fill the width that can be seen.
    private func fitColumns() {
        let available = (superview as? NSClipView)?.bounds.width ?? frame.width
        let cols = visibleColumns
        guard !cols.isEmpty, columnAutoresizingStyle != .noColumnAutoresizing else { return }
        let total = cols.reduce(0) { $0 + tableColumns[$1].width + intercellSpacing.width }
        let extra = available - total
        guard abs(extra) > 0.5 else { return }
        let target: [Int]
        switch columnAutoresizingStyle {
        case .firstColumnOnlyAutoresizingStyle: target = [cols.first!]
        case .lastColumnOnlyAutoresizingStyle, .sequentialColumnAutoresizingStyle: target = [cols.last!]
        case .reverseSequentialColumnAutoresizingStyle: target = [cols.first!]
        default: target = cols.filter { tableColumns[$0].resizingMask.contains(.autoresizingMask) }
        }
        guard !target.isEmpty else { return }
        if extra < 0, columnAutoresizingStyle == .uniformColumnAutoresizingStyle, cols.count > 1 { return }
        for i in target { tableColumns[i].width = tableColumns[i].width + extra / CGFloat(target.count) }
    }

    // MARK: Geometry

    open func rect(ofColumn c: Int) -> NSRect {
        guard tableColumns.indices.contains(c), !tableColumns[c].isHidden else { return .zero }
        var x: CGFloat = 0
        for i in 0..<c where !tableColumns[i].isHidden { x += tableColumns[i].width + intercellSpacing.width }
        return NSRect(x: x, y: 0, width: tableColumns[c].width + intercellSpacing.width, height: bounds.height)
    }
    open func rect(ofRow r: Int) -> NSRect {
        guard r >= 0, r < numberOfRows else { return .zero }
        return NSRect(x: 0, y: rowTops[r], width: max(bounds.width, contentWidth), height: rowTops[r + 1] - rowTops[r])
    }
    open func frameOfCell(atColumn c: Int, row r: Int) -> NSRect {
        let col = rect(ofColumn: c), row = rect(ofRow: r)
        return NSRect(x: col.minX + intercellSpacing.width / 2, y: row.minY, width: col.width - intercellSpacing.width, height: row.height)
    }
    open func row(at p: NSPoint) -> Int {
        _ = numberOfRows
        guard p.y >= 0, p.y < rowTops.last! else { return -1 }
        var lo = 0, hi = rowCount - 1
        while lo < hi { let mid = (lo + hi + 1) / 2; if rowTops[mid] <= p.y { lo = mid } else { hi = mid - 1 } }
        return lo
    }
    open func column(at p: NSPoint) -> Int {
        for c in visibleColumns { let r = rect(ofColumn: c); if p.x >= r.minX && p.x < r.maxX { return c } }
        return -1
    }
    open func rows(in r: NSRect) -> NSRange {
        let a = max(0, row(at: NSPoint(x: 0, y: max(0, r.minY)))), b = row(at: NSPoint(x: 0, y: min(r.maxY, (rowTops.last ?? 0) - 0.01)))
        guard rowCount > 0, b >= a else { return NSRange(location: 0, length: 0) }
        return NSRange(location: a, length: b - a + 1)
    }
    open func columnIndexes(in r: NSRect) -> IndexSet { IndexSet(visibleColumns.filter { rect(ofColumn: $0).intersects(r) }) }
    private var contentWidth: CGFloat { visibleColumns.reduce(0) { $0 + tableColumns[$1].width + intercellSpacing.width } }

    // MARK: Data

    open func reloadData() {
        if let sel = editedRow >= 0 ? editedRow : nil { _ = sel }
        for r in rowViews.values { removeRowView(r) }
        rowViews = [:]
        needsReload = true
        needsLayout = true
        let count = numberOfRows
        let kept = selectedRowIndexes.filteredIndexSet { $0 < count }
        if kept != selectedRowIndexes { selectedRowIndexes = kept; postSelectionChanged() }
    }
    open func reloadData(forRowIndexes rows: IndexSet, columnIndexes: IndexSet) {
        for r in rows { if let v = rowViews.removeValue(forKey: r) { removeRowView(v) } }
        if usesAutomaticRowHeights || rowHeightsVary { needsReload = true }
        needsLayout = true
    }
    open func noteNumberOfRowsChanged() { needsReload = true; needsLayout = true }
    open func noteHeightOfRows(withIndexesChanged rows: IndexSet) { needsReload = true; for r in rowViews.values { removeRowView(r) }; rowViews = [:]; needsLayout = true }
    open func beginUpdates() { updates += 1 }
    open func endUpdates() { updates -= 1; if updates == 0 { reloadPreservingViews() } }
    open func insertRows(at rows: IndexSet, withAnimation: AnimationOptions = []) {
        selectedRowIndexes = shifted(selectedRowIndexes, inserting: rows)
        reloadPreservingViews()
    }
    open func removeRows(at rows: IndexSet, withAnimation: AnimationOptions = []) {
        let before = selectedRowIndexes
        selectedRowIndexes = shifted(selectedRowIndexes, removing: rows)
        reloadPreservingViews()
        if before.count != selectedRowIndexes.count { postSelectionChanged() }
    }
    open func moveRow(at old: Int, to new: Int) {
        let wasSelected = selectedRowIndexes.contains(old)
        var s = shifted(selectedRowIndexes, removing: [old])
        s = shifted(s, inserting: [new])
        if wasSelected { s.insert(new) }
        selectedRowIndexes = s
        reloadPreservingViews()
    }
    private func shifted(_ s: IndexSet, inserting rows: IndexSet) -> IndexSet {
        var out = IndexSet()
        for i in s { out.insert(i + rows.count(in: 0...i)) }
        return out
    }
    private func shifted(_ s: IndexSet, removing rows: IndexSet) -> IndexSet {
        var out = IndexSet()
        for i in s where !rows.contains(i) { out.insert(i - rows.count(in: 0..<i)) }
        return out
    }
    private func reloadPreservingViews() {
        guard updates == 0 else { return }
        for r in rowViews.values { removeRowView(r) }
        rowViews = [:]
        needsReload = true
        needsLayout = true
    }
    private var rowHeightsVary = false
    private func reloadCounts() {
        needsReload = false
        rowCount = max(0, tableSource?.numberOfRows(in: self) ?? 0)
        var tops = [CGFloat](); tops.reserveCapacity(rowCount + 1)
        var y: CGFloat = 0
        NSTableView.notImplemented = false
        let custom = tableDelegate.map { d -> Bool in _ = rowCount > 0 ? d.tableView(self, heightOfRow: 0) : 0; return !NSTableView.notImplemented } ?? false
        NSTableView.notImplemented = false
        rowHeightsVary = custom || usesAutomaticRowHeights
        for r in 0..<rowCount {
            tops.append(y)
            var h = rowHeight
            if custom, let d = tableDelegate { h = d.tableView(self, heightOfRow: r) }
            else if usesAutomaticRowHeights { h = automaticHeight(r) }
            y += max(1, h) + intercellSpacing.height
        }
        tops.append(y)
        rowTops = tops
    }
    private func automaticHeight(_ r: Int) -> CGFloat {
        var h = rowHeight
        for c in visibleColumns {
            guard let v = makeCell(column: c, row: r) else { continue }
            v.frame.size.width = tableColumns[c].width
            h = max(h, v.fittingSize.height)
            recycle(v)
        }
        return h
    }

    // MARK: Views

    open func register(_ nib: NSNib?, forIdentifier id: NSUserInterfaceItemIdentifier) { registeredNibs[id.rawValue] = nib }
    open func register(_ cls: AnyClass?, forIdentifier id: NSUserInterfaceItemIdentifier) { registeredClasses[id.rawValue] = cls }
    open var registeredNibsByIdentifier: [NSUserInterfaceItemIdentifier: NSNib]? { Dictionary(uniqueKeysWithValues: registeredNibs.map { (NSUserInterfaceItemIdentifier($0.key), $0.value) }) }
    /// A view made for this identifier before, no longer shown, or one made from what was registered.
    open func makeView(withIdentifier id: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        if var pool = reusable[id.rawValue], let v = pool.popLast() { reusable[id.rawValue] = pool; return v }
        if let nib = registeredNibs[id.rawValue] ?? NSNib.cellTemplates[ObjectIdentifier(self)]?[id.rawValue] {
            var objects: NSArray?
            if nib.instantiate(withOwner: owner, topLevelObjects: &objects), let v = (objects as? [Any])?.compactMap({ $0 as? NSView }).first {
                v.identifier = id
                return v
            }
        }
        if let cls = registeredClasses[id.rawValue], let v = ObjCRuntime.classes[ObjCRuntime.name(of: cls)]?.make(nil) as? NSView { v.identifier = id; return v }
        return nil
    }
    private func recycle(_ v: NSView) {
        v.removeFromSuperview()
        guard let id = v.identifier?.rawValue, !id.isEmpty else { return }
        reusable[id, default: []].append(v)
    }
    /// The view for a cell: the delegate's, or a plain text cell from the data source.
    private func makeCell(column c: Int, row r: Int) -> NSView? {
        let col = tableColumns[c]
        NSTableView.notImplemented = false
        let view = tableDelegate?.tableView(self, viewFor: col, row: r)
        let viewBased = tableDelegate != nil && !NSTableView.notImplemented
        NSTableView.notImplemented = false
        let value = tableSource?.tableView(self, objectValueFor: col, row: r)
        if let view {
            if let cell = view as? NSTableCellView, value != nil { cell.objectValue = value }
            return view
        }
        guard !viewBased || value != nil else { return nil }
        // A table made for cells: one text field for the value.
        let id = NSUserInterfaceItemIdentifier("NSTableViewCellBasedCell")
        let cell = (makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? {
            let v = NSTableCellView(frame: .zero)
            v.identifier = id
            let f = NSTextField(labelWithString: "")
            f.lineBreakMode = .byTruncatingTail
            v.addSubview(f)
            v.textField = f
            return v
        }()
        cell.bindsText = true
        if let image = value as? NSImage { cell.textField?.stringValue = ""; cell.imageView = cell.imageView ?? { let i = NSImageView(frame: .zero); cell.addSubview(i); return i }(); cell.imageView?.image = image }
        else {
            let text: String
            if let fmt = (col.dataCell as? NSCell)?.formatter, let value { text = fmt.string(for: value) ?? "" }
            else if let s = value as? String { text = s }
            else if let a = value as? NSAttributedString { text = a.string; cell.textField?.attributedStringValue = a }
            else { text = value.map { "\($0)" } ?? "" }
            cell.textField?.stringValue = text
            cell.textField?.alignment = (col.dataCell as? NSCell)?.alignment ?? .natural
            cell.textField?.font = (col.dataCell as? NSCell)?.font
            cell.textField?.isEditable = false
        }
        tableDelegate?.tableView(self, willDisplayCell: col.dataCell, for: col, row: r)
        return cell
    }
    open func view(atColumn c: Int, row r: Int, makeIfNecessary: Bool) -> NSView? {
        if let v = rowViews[r]?.cells[c] { return v }
        guard makeIfNecessary, r >= 0, r < numberOfRows else { return nil }
        return makeRowView(r).cells[c]
    }
    open func rowView(atRow r: Int, makeIfNecessary: Bool) -> NSTableRowView? {
        if let v = rowViews[r] { return v }
        guard makeIfNecessary, r >= 0, r < numberOfRows else { return nil }
        return makeRowView(r)
    }
    open func enumerateAvailableRowViews(_ body: (NSTableRowView, Int) -> Void) { for (r, v) in rowViews.sorted(by: { $0.key < $1.key }) { body(v, r) } }
    open func row(for view: NSView) -> Int {
        var v: NSView? = view
        while let cur = v, cur !== self { if let rv = cur as? NSTableRowView, rv.table === self { return rv.row }; v = cur.superview }
        return -1
    }
    open func column(for view: NSView) -> Int {
        var v: NSView? = view
        while let cur = v, cur !== self {
            if let rv = cur.superview as? NSTableRowView, rv.table === self { return rv.cells.first { $0.value === cur }?.key ?? -1 }
            v = cur.superview
        }
        return -1
    }
    @discardableResult private func makeRowView(_ r: Int) -> NSTableRowView {
        if let v = rowViews[r] { return v }
        let rv = tableDelegate?.tableView(self, rowViewForRow: r) ?? NSTableRowView(frame: .zero)
        rv.row = r
        rv.table = self
        rv.isGroupRowStyle = tableDelegate?.tableView(self, isGroupRow: r) ?? false
        rv.selectionHighlightStyle = selectionHighlightStyle
        rv.frame = rect(ofRow: r)
        if usesAlternatingRowBackgroundColors { rv.backgroundColor = r % 2 == 0 ? .controlBackgroundColor : NSColor.labelColor.withAlphaComponent(0.04) }
        for c in visibleColumns {
            guard let cell = makeCell(column: c, row: r) else { continue }
            var f = frameOfCell(atColumn: c, row: r)
            f.origin.y = 0
            if rv.isGroupRowStyle, c == visibleColumns.first { f = NSRect(x: 0, y: 0, width: rv.frame.width, height: rv.frame.height) }
            placeCell(cell, in: f, row: r, column: c)
            rv.addSubview(cell)
            rv.cells[c] = cell
            if rv.isGroupRowStyle { break }
        }
        rowViews[r] = rv
        addSubview(rv)
        updateSelectionLook(rv)
        tableDelegate?.tableView(self, didAdd: rv, forRow: r)
        return rv
    }
    /// Where a cell goes in its row; outline views indent the first column.
    func placeCell(_ cell: NSView, in f: NSRect, row: Int, column: Int) {
        cell.frame = f
        layoutPlainCell(cell)
    }
    func layoutPlainCell(_ cell: NSView) {
        guard let c = cell as? NSTableCellView, c.bindsText || (c.constraints.isEmpty && c.subviews.allSatisfy { $0.translatesAutoresizingMaskIntoConstraints && $0.frame == .zero }) else { return }
        let b = c.bounds
        var x: CGFloat = 2
        if let i = c.imageView, i.image != nil { i.frame = NSRect(x: x, y: (b.height - 16) / 2, width: 16, height: 16); x += 20 }
        if let t = c.textField { let h = t.intrinsicContentSize.height; t.frame = NSRect(x: x, y: (b.height - h) / 2, width: max(0, b.width - x - 2), height: h) }
    }
    private func removeRowView(_ rv: NSTableRowView) {
        tableDelegate?.tableView(self, didRemove: rv, forRow: rv.row)
        for v in rv.cells.values where !(v.window?.firstResponder.map { ($0 as? NSView)?.isDescendant(of: v) ?? false } ?? false) { recycle(v) }
        rv.cells = [:]
        rv.removeFromSuperview()
    }
    /// Makes the rows that came into view and lets go of the ones that left it.
    func visibleChanged() { tile() }
    private func tile() {
        _ = numberOfRows
        let clip = superview as? NSClipView
        let width = max(contentWidth, clip?.bounds.width ?? frame.width)
        let height = max(rowTops.last ?? 0, clip?.bounds.height ?? 0)
        if frame.size != NSSize(width: width, height: height), superview != nil { setFrameSize(NSSize(width: width, height: height)) }
        let visible = clip.map { convert($0.bounds, from: $0) } ?? bounds
        let range = rows(in: visible.insetBy(dx: 0, dy: -rowHeight * 4))
        let wanted = Set(range.location..<(range.location + range.length))
        for (r, v) in rowViews where !wanted.contains(r) { removeRowView(v); rowViews[r] = nil }
        for r in wanted.sorted() {
            if let v = rowViews[r] { let f = rect(ofRow: r); if v.frame != f { v.frame = f } }
            else { makeRowView(r) }
        }
    }
    open override func layout() {
        fitColumns()
        tile()
        super.layout()
    }
    open override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); needsLayout = true; enclosingScrollView?.tile() }
    open override func resize(withOldSuperviewSize old: NSSize) { needsLayout = true; layout() }
    open func tile_() { tile() }

    // MARK: Selection

    open func selectRowIndexes(_ rows: IndexSet, byExtendingSelection extend: Bool) {
        var s = extend ? selectedRowIndexes.union(rows) : rows
        if !allowsMultipleSelection, let last = rows.last ?? s.last { s = [last] }
        setSelection(s, notify: true)
    }
    open func deselectRow(_ r: Int) { var s = selectedRowIndexes; s.remove(r); setSelection(s, notify: true) }
    open func deselectAll(_ sender: Any?) { if allowsEmptySelection { setSelection([], notify: true) } }
    open override func selectAll(_ sender: Any?) { if allowsMultipleSelection { setSelection(IndexSet(0..<numberOfRows), notify: true) } }
    open func isRowSelected(_ r: Int) -> Bool { selectedRowIndexes.contains(r) }
    open func selectColumnIndexes(_ cols: IndexSet, byExtendingSelection extend: Bool) { selectedColumnIndexes = extend ? selectedColumnIndexes.union(cols) : cols }
    open func deselectColumn(_ c: Int) { selectedColumnIndexes.remove(c) }
    open func isColumnSelected(_ c: Int) -> Bool { selectedColumnIndexes.contains(c) }
    open func scrollRowToVisible(_ r: Int) { guard r >= 0, r < numberOfRows else { return }; _ = scrollToVisible(rect(ofRow: r)) }
    open func scrollColumnToVisible(_ c: Int) { _ = scrollToVisible(rect(ofColumn: c)) }
    open func editColumn(_ c: Int, row r: Int, with event: NSEvent?, select: Bool) {
        scrollRowToVisible(r)
        guard let cell = view(atColumn: c, row: r, makeIfNecessary: true) as? NSTableCellView, let f = cell.textField, f.isEditable else { return }
        (editedRow, editedColumn) = (r, c)
        _ = window?.makeFirstResponder(f)
        if select { f.selectText(nil) }
    }
    private func setSelection(_ s: IndexSet, notify: Bool) {
        var s = s.filteredIndexSet { $0 >= 0 && $0 < numberOfRows }
        if s.isEmpty, !allowsEmptySelection, let keep = selectedRowIndexes.first { s = [keep] }
        if let d = tableDelegate {
            guard d.selectionShouldChange(in: self) else { return }
            s = s.filteredIndexSet { d.tableView(self, shouldSelectRow: $0) }
            s = d.tableView(self, selectionIndexesForProposedSelection: s)
        }
        guard s != selectedRowIndexes else { return }
        selectedRowIndexes = s
        for v in rowViews.values { updateSelectionLook(v) }
        if notify { postSelectionChanged() }
        NSAccessibility.post(element: self, notification: .selectedRowsChanged)
    }
    private func updateSelectionLook(_ v: NSTableRowView) {
        v.isEmphasized = window?.isKeyWindow != false && window?.firstResponder === self || window?.firstResponder.map { ($0 as? NSView)?.isDescendant(of: self) ?? false } ?? false
        v.isSelected = selectedRowIndexes.contains(v.row)
        v.isPreviousRowSelected = selectedRowIndexes.contains(v.row - 1)
        v.isNextRowSelected = selectedRowIndexes.contains(v.row + 1)
    }
    open override func becomeFirstResponder() -> Bool { for v in rowViews.values { updateSelectionLook(v) }; return true }
    open override func resignFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in guard let self else { return }; for v in self.rowViews.values { self.updateSelectionLook(v) } }; return true }
    func postSelectionChanged() {
        let n = Notification(name: NSTableView.selectionDidChangeNotification, object: self)
        tableDelegate?.tableViewSelectionDidChange(n)
        NotificationCenter.default.post(n)
    }

    // MARK: Mouse and keys

    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let r = row(at: p)
        (clickedRow, clickedColumn) = (r, column(at: p))
        _ = window?.makeFirstResponder(self)
        let mods = event.modifierFlags
        if r < 0 { if allowsEmptySelection && !mods.contains(.command) && !mods.contains(.shift) { setSelection([], notify: true) } }
        else if mods.contains(.command), allowsMultipleSelection {
            var s = selectedRowIndexes
            if s.contains(r) { s.remove(r) } else { s.insert(r) }
            setSelection(s, notify: true); anchorRow = r
        } else if mods.contains(.shift), allowsMultipleSelection, anchorRow >= 0 {
            setSelection(IndexSet(min(anchorRow, r)...max(anchorRow, r)), notify: true)
        } else if !selectedRowIndexes.contains(r) || event.clickCount > 1 || selectedRowIndexes.count == 1 {
            setSelection([r], notify: true); anchorRow = r
        }
        dragStart = (r, p, mods)
        if event.clickCount == 2, r >= 0 {
            if let d = doubleAction { sendAction(d, to: target) }
            else if clickedColumn >= 0, tableColumns[clickedColumn].isEditable, tableDelegate?.tableView(self, shouldEdit: tableColumns[clickedColumn], row: r) ?? false,
                    let f = (view(atColumn: clickedColumn, row: r, makeIfNecessary: false) as? NSTableCellView)?.textField, f.isEditable { editColumn(clickedColumn, row: r, with: event, select: true) }
        } else {
            sendAction(action, to: target)
        }
    }
    open override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, start.row >= 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        if abs(p.y - start.point.y) + abs(p.x - start.point.x) > 4, let writer = tableSource?.tableView(self, pasteboardWriterForRow: start.row) {
            dragStart = nil
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(rect(ofRow: start.row), contents: nil)
            let session = beginDraggingSession(with: [item], event: event, source: self)
            tableSource?.tableView(self, draggingSession: session, willBeginAt: p, forRowIndexes: selectedRowIndexes)
            return
        }
        guard allowsMultipleSelection, !start.modifiers.contains(.command) else { return }
        let r = row(at: p)
        if r >= 0, r != start.row { setSelection(IndexSet(min(start.row, r)...max(start.row, r)), notify: true) }
        _ = autoscroll(with: event)
    }
    open override func mouseUp(with event: NSEvent) {
        if let start = dragStart, start.row >= 0, selectedRowIndexes.count > 1, !start.modifiers.contains(.command), !start.modifiers.contains(.shift), event.clickCount == 1 {
            setSelection([start.row], notify: true)
        }
        dragStart = nil
    }
    open override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        (clickedRow, clickedColumn) = (row(at: p), column(at: p))
        if let m = menu(for: event) {
            rowView(atRow: clickedRow, makeIfNecessary: false)?.isTargetForDropOperation = true
            NSMenu.popUpContextMenu(m, with: event, for: self)
            rowView(atRow: clickedRow, makeIfNecessary: false)?.isTargetForDropOperation = false
        }
        clickedRow = -1
    }
    open override func menu(for event: NSEvent) -> NSMenu? { menu }
    open override func keyDown(with event: NSEvent) {
        let count = numberOfRows
        guard count > 0 else { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift) && allowsMultipleSelection
        func go(_ r: Int) {
            let r = max(0, min(count - 1, r))
            if shift, anchorRow >= 0 { setSelection(IndexSet(min(anchorRow, r)...max(anchorRow, r)), notify: true); lead = r }
            else { setSelection([r], notify: true); anchorRow = r; lead = r }
            scrollRowToVisible(r)
        }
        let current = shift ? lead : selectedRow
        switch event.specialKey {
        case .upArrow?: go(current < 0 ? count - 1 : (event.modifierFlags.contains(.option) ? 0 : current - 1))
        case .downArrow?: go(current < 0 ? 0 : (event.modifierFlags.contains(.option) ? count - 1 : current + 1))
        case .home?: scrollRowToVisible(0)
        case .end?: scrollRowToVisible(count - 1)
        case .pageUp?: go(current - max(1, Int(visibleRect.height / rowHeight) - 1))
        case .pageDown?: go(current + max(1, Int(visibleRect.height / rowHeight) - 1))
        case .carriageReturn?, .enter?:
            if let d = doubleAction, selectedRow >= 0 { clickedRow = selectedRow; sendAction(d, to: target); clickedRow = -1 }
            else if selectedRow >= 0, let c = visibleColumns.first(where: { tableColumns[$0].isEditable }) { editColumn(c, row: selectedRow, with: event, select: true) }
            else { super.keyDown(with: event) }
        default:
            if allowsTypeSelect, let chars = event.characters, !chars.isEmpty, event.modifierFlags.intersection([.command, .control]).isEmpty, chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }), let col = visibleColumns.first {
                typed = Date().timeIntervalSince(typedAt) > 1 ? chars : typed + chars
                typedAt = Date()
                let wanted = typed.lowercased()
                for r in 0..<count {
                    let text = tableDelegate?.tableView(self, typeSelectStringFor: tableColumns[col], row: r)
                        ?? ((view(atColumn: col, row: r, makeIfNecessary: false) as? NSTableCellView)?.textField?.stringValue)
                        ?? tableSource?.tableView(self, objectValueFor: tableColumns[col], row: r).map { "\($0)" }
                    if let text, text.lowercased().hasPrefix(wanted) { go(r); return }
                }
                return
            }
            interpretKeyEvents([event])
        }
    }
    private var lead = -1
    open override func deleteBackward(_ sender: Any?) { NSResponder.unhandled = true }
    open override func cancelOperation(_ sender: Any?) { NSResponder.unhandled = true }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action?.name == "selectAll:" { return allowsMultipleSelection }
        return true
    }

    // MARK: Drawing

    open override func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        NSRectFill(dirtyRect)
        if usesAlternatingRowBackgroundColors {
            let h = rowHeight + intercellSpacing.height
            var y = (rowTops.last ?? 0)
            var i = rowCount
            NSColor.labelColor.withAlphaComponent(0.04).setFill()
            while y < dirtyRect.maxY { if i % 2 == 1 { NSRectFill(NSRect(x: dirtyRect.minX, y: y, width: dirtyRect.width, height: h)) }; y += h; i += 1 }
        }
        if gridStyleMask.contains(.solidVerticalGridLineMask) {
            gridColor.setFill()
            for c in visibleColumns.dropLast() { NSRectFill(NSRect(x: rect(ofColumn: c).maxX - 1, y: dirtyRect.minY, width: 1, height: dirtyRect.height)) }
        }
        if gridStyleMask.contains(.solidHorizontalGridLineMask) {
            gridColor.setFill()
            let r = rows(in: dirtyRect)
            for i in r.location..<(r.location + r.length) { NSRectFill(NSRect(x: dirtyRect.minX, y: rowTops[i + 1] - 1, width: dirtyRect.width, height: 1)) }
        }
    }
    open func drawBackground(inClipRect r: NSRect) {}
    open func drawGrid(inClipRect r: NSRect) {}
    open func highlightSelection(inClipRect r: NSRect) {}
    open func drawRow(_ row: Int, clipRect: NSRect) {}
    open func setDropRow(_ r: Int, dropOperation: DropOperation) { dropRow = r; dropOp = dropOperation; for v in rowViews.values { v.isTargetForDropOperation = dropOperation == .on && v.row == r } }
    private var dropRow = -1, dropOp = DropOperation.on
    open func setDraggingSourceOperationMask(_ mask: NSDragOperation, forLocal: Bool) {}
    open func draggingSession(_ session: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        tableSource?.tableView(self, draggingSession: session, endedAt: p, operation: operation)
    }

    // Drops onto the table go to the data source.
    open override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { draggingUpdated(info) }
    open override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard let ds = tableSource else { return [] }
        let p = convert(info.draggingLocation, from: nil)
        var r = row(at: p)
        var op = DropOperation.on
        if r < 0 { r = numberOfRows; op = .above }
        else { let f = rect(ofRow: r); if p.y < f.minY + f.height / 4 { op = .above } else if p.y > f.maxY - f.height / 4 { r += 1; op = .above } }
        setDropRow(r, dropOperation: op)
        let result = ds.tableView(self, validateDrop: info, proposedRow: dropRow, proposedDropOperation: dropOp)
        if result.isEmpty { setDropRow(-1, dropOperation: .on) }
        return result
    }
    open override func draggingExited(_ info: NSDraggingInfo?) { setDropRow(-1, dropOperation: .on) }
    open override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        defer { setDropRow(-1, dropOperation: .on) }
        guard dropRow >= 0 else { return false }
        return tableSource?.tableView(self, acceptDrop: info, row: dropRow, dropOperation: dropOp) ?? false
    }
}
extension NSTableView: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .move, .generic] }
}

// MARK: Outline views

public protocol NSOutlineViewDataSource: AnyObject {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any?
    func outlineView(_ outlineView: NSOutlineView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, byItem item: Any?)
    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor])
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting?
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool
    func outlineView(_ outlineView: NSOutlineView, persistentObjectForItem item: Any?) -> Any?
    func outlineView(_ outlineView: NSOutlineView, itemForPersistentObject object: Any) -> Any?
}
extension NSOutlineViewDataSource {
    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { 0 }
    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { index }
    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
    public func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? { NSTableView.notImplemented = true; return nil }
    public func outlineView(_ outlineView: NSOutlineView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, byItem item: Any?) {}
    public func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]) {}
    public func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? { nil }
    public func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation { [] }
    public func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool { false }
    public func outlineView(_ outlineView: NSOutlineView, persistentObjectForItem item: Any?) -> Any? { nil }
    public func outlineView(_ outlineView: NSOutlineView, itemForPersistentObject object: Any) -> Any? { nil }
}
public protocol NSOutlineViewDelegate: AnyObject {
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView?
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView?
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, shouldEdit tableColumn: NSTableColumn?, item: Any) -> Bool
    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String?
    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int)
    func outlineView(_ outlineView: NSOutlineView, didRemove rowView: NSTableRowView, forRow row: Int)
    func outlineView(_ outlineView: NSOutlineView, didClick tableColumn: NSTableColumn)
    func selectionShouldChange(in outlineView: NSOutlineView) -> Bool
    func outlineView(_ outlineView: NSOutlineView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet
    func outlineViewSelectionDidChange(_ n: Notification)
    func outlineViewItemWillExpand(_ n: Notification)
    func outlineViewItemDidExpand(_ n: Notification)
    func outlineViewItemWillCollapse(_ n: Notification)
    func outlineViewItemDidCollapse(_ n: Notification)
    func outlineViewColumnDidResize(_ n: Notification)
}
extension NSOutlineViewDelegate {
    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? { NSTableView.notImplemented = true; return nil }
    public func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { nil }
    public func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat { NSTableView.notImplemented = true; return outlineView.rowHeight }
    public func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { false }
    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, shouldEdit tableColumn: NSTableColumn?, item: Any) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? { nil }
    public func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {}
    public func outlineView(_ outlineView: NSOutlineView, didRemove rowView: NSTableRowView, forRow row: Int) {}
    public func outlineView(_ outlineView: NSOutlineView, didClick tableColumn: NSTableColumn) {}
    public func selectionShouldChange(in outlineView: NSOutlineView) -> Bool { true }
    public func outlineView(_ outlineView: NSOutlineView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet { proposed }
    public func outlineViewSelectionDidChange(_ n: Notification) {}
    public func outlineViewItemWillExpand(_ n: Notification) {}
    public func outlineViewItemDidExpand(_ n: Notification) {}
    public func outlineViewItemWillCollapse(_ n: Notification) {}
    public func outlineViewItemDidCollapse(_ n: Notification) {}
    public func outlineViewColumnDidResize(_ n: Notification) {}
}

/// A table of items in a tree: the outline view turns its data source's tree into rows
/// and serves the table as its own data source and delegate.
open class NSOutlineView: NSTableView, @unchecked Sendable {
    public static let itemWillExpandNotification = Notification.Name("NSOutlineViewItemWillExpandNotification")
    public static let itemDidExpandNotification = Notification.Name("NSOutlineViewItemDidExpandNotification")
    public static let itemWillCollapseNotification = Notification.Name("NSOutlineViewItemWillCollapseNotification")
    public static let itemDidCollapseNotification = Notification.Name("NSOutlineViewItemDidCollapseNotification")
    public static let dropOnItemIndex = -1

    private final class Bridge: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        unowned let o: NSOutlineView
        init(_ o: NSOutlineView) { self.o = o }
        func numberOfRows(in tableView: NSTableView) -> Int { o.flatten(); return o.rows.count }
        func tableView(_ t: NSTableView, objectValueFor c: NSTableColumn?, row: Int) -> Any? {
            guard let ds = o.outlineDataSource else { NSTableView.notImplemented = true; return nil }
            return ds.outlineView(o, objectValueFor: c, byItem: o.rows[row].item)
        }
        func tableView(_ t: NSTableView, setObjectValue v: Any?, for c: NSTableColumn?, row: Int) { o.outlineDataSource?.outlineView(o, setObjectValue: v, for: c, byItem: o.rows[row].item) }
        func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) { o.outlineDataSource?.outlineView(o, sortDescriptorsDidChange: old) }
        func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { o.outlineDataSource?.outlineView(o, pasteboardWriterForItem: o.rows[row].item) }
        func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            let (item, index) = o.dropTarget(row: row, op: op)
            return o.outlineDataSource?.outlineView(o, validateDrop: info, proposedItem: item, proposedChildIndex: index) ?? []
        }
        func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
            let (item, index) = o.dropTarget(row: row, op: op)
            return o.outlineDataSource?.outlineView(o, acceptDrop: info, item: item, childIndex: index) ?? false
        }
        func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
            guard let d = o.outlineDelegate else { NSTableView.notImplemented = true; return nil }
            return d.outlineView(o, viewFor: c, item: o.rows[row].item)
        }
        func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { o.outlineDelegate?.outlineView(o, rowViewForItem: o.rows[row].item) }
        func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let d = o.outlineDelegate, row < o.rows.count else { NSTableView.notImplemented = true; return o.rowHeight }
            return d.outlineView(o, heightOfRowByItem: o.rows[row].item)
        }
        func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool { o.outlineDelegate?.outlineView(o, isGroupItem: o.rows[row].item) ?? false }
        func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { o.outlineDelegate?.outlineView(o, shouldSelectItem: o.rows[row].item) ?? true }
        func selectionShouldChange(in t: NSTableView) -> Bool { o.outlineDelegate?.selectionShouldChange(in: o) ?? true }
        func tableView(_ t: NSTableView, selectionIndexesForProposedSelection p: IndexSet) -> IndexSet { o.outlineDelegate?.outlineView(o, selectionIndexesForProposedSelection: p) ?? p }
        func tableView(_ t: NSTableView, shouldEdit c: NSTableColumn?, row: Int) -> Bool { o.outlineDelegate?.outlineView(o, shouldEdit: c, item: o.rows[row].item) ?? true }
        func tableView(_ t: NSTableView, typeSelectStringFor c: NSTableColumn?, row: Int) -> String? { o.outlineDelegate?.outlineView(o, typeSelectStringFor: c, item: o.rows[row].item) }
        func tableView(_ t: NSTableView, didAdd rv: NSTableRowView, forRow row: Int) { o.outlineDelegate?.outlineView(o, didAdd: rv, forRow: row) }
        func tableView(_ t: NSTableView, didRemove rv: NSTableRowView, forRow row: Int) { o.outlineDelegate?.outlineView(o, didRemove: rv, forRow: row) }
        func tableView(_ t: NSTableView, didClick c: NSTableColumn) { o.outlineDelegate?.outlineView(o, didClick: c) }
        func tableViewSelectionDidChange(_ n: Notification) { o.outlineDelegate?.outlineViewSelectionDidChange(Notification(name: n.name, object: o)) }
        func tableViewColumnDidResize(_ n: Notification) { o.outlineDelegate?.outlineViewColumnDidResize(Notification(name: n.name, object: o, userInfo: n.userInfo)) }
    }
    private lazy var bridge = Bridge(self)
    private weak var outlineDataSource: NSOutlineViewDataSource?
    private weak var outlineDelegate: NSOutlineViewDelegate?
    private weak var outlineSourceObject: AnyObject?
    private weak var outlineDelegateObject: AnyObject?
    open override weak var dataSource: AnyObject? {
        get { outlineSourceObject }
        set { outlineSourceObject = newValue; outlineDataSource = newValue as? NSOutlineViewDataSource; super.dataSource = bridge; structureChanged() }
    }
    open override weak var delegate: AnyObject? {
        get { outlineDelegateObject }
        set { outlineDelegateObject = newValue; outlineDelegate = newValue as? NSOutlineViewDelegate; super.delegate = bridge; structureChanged() }
    }
    open var outlineTableColumn: NSTableColumn?
    open var indentationPerLevel: CGFloat = 16
    open var indentationMarkerFollowsCell = true
    open var autoresizesOutlineColumn = true
    open var autosaveExpandedItems = false
    open var stronglyReferencesItems = false
    open var userInterfaceLayoutDirection__ = NSUserInterfaceLayoutDirection.leftToRight

    struct Row { let item: Any; let parent: Any?; let level: Int; let expandable: Bool }
    fileprivate var rows: [Row] = []
    private var expanded = Set<ItemKey>()
    private var flat = false

    /// Items, compared by identity for objects and by value for what can be hashed.
    struct ItemKey: Hashable {
        let id: AnyHashable
        init(_ item: Any) {
            if !(item is String), !(item is NSNumber), type(of: item) is AnyClass { id = ObjectIdentifier(item as AnyObject) }
            else if let h = item as? AnyHashable { id = h }
            else { id = "\(item)" }
        }
    }
    func flatten() {
        guard !flat else { return }
        flat = true
        rows = []
        guard let ds = outlineDataSource else { return }
        func add(_ parent: Any?, level: Int) {
            let n = ds.outlineView(self, numberOfChildrenOfItem: parent)
            for i in 0..<n {
                let child = ds.outlineView(self, child: i, ofItem: parent)
                let expandable = ds.outlineView(self, isItemExpandable: child)
                rows.append(Row(item: child, parent: parent, level: level, expandable: expandable))
                if expandable, expanded.contains(ItemKey(child)) { add(child, level: level + 1) }
            }
        }
        add(nil, level: 0)
    }
    private func structureChanged() { flat = false; super.reloadData() }
    /// Keeps the selected items selected while rows come and go.
    private func preservingSelection(_ body: () -> Void) {
        let items = selectedRowIndexes.compactMap { $0 < rows.count ? ItemKey(rows[$0].item) : nil }
        body()
        flat = false
        flatten()
        let keys = Set(items)
        let s = IndexSet(rows.indices.filter { keys.contains(ItemKey(rows[$0].item)) })
        super.reloadData()
        if s != selectedRowIndexes { super.selectRowIndexes(s, byExtendingSelection: false) }
    }
    open override func reloadData() { preservingSelection {} }
    open func reloadItem(_ item: Any?) { reloadItem(item, reloadChildren: false) }
    open func reloadItem(_ item: Any?, reloadChildren: Bool) {
        if reloadChildren || item == nil { preservingSelection {} }
        else if let r = Optional(row(forItem: item)), r >= 0 { reloadData(forRowIndexes: [r], columnIndexes: IndexSet(0..<numberOfColumns)) }
    }
    open func item(atRow r: Int) -> Any? { flatten(); return rows.indices.contains(r) ? rows[r].item : nil }
    open func row(forItem item: Any?) -> Int { flatten(); guard let item else { return -1 }; let k = ItemKey(item); return rows.firstIndex { ItemKey($0.item) == k } ?? -1 }
    open func level(forItem item: Any?) -> Int { let r = row(forItem: item); return r >= 0 ? rows[r].level : -1 }
    open func level(forRow r: Int) -> Int { flatten(); return rows.indices.contains(r) ? rows[r].level : -1 }
    open func parent(forItem item: Any?) -> Any? { let r = row(forItem: item); return r >= 0 ? rows[r].parent : nil }
    open func isExpandable(_ item: Any?) -> Bool { guard let item else { return true }; return outlineDataSource?.outlineView(self, isItemExpandable: item) ?? false }
    open func isItemExpanded(_ item: Any?) -> Bool { guard let item else { return true }; return expanded.contains(ItemKey(item)) }
    open func numberOfChildren(ofItem item: Any?) -> Int { outlineDataSource?.outlineView(self, numberOfChildrenOfItem: item) ?? 0 }
    open func child(_ index: Int, ofItem item: Any?) -> Any? { outlineDataSource?.outlineView(self, child: index, ofItem: item) }
    open func childIndex(forItem item: Any) -> Int {
        let p = parent(forItem: item)
        let k = ItemKey(item)
        for i in 0..<numberOfChildren(ofItem: p) where child(i, ofItem: p).map(ItemKey.init) == k { return i }
        return -1
    }
    open func expandItem(_ item: Any?) { expandItem(item, expandChildren: false) }
    open func expandItem(_ item: Any?, expandChildren: Bool) {
        guard let ds = outlineDataSource else { return }
        if item == nil { for i in 0..<numberOfChildren(ofItem: nil) { if let c = child(i, ofItem: nil) { expandItem(c, expandChildren: expandChildren) } }; return }
        guard let item, ds.outlineView(self, isItemExpandable: item), outlineDelegate?.outlineView(self, shouldExpandItem: item) ?? true else { return }
        let info: [AnyHashable: Any] = ["NSObject": item]
        outlineDelegate?.outlineViewItemWillExpand(Notification(name: NSOutlineView.itemWillExpandNotification, object: self, userInfo: info))
        preservingSelection {
            expanded.insert(ItemKey(item))
            if expandChildren { for i in 0..<ds.outlineView(self, numberOfChildrenOfItem: item) { let c = ds.outlineView(self, child: i, ofItem: item); if ds.outlineView(self, isItemExpandable: c) { expandAll(c) } } }
        }
        let n = Notification(name: NSOutlineView.itemDidExpandNotification, object: self, userInfo: info)
        outlineDelegate?.outlineViewItemDidExpand(n)
        NotificationCenter.default.post(n)
    }
    private func expandAll(_ item: Any) {
        guard let ds = outlineDataSource else { return }
        expanded.insert(ItemKey(item))
        for i in 0..<ds.outlineView(self, numberOfChildrenOfItem: item) { let c = ds.outlineView(self, child: i, ofItem: item); if ds.outlineView(self, isItemExpandable: c) { expandAll(c) } }
    }
    open func collapseItem(_ item: Any?) { collapseItem(item, collapseChildren: false) }
    open func collapseItem(_ item: Any?, collapseChildren: Bool) {
        if item == nil { preservingSelection { expanded = [] }; return }
        guard let item, isItemExpanded(item), outlineDelegate?.outlineView(self, shouldCollapseItem: item) ?? true else { return }
        let info: [AnyHashable: Any] = ["NSObject": item]
        outlineDelegate?.outlineViewItemWillCollapse(Notification(name: NSOutlineView.itemWillCollapseNotification, object: self, userInfo: info))
        // The selection inside goes to the item itself.
        let r = row(forItem: item), level = rows[r].level
        var end = r + 1
        while end < rows.count, rows[end].level > level { end += 1 }
        let hadInside = selectedRowIndexes.contains { $0 > r && $0 < end }
        preservingSelection {
            expanded.remove(ItemKey(item))
            if collapseChildren { for i in (r + 1)..<end { expanded.remove(ItemKey(rows[i].item)) } }
        }
        if hadInside { selectRowIndexes([row(forItem: item)], byExtendingSelection: selectedRowIndexes.count > 0) }
        let n = Notification(name: NSOutlineView.itemDidCollapseNotification, object: self, userInfo: info)
        outlineDelegate?.outlineViewItemDidCollapse(n)
        NotificationCenter.default.post(n)
    }
    open func insertItems(at indexes: IndexSet, inParent parent: Any?, withAnimation: NSTableView.AnimationOptions = []) { preservingSelection {} }
    open func removeItems(at indexes: IndexSet, inParent parent: Any?, withAnimation: NSTableView.AnimationOptions = []) { preservingSelection {} }
    open func moveItem(at from: Int, inParent old: Any?, to: Int, inParent new: Any?) { preservingSelection {} }
    open func frameOfOutlineCell(atRow r: Int) -> NSRect {
        guard rows.indices.contains(r), rows[r].expandable, outlineDelegate?.outlineView(self, shouldShowOutlineCellForItem: rows[r].item) ?? true else { return .zero }
        let c = outlineColumnIndex
        let col = rect(ofColumn: c), row = rect(ofRow: r)
        let x = col.minX + CGFloat(rows[r].level) * indentationPerLevel + 2
        return NSRect(x: x, y: row.minY, width: 14, height: row.height)
    }
    open func setDropItem(_ item: Any?, dropChildIndex index: Int) {
        let r = row(forItem: item)
        if index == NSOutlineView.dropOnItemIndex { setDropRow(r, dropOperation: .on) }
        else {
            var target = r + 1
            var i = 0
            while target < rows.count, rows[target].level > (r >= 0 ? rows[r].level : -1), i < index { if rows[target].level == (r >= 0 ? rows[r].level + 1 : 0) { i += 1 }; target += 1 }
            setDropRow(target, dropOperation: .above)
        }
    }
    fileprivate func dropTarget(row: Int, op: NSTableView.DropOperation) -> (Any?, Int) {
        if op == .on, rows.indices.contains(row) { return (rows[row].item, NSOutlineView.dropOnItemIndex) }
        guard rows.indices.contains(row) else { return (nil, numberOfChildren(ofItem: nil)) }
        let parent = rows[row].parent
        return (parent, childIndex(forItem: rows[row].item))
    }
    private var outlineColumnIndex: Int { outlineTableColumn.map { c in tableColumns.firstIndex { $0 === c } ?? 0 } ?? 0 }

    override func placeCell(_ cell: NSView, in f: NSRect, row: Int, column: Int) {
        var f = f
        if column == outlineColumnIndex, rows.indices.contains(row), !(outlineDelegate?.outlineView(self, isGroupItem: rows[row].item) ?? false) {
            let indent = CGFloat(rows[row].level) * indentationPerLevel + 16
            f.origin.x += indent
            f.size.width = max(0, f.width - indent)
        }
        super.placeCell(cell, in: f, row: row, column: column)
        guard column == outlineColumnIndex, rows.indices.contains(row) else { return }
        // The disclosure triangle.
        DispatchQueue.main.async { [weak self, weak cell] in
            guard let self, let cell, let rv = cell.superview as? NSTableRowView, rv.row == row else { return }
            for case let d as DisclosureView in rv.subviews { d.removeFromSuperview() }
            let frame = self.frameOfOutlineCell(atRow: row)
            guard frame != .zero else { return }
            let d = DisclosureView(frame: NSRect(x: frame.minX, y: 0, width: frame.width, height: rv.bounds.height))
            d.isOpen = self.isItemExpanded(self.rows[row].item)
            d.onClick = { [weak self] alt in
                guard let self, let item = self.item(atRow: rv.row) else { return }
                if self.isItemExpanded(item) { self.collapseItem(item, collapseChildren: alt) } else { self.expandItem(item, expandChildren: alt) }
            }
            rv.addSubview(d)
        }
    }
    open override func keyDown(with event: NSEvent) {
        let r = selectedRow
        guard r >= 0, let item = item(atRow: r) else { return super.keyDown(with: event) }
        let alt = event.modifierFlags.contains(.option)
        switch event.specialKey {
        case .rightArrow?:
            if isExpandable(item), !isItemExpanded(item) { expandItem(item, expandChildren: alt) } else if isItemExpanded(item) { selectRowIndexes([r + 1], byExtendingSelection: false) }
        case .leftArrow?:
            if isItemExpanded(item) { collapseItem(item, collapseChildren: alt) }
            else if let p = parent(forItem: item) { let pr = row(forItem: p); if pr >= 0 { selectRowIndexes([pr], byExtendingSelection: false); scrollRowToVisible(pr) } }
        default: super.keyDown(with: event)
        }
    }
    final class DisclosureView: NSView, @unchecked Sendable {
        var isOpen = false { didSet { needsDisplay = true } }
        var onClick: ((Bool) -> Void)?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let s: CGFloat = 10
            let selected = (superview as? NSTableRowView).map { $0.isSelected && $0.isEmphasized } ?? false
            Drawing.symbol(isOpen ? .chevronDown : .chevronRight, in: NSRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s), color: selected ? .alternateSelectedControlTextColor : .secondaryLabelColor)
        }
        override func mouseDown(with event: NSEvent) { onClick?(event.modifierFlags.contains(.option)) }
    }
}
