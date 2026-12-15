import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

// MARK: Cells

/// What a control shows and its state, kept apart from the view as AppKit does.
/// Formatter subclasses that read text back. On Linux, Foundation keeps `getObjectValue`
/// internal, so `portkit` takes `override` off a port's version and adds this conformance.
public protocol FormatterParsing: AnyObject {
    func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool
}

open class NSCell: NSObject, NSCopying, NSCoding, @unchecked Sendable {
    /// What a formatter reads from text: a number, a date, or what a port's own formatter makes.
    static func value(of text: String, by f: Formatter) -> Any? {
        switch f {
        case let p as FormatterParsing:
            var obj: AnyObject?
            return p.getObjectValue(&obj, for: text, errorDescription: nil) ? obj : nil
        case let n as NumberFormatter: return n.number(from: text)
        case let d as DateFormatter: return d.date(from: text)
        default: return text
        }
    }
    public typealias StateValue = NSControl.StateValue
    public enum CellType: UInt, Sendable { case nullCell, textCell, imageCell }
    public enum BackgroundStyle: Int, Sendable { case normal, emphasized, raised, lowered }
    public struct HitResult: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let contentArea = HitResult(rawValue: 1), editableTextArea = HitResult(rawValue: 2), trackableArea = HitResult(rawValue: 4) }
    /// Set on the cell itself (an outlet to a cell, as some apps have), the control shows it too.
    open var objectValue: Any? { didSet { (controlView as? NSControl)?.cellChanged() } }
    open var stringValue: String {
        get { if let s = objectValue as? String { return s }; if let a = objectValue as? NSAttributedString { return a.string }
            if let f = formatter, let o = objectValue { return f.string(for: o) ?? "" }
            return objectValue.map { "\($0)" } ?? "" }
        set { objectValue = newValue }
    }
    open var attributedStringValue: NSAttributedString {
        get { (objectValue as? NSAttributedString) ?? NSAttributedString(string: stringValue, attributes: font.map { [.font: $0] } ?? [:]) }
        set { objectValue = newValue }
    }
    open var integerValue: Int { get { Int(doubleValue) } set { objectValue = NSNumber(value: newValue) } }
    open var intValue: Int32 { get { Int32(integerValue) } set { integerValue = Int(newValue) } }
    open var doubleValue: Double {
        get { (objectValue as? NSNumber)?.doubleValue ?? (objectValue as? Double) ?? (objectValue as? Int).map(Double.init) ?? Double(stringValue.trimmingCharacters(in: .whitespaces)) ?? 0 }
        set { objectValue = NSNumber(value: newValue) }
    }
    open var floatValue: Float { get { Float(doubleValue) } set { doubleValue = Double(newValue) } }
    open var font: NSFont?
    open var alignment = NSTextAlignment.natural
    open var lineBreakMode = NSLineBreakMode.byWordWrapping
    open var truncatesLastVisibleLine = false
    open var wraps = false
    open var isScrollable = false
    open var isEditable = false
    open var isSelectable = false
    open var isEnabled = true
    open var isBordered = false
    open var isBezeled = false
    open var isHighlighted = false
    open var isContinuous = false
    open var state = StateValue.off
    open var allowsMixedState = false
    open var image: NSImage?
    open var tag = 0
    open var target: AnyObject?
    open var action: Selector?
    open var title: String { get { stringValue } set { stringValue = newValue } }
    open var formatter: Formatter?
    open var representedObject: Any?
    open var controlSize = NSControl.ControlSize.regular
    open var backgroundStyle = BackgroundStyle.normal
    open var type = CellType.textCell
    open var usesSingleLineMode = false
    open var sendsActionOnEndEditing = false
    open var allowsUndo = true
    open var menu: NSMenu?
    open var focusRingType = NSFocusRingType.default
    open var userInterfaceLayoutDirection = NSUserInterfaceLayoutDirection.leftToRight
    open var baseWritingDirection = NSWritingDirection.natural
    open weak var controlView: NSView?
    open var cellSize: NSSize {
        if let image, type == .imageCell { return image.size }
        return attributedStringValue.size()
    }
    open func cellSize(forBounds r: NSRect) -> NSSize { cellSize }
    public override init() { super.init() }
    public init(textCell string: String) { super.init(); objectValue = string; type = .textCell }
    public init(imageCell image: NSImage?) { super.init(); self.image = image; type = .imageCell }
    public required init?(coder: NSCoder) { super.init() }
    public func encode(with coder: NSCoder) {}
    open func copy(with zone: NSZone? = nil) -> Any {
        let c = Swift.type(of: self).init(coder: NSCoder())!
        (c.objectValue, c.font, c.alignment, c.lineBreakMode, c.isEditable, c.isSelectable, c.isEnabled, c.state, c.image, c.tag, c.target, c.action, c.formatter, c.wraps) =
            (objectValue, font, alignment, lineBreakMode, isEditable, isSelectable, isEnabled, state, image, tag, target, action, formatter, wraps)
        c.textColorStore = textColorStore
        return c
    }
    var textColorStore: NSColor?
    open func setNeedsDisplay() { controlView?.needsDisplay = true }
    open func titleRect(forBounds r: NSRect) -> NSRect { r }
    open func imageRect(forBounds r: NSRect) -> NSRect { r }
    open func drawingRect(forBounds r: NSRect) -> NSRect { r }
    open func hitTest(for event: NSEvent, in frame: NSRect, of view: NSView) -> HitResult { .contentArea }
    open func draw(withFrame frame: NSRect, in view: NSView) { drawInterior(withFrame: frame, in: view) }
    open func drawInterior(withFrame frame: NSRect, in view: NSView) {
        if type == .imageCell || (image != nil && stringValue.isEmpty) {
            if let image { image.draw(in: NSView.place(CGSize(width: image.size.width, height: image.size.height), in: frame, .center)) }
            return
        }
        let text = NSMutableAttributedString(attributedString: attributedStringValue)
        let whole = NSRange(location: 0, length: text.length)
        if text.attribute(.font, at: 0, effectiveRange: nil) == nil, text.length > 0 { text.addAttribute(.font, value: font ?? .systemFont(ofSize: 13), range: whole) }
        let color = backgroundStyle == .emphasized ? NSColor.alternateSelectedControlTextColor : (isEnabled ? (textColorStore ?? .controlTextColor) : .disabledControlTextColor)
        if text.length > 0, text.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil || backgroundStyle == .emphasized { text.addAttribute(.foregroundColor, value: color, range: whole) }
        let layout = AttributedLayout.make(text, width: wraps ? frame.width : nil, alignment: alignment)
        if !wraps, layout.width > Double(frame.width) {
            let s = NSAttributedString(string: text.string, attributes: text.attributes(at: 0, effectiveRange: nil))
            let font = (s.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 13)
            let single = TextLayout(s.string, font: font.kit, color: color.kit, alignment: alignment.kit, maxLines: 1, maxWidth: Double(frame.width))
            Drawing.text(single, at: NSPoint(x: frame.minX, y: view.isFlipped ? frame.midY - CGFloat(single.height) / 2 : frame.midY + CGFloat(single.height) / 2))
            return
        }
        let x: CGFloat
        switch alignment {
        case .center: x = frame.midX - CGFloat(layout.width) / 2
        case .right: x = frame.maxX - CGFloat(layout.width)
        default: x = frame.minX
        }
        let y = view.isFlipped ? frame.midY - CGFloat(layout.height) / 2 : frame.midY + CGFloat(layout.height) / 2
        Drawing.text(layout, at: NSPoint(x: wraps ? frame.minX : x, y: wraps ? (view.isFlipped ? frame.minY : frame.maxY) : y))
    }
    open func highlight(_ flag: Bool, withFrame frame: NSRect, in view: NSView) { isHighlighted = flag }
    open func edit(withFrame r: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {}
    open func select(withFrame r: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {}
    open func endEditing(_ editor: NSText) {}
    open func trackMouse(with event: NSEvent, in frame: NSRect, of view: NSView, untilMouseUp: Bool) -> Bool { true }
    open func takeObjectValueFrom(_ sender: Any?) { objectValue = (sender as? NSControl)?.objectValue }
    open func setUpFieldEditorAttributes(_ text: NSText) -> NSText { text }
    open var acceptsFirstResponder: Bool { isEnabled }
    open var showsFirstResponder = false
    open var refusesFirstResponder = false
    open var nextState: Int { state == .on ? 0 : 1 }
    open func setNextState() { state = state == .on ? .off : .on }
    open var hasValidObjectValue: Bool { true }
    open var interiorBackgroundStyle: BackgroundStyle { backgroundStyle }
    open func expansionFrame(withFrame r: NSRect, in view: NSView) -> NSRect { .zero }
}
open class NSActionCell: NSCell, @unchecked Sendable {}
open class NSTextFieldCell: NSActionCell, @unchecked Sendable {
    open var textColor: NSColor? { get { textColorStore } set { textColorStore = newValue } }
    open var backgroundColor: NSColor?
    open var drawsBackground = false
    open var placeholderString: String?
    open var placeholderAttributedString: NSAttributedString?
    open var bezelStyle = NSTextField.BezelStyle.squareBezel
    open var allowedInputSourceLocales: [String]?
    open override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        if drawsBackground, let bg = backgroundColor { bg.setFill(); NSRectFill(frame) }
        super.drawInterior(withFrame: frame.insetBy(dx: 2, dy: 0), in: view)
    }
}
open class NSImageCell: NSCell, @unchecked Sendable {
    open var imageScaling = NSImageScaling.scaleProportionallyDown
    open var imageAlignment = NSImageAlignment.alignCenter
    open var imageFrameStyle = NSImageView.FrameStyle.none
    public override init() { super.init(); type = .imageCell }
    public required init?(coder: NSCoder) { super.init(coder: coder); type = .imageCell }
    open override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        guard let image = objectValue as? NSImage ?? image else { return }
        image.draw(in: NSImageView.rect(for: image.size, in: frame, scaling: imageScaling))
    }
}
open class NSButtonCell: NSActionCell, @unchecked Sendable {
    open var bezelStyle = NSButton.BezelStyle.rounded
    open var buttonType = NSButton.ButtonType.momentaryPushIn
    open var keyEquivalent = ""
    open var keyEquivalentModifierMask: NSEvent.ModifierFlags = []
    open var imagePosition = NSControl.ImagePosition.noImage
    open var imageScaling = NSImageScaling.scaleProportionallyDown
    open var alternateTitle = ""
    open var alternateImage: NSImage?
    open var isTransparent = false
    open var showsBorderOnlyWhileMouseInside = false
    open var backgroundColor: NSColor?
    open var attributedTitle: NSAttributedString { get { NSAttributedString(string: title) } set { title = newValue.string } }
    open func setButtonType(_ t: NSButton.ButtonType) { buttonType = t }
    open override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        switch buttonType {
        case .switch, .radio:
            let box = NSRect(x: frame.minX + 2, y: frame.midY - 7, width: 14, height: 14)
            let path = buttonType == .radio ? NSBezierPath(ovalIn: box) : NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            (state == .on ? NSColor.controlAccentColor : NSColor.controlBackgroundColor).setFill(); path.fill()
            NSColor.separatorColor.setStroke(); path.stroke()
            if state == .on {
                NSColor.white.setStroke()
                let check = NSBezierPath()
                if buttonType == .radio { NSColor.white.setFill(); NSBezierPath(ovalIn: box.insetBy(dx: 4.5, dy: 4.5)).fill() }
                else { check.move(to: NSPoint(x: box.minX + 3.5, y: box.midY)); check.line(to: NSPoint(x: box.minX + 6, y: view.isFlipped ? box.maxY - 3.5 : box.minY + 3.5)); check.line(to: NSPoint(x: box.maxX - 3, y: view.isFlipped ? box.minY + 3.5 : box.maxY - 3.5)); check.lineWidth = 2; check.stroke() }
            }
            if !title.isEmpty { super.drawInterior(withFrame: NSRect(x: box.maxX + 5, y: frame.minY, width: max(0, frame.maxX - box.maxX - 5), height: frame.height), in: view) }
        default:
            if !isTransparent, isBordered {
                let r = frame.insetBy(dx: 1, dy: 2)
                let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
                (isHighlighted ? NSColor.selectedControlColor : NSColor.controlBackgroundColor).setFill(); path.fill()
                NSColor.separatorColor.setStroke(); path.stroke()
            }
            let saved = alignment
            alignment = .center
            super.drawInterior(withFrame: frame, in: view)
            alignment = saved
        }
    }
}
open class NSSliderCell: NSActionCell, @unchecked Sendable {
    open var minValue = 0.0, maxValue = 1.0
    /// A slider's value stays between its ends.
    open override var doubleValue: Double {
        get { super.doubleValue }
        set { super.doubleValue = min(max(newValue, min(minValue, maxValue)), max(minValue, maxValue)) }
    }
    open var numberOfTickMarks = 0
    open var allowsTickMarkValuesOnly = false
}
open class NSPopUpButtonCell: NSButtonCell, @unchecked Sendable {
    open var pullsDown = false
    open var menu_: NSMenu?
}
open class NSSegmentedCell: NSActionCell, @unchecked Sendable {}
open class NSSearchFieldCell: NSTextFieldCell, @unchecked Sendable {
    open var searchButtonCell: NSButtonCell?
    open var cancelButtonCell: NSButtonCell?
    open var maximumRecents = 10
    open var recentsAutosaveName: String?
    open var sendsWholeSearchString = false
    open var sendsSearchStringImmediately = false
}
open class NSSecureTextFieldCell: NSTextFieldCell, @unchecked Sendable {
    open var echosBullets = true
}
open class NSComboBoxCell: NSTextFieldCell, @unchecked Sendable {}
open class NSFormCell: NSActionCell, @unchecked Sendable {}
open class NSLevelIndicatorCell: NSActionCell, @unchecked Sendable {}
open class NSDatePickerCell: NSActionCell, @unchecked Sendable {}
open class NSStepperCell: NSActionCell, @unchecked Sendable {}
open class NSPathCell: NSActionCell, @unchecked Sendable {}
open class NSTokenFieldCell: NSTextFieldCell, @unchecked Sendable {}

public enum NSImageScaling: UInt, Sendable { case scaleProportionallyDown, scaleAxesIndependently, scaleNone, scaleProportionallyUpOrDown }
public enum NSImageAlignment: UInt, Sendable { case alignCenter, alignTop, alignTopLeft, alignTopRight, alignLeft, alignBottom, alignBottomLeft, alignBottomRight, alignRight }

// MARK: Controls

open class NSControl: NSView, @unchecked Sendable {
    public typealias ControlSize = NSControlSize
    public struct StateValue: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public init(_ v: Int) { rawValue = v }
        public static let on = StateValue(1), off = StateValue(0), mixed = StateValue(-1)
    }
    public enum ImagePosition: UInt, Sendable { case noImage, imageOnly, imageLeft, imageRight, imageBelow, imageAbove, imageOverlaps, imageLeading, imageTrailing }
    public static let textDidBeginEditingNotification = Notification.Name("NSControlTextDidBeginEditingNotification")
    public static let textDidChangeNotification = Notification.Name("NSControlTextDidChangeNotification")
    public static let textDidEndEditingNotification = Notification.Name("NSControlTextDidEndEditingNotification")

    open class var cellClass: AnyClass? { get { NSActionCell.self } set {} }
    open var cell: NSCell? { didSet { cell?.controlView = self; cellChanged() } }
    /// The Larkspur control that does the work, where there is one.
    var inner: View? {
        didSet {
            oldValue?.removeFromSuperview()
            if let inner { host.addSubview(inner); let hosts = host.subviews.filter { $0 is ViewHost }; host.arrangeSubviews([inner] + hosts); inner.frame = host.bounds }
            invalidateIntrinsicContentSize()
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        cell = makeCell()
        cell?.controlView = self
        setUp()
    }
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        cell = makeCell()
        cell?.controlView = self
        setUp()
    }
    func makeCell() -> NSCell { NSActionCell() }
    /// Makes the Larkspur control; subclasses do it.
    func setUp() {}
    /// The cell changed in a way the Larkspur control shows.
    func cellChanged() { needsDisplay = true }
    override func syncHostFrame() { super.syncHostFrame(); inner?.frame = host.bounds }
    override var kitFocusTarget: View { inner?.acceptsFocus == true ? inner! : host }

    open var target: AnyObject? { get { cell?.target } set { cell?.target = newValue } }
    open var action: Selector? { get { cell?.action } set { cell?.action = newValue } }
    open override var tag: Int { get { cell?.tag ?? 0 } set { cell?.tag = newValue } }
    open var isEnabled: Bool { get { cell?.isEnabled ?? true } set { cell?.isEnabled = newValue; (inner as? Control)?.isEnabled = newValue; cellChanged() } }
    open var isContinuous: Bool { get { cell?.isContinuous ?? false } set { cell?.isContinuous = newValue } }
    open var isHighlighted: Bool { get { cell?.isHighlighted ?? false } set { cell?.isHighlighted = newValue; needsDisplay = true } }
    open var objectValue: Any? { get { cell?.objectValue } set { cell?.objectValue = newValue; cellChanged() } }
    open var stringValue: String { get { cell?.stringValue ?? "" } set { cell?.stringValue = newValue; cellChanged() } }
    open var attributedStringValue: NSAttributedString { get { cell?.attributedStringValue ?? NSAttributedString(string: "") } set { cell?.attributedStringValue = newValue; cellChanged() } }
    open var integerValue: Int { get { cell?.integerValue ?? 0 } set { cell?.integerValue = newValue; cellChanged() } }
    open var intValue: Int32 { get { cell?.intValue ?? 0 } set { cell?.intValue = newValue; cellChanged() } }
    open var doubleValue: Double { get { cell?.doubleValue ?? 0 } set { cell?.doubleValue = newValue; cellChanged() } }
    open var floatValue: Float { get { cell?.floatValue ?? 0 } set { cell?.floatValue = newValue; cellChanged() } }
    open var font: NSFont? { get { cell?.font } set { cell?.font = newValue; cellChanged(); invalidateIntrinsicContentSize() } }
    open var alignment: NSTextAlignment { get { cell?.alignment ?? .natural } set { cell?.alignment = newValue; cellChanged() } }
    open var lineBreakMode: NSLineBreakMode { get { cell?.lineBreakMode ?? .byWordWrapping } set { cell?.lineBreakMode = newValue; cellChanged() } }
    open var usesSingleLineMode: Bool { get { cell?.usesSingleLineMode ?? false } set { cell?.usesSingleLineMode = newValue } }
    open var formatter: Formatter? { get { cell?.formatter } set { cell?.formatter = newValue; cellChanged() } }
    open var controlSize: ControlSize { get { cell?.controlSize ?? .regular } set { cell?.controlSize = newValue; invalidateIntrinsicContentSize() } }
    open var baseWritingDirection = NSWritingDirection.natural
    open var allowsExpansionToolTips = false
    open var refusesFirstResponder = false
    open var ignoresMultiClick = false
    open var sendsActionOnEndEditing_ = false
    open override var acceptsFirstResponder: Bool { !refusesFirstResponder && isEnabled && (inner?.acceptsFocus ?? false) }
    open override var intrinsicContentSize: NSSize {
        if let inner { let s = inner.naturalSize(forWidth: nil); return NSSize(width: CGFloat(s.width), height: CGFloat(s.height)) }
        return cell?.cellSize ?? super.intrinsicContentSize
    }
    open func sizeToFit() { let s = intrinsicContentSize; setFrameSize(NSSize(width: max(0, s.width), height: max(0, s.height))) }
    open func sizeThatFits(_ size: NSSize) -> NSSize { intrinsicContentSize }
    open var currentEditor_: NSText? { nil }
    open func currentEditor() -> NSText? { nil }
    open func abortEditing() -> Bool { false }
    open func validateEditing() {}
    open func selectCell(_ cell: NSCell) {}
    open func updateCell(_ cell: NSCell) { needsDisplay = true }
    open func updateCellInside(_ cell: NSCell) { needsDisplay = true }
    open func drawCell(_ cell: NSCell) { needsDisplay = true }
    open func performClick(_ sender: Any?) { sendAction(action, to: target) }
    open func takeStringValueFrom(_ sender: Any?) { stringValue = (sender as? NSControl)?.stringValue ?? "" }
    open func takeIntegerValueFrom(_ sender: Any?) { integerValue = (sender as? NSControl)?.integerValue ?? 0 }
    open func takeDoubleValueFrom(_ sender: Any?) { doubleValue = (sender as? NSControl)?.doubleValue ?? 0 }
    open func takeObjectValueFrom(_ sender: Any?) { objectValue = (sender as? NSControl)?.objectValue }
    @discardableResult open func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        guard let action else { return false }
        return NSApp.sendAction(action, to: target, from: self)
    }
    open func sendAction(on mask: NSEvent.EventTypeMask) -> Int { 0 }
    open func expansionFrame(withFrame r: NSRect) -> NSRect { .zero }
    open override func draw(_ dirtyRect: NSRect) {
        guard inner == nil, let cell else { return }
        cell.draw(withFrame: bounds, in: self)
    }
    open func edit(withFrame r: NSRect, editor: NSText, delegate: Any?, event: NSEvent) {}
}

/// Messages a text field sends about editing.
public protocol NSControlTextEditingDelegate: AnyObject {
    func controlTextDidBeginEditing(_ obj: Notification)
    func controlTextDidChange(_ obj: Notification)
    func controlTextDidEndEditing(_ obj: Notification)
    func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool
    func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool
    func control(_ control: NSControl, didFailToFormatString string: String, errorDescription error: String?) -> Bool
    func control(_ control: NSControl, isValidObject obj: Any?) -> Bool
    func control(_ control: NSControl, textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]
}
extension NSControlTextEditingDelegate {
    public func controlTextDidBeginEditing(_ obj: Notification) {}
    public func controlTextDidChange(_ obj: Notification) {}
    public func controlTextDidEndEditing(_ obj: Notification) {}
    public func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool { true }
    public func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool { true }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool { false }
    public func control(_ control: NSControl, didFailToFormatString string: String, errorDescription error: String?) -> Bool { false }
    public func control(_ control: NSControl, isValidObject obj: Any?) -> Bool { true }
    public func control(_ control: NSControl, textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String] { [] }
}
public protocol NSTextFieldDelegate: NSControlTextEditingDelegate {}

// MARK: Buttons

open class NSButton: NSControl, NSUserInterfaceValidations, @unchecked Sendable {
    public enum BezelStyle: UInt, Sendable {
        case rounded = 1, regularSquare = 2, disclosure = 5, shadowlessSquare = 6, circular = 7, texturedSquare = 8, helpButton = 9
        case smallSquare = 10, texturedRounded = 11, roundRect = 12, recessed = 13, roundedDisclosure = 14, inline = 15, push = 16, flexiblePush = 17, toolbar = 18, accessoryBarAction = 19, accessoryBar = 20, badge = 21
    }
    public enum ButtonType: UInt, Sendable { case momentaryLight, pushOnPushOff, toggle, `switch`, radio, momentaryChange, onOff, momentaryPushIn, accelerator, multiLevelAccelerator }

    open override class var cellClass: AnyClass? { get { NSButtonCell.self } set {} }
    override func makeCell() -> NSCell { let c = NSButtonCell(); c.isBordered = true; c.title = "Button"; return c }
    var buttonCell: NSButtonCell { cell as! NSButtonCell }

    public convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        (self.target, self.action) = (target, action)
    }
    public convenience init(image: NSImage, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        title = ""
        self.image = image
        imagePosition = .imageOnly
        (self.target, self.action) = (target, action)
    }
    public convenience init(title: String, image: NSImage, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        (self.title, self.image) = (title, image)
        imagePosition = .imageLeading
        (self.target, self.action) = (target, action)
    }
    public convenience init(checkboxWithTitle title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        (self.target, self.action) = (target, action)
    }
    public convenience init(radioButtonWithTitle title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        setButtonType(.radio)
        self.title = title
        (self.target, self.action) = (target, action)
    }

    open var title: String { get { buttonCell.title } set { buttonCell.title = newValue; rebuild() } }
    /// Kept with its colours and fonts for what draws it whole (an item in the menu bar);
    /// the button itself shows the text.
    private var attributedTitleStore: NSAttributedString?
    open var attributedTitle: NSAttributedString {
        get { attributedTitleStore.flatMap { $0.string == title ? $0 : nil } ?? NSAttributedString(string: title) }
        set { attributedTitleStore = newValue; title = newValue.string }
    }
    open var alternateTitle: String { get { buttonCell.alternateTitle } set { buttonCell.alternateTitle = newValue } }
    open var attributedAlternateTitle: NSAttributedString { get { NSAttributedString(string: alternateTitle) } set { alternateTitle = newValue.string } }
    open var image: NSImage? { get { buttonCell.image } set { buttonCell.image = newValue; rebuild() } }
    open var alternateImage: NSImage? { get { buttonCell.alternateImage } set { buttonCell.alternateImage = newValue } }
    open var imagePosition: NSControl.ImagePosition { get { buttonCell.imagePosition } set { buttonCell.imagePosition = newValue; rebuild() } }
    open var imageScaling: NSImageScaling { get { buttonCell.imageScaling } set { buttonCell.imageScaling = newValue } }
    open var imageHugsTitle = false
    open var symbolConfiguration: NSImage.SymbolConfiguration?
    open var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    open var bezelColor: NSColor?
    open var bezelStyle: BezelStyle { get { buttonCell.bezelStyle } set { buttonCell.bezelStyle = newValue; rebuild() } }
    open var isBordered: Bool { get { buttonCell.isBordered } set { buttonCell.isBordered = newValue; rebuild() } }
    open var isTransparent: Bool { get { buttonCell.isTransparent } set { buttonCell.isTransparent = newValue; needsDisplay = true } }
    open var showsBorderOnlyWhileMouseInside = false
    open var allowsMixedState: Bool { get { buttonCell.allowsMixedState } set { buttonCell.allowsMixedState = newValue } }
    open var hasDestructiveAction = false { didSet { (inner as? Button)?.style = hasDestructiveAction ? .destructive : .standard } }
    open var springLoaded = false
    open var maxAcceleratorLevel = 1
    open var sound: NSSound?
    open var keyEquivalent: String {
        get { buttonCell.keyEquivalent }
        set { buttonCell.keyEquivalent = newValue; if let b = inner as? Button { b.isDefault = newValue == "\r"; b.isCancel = newValue == "\u{1b}"; b.style = newValue == "\r" ? .prominent : hasDestructiveAction ? .destructive : .standard } }
    }
    open var keyEquivalentModifierMask: NSEvent.ModifierFlags { get { buttonCell.keyEquivalentModifierMask } set { buttonCell.keyEquivalentModifierMask = newValue } }
    open var state: NSControl.StateValue {
        get { buttonCell.state }
        set {
            buttonCell.state = newValue
            if let c = inner as? Checkbox { c.state = newValue == .on ? .on : newValue == .mixed ? .mixed : .off }
            if let r = inner as? RadioGroup { r.selected = newValue == .on ? 0 : nil }
            needsDisplay = true
        }
    }
    open override var objectValue: Any? { get { NSNumber(value: state.rawValue) } set { state = .init((newValue as? NSNumber)?.intValue ?? (newValue as? Int) ?? 0) } }
    open override var integerValue: Int { get { state.rawValue } set { state = .init(newValue) } }
    open override var stringValue: String { get { "\(state.rawValue)" } set { state = .init(Int(newValue) ?? 0) } }
    open func setNextState() { state = allowsMixedState ? (state == .on ? .mixed : state == .mixed ? .off : .on) : (state == .on ? .off : .on) }
    open func setButtonType(_ type: ButtonType) { buttonCell.buttonType = type; if type == .switch || type == .radio { buttonCell.isBordered = false }; rebuild() }
    open func highlight(_ flag: Bool) { isHighlighted = flag }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool { true }
    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEnabled, !isHidden, !keyEquivalent.isEmpty, let chars = event.charactersIgnoringModifiers else { return false }
        let wanted = keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
        let have = event.modifierFlags.intersection([.command, .option, .control])
        guard chars == keyEquivalent || (keyEquivalent == "\r" && chars == "\u{3}"), have == wanted.subtracting(.shift) else { return false }
        press()
        return true
    }

    override func setUp() { rebuild() }
    private var building = false
    /// Makes the Larkspur control for the button's kind.
    func rebuild() {
        guard !building else { return }
        building = true
        defer { building = false }
        let type = buttonCell.buttonType
        let t = buttonCell.title
        if type == .switch {
            let c = Checkbox(t, state: state == .on ? .on : state == .mixed ? .mixed : .off) { [unowned self] on in
                buttonCell.state = on ? .on : .off
                sendAction(action, to: target)
            }
            c.isEnabled = isEnabled
            inner = c
        } else if type == .radio {
            let g = RadioGroup([t], selected: state == .on ? 0 : nil) { [unowned self] _ in
                buttonCell.state = .on
                // Radio buttons with the same action and superview go together.
                for case let other as NSButton in superview?.subviews ?? [] where other !== self && other.buttonCell.buttonType == .radio && other.action == action {
                    other.state = .off
                }
                sendAction(action, to: target)
            }
            g.isEnabled = isEnabled
            inner = g
        } else if isBordered, image == nil || !t.isEmpty, [.rounded, .push, .flexiblePush, .regularSquare, .texturedRounded, .roundRect, .recessed, .smallSquare, .inline, .badge, .accessoryBarAction, .accessoryBar].contains(bezelStyle) || (bezelStyle == .texturedSquare && !t.isEmpty) {
            let symbol: Symbol? = image.flatMap { if case .symbol(let s) = $0.content { return s }; return nil }
            let b = Button(t, symbol: symbol, style: keyEquivalent == "\r" ? .prominent : hasDestructiveAction ? .destructive : .standard) { [unowned self] in press() }
            b.isDefault = keyEquivalent == "\r"
            b.isCancel = keyEquivalent == "\u{1b}"
            b.isEnabled = isEnabled
            inner = b
        } else {
            inner = nil
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }
    override func cellChanged() {
        super.cellChanged()
        if let b = inner as? Button { b.isEnabled = isEnabled; if b.title != title { b.title = title } }
        if let c = inner as? Checkbox { c.isEnabled = isEnabled }
        if let g = inner as? RadioGroup { g.isEnabled = isEnabled }
    }
    /// A click: the state moves on for buttons that keep one, then the action is sent.
    func press() {
        guard isEnabled else { return }
        switch buttonCell.buttonType {
        case .toggle, .pushOnPushOff, .onOff, .switch, .radio: setNextState()
        default: break
        }
        sendAction(action, to: target)
    }

    // A button without a Larkspur control draws itself: an image, or plain text.
    private var pressedInside = false
    open override func mouseDown(with event: NSEvent) {
        guard inner == nil, isEnabled else { return super.mouseDown(with: event) }
        pressedInside = true
        isHighlighted = true
    }
    open override func mouseDragged(with event: NSEvent) {
        guard inner == nil, pressedInside else { return }
        isHighlighted = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    open override func mouseUp(with event: NSEvent) {
        guard inner == nil, pressedInside else { return super.mouseUp(with: event) }
        pressedInside = false
        isHighlighted = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
    }
    open override var acceptsFirstResponder: Bool { inner != nil ? super.acceptsFirstResponder : false }
    open override var intrinsicContentSize: NSSize {
        if inner != nil { let s = super.intrinsicContentSize; return buttonCell.buttonType == .switch || buttonCell.buttonType == .radio ? s : NSSize(width: max(s.width, title.isEmpty ? s.width : 64), height: s.height) }
        let imageSize = image?.size ?? .zero
        let text = title.isEmpty || imagePosition == .imageOnly ? .zero : title.size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)])
        let w = imageSize.width + text.width + (imageSize.width > 0 && text.width > 0 ? 4 : 0) + (isBordered ? 16 : 0)
        return NSSize(width: ceil(w), height: max(imageSize.height, text.height, isBordered ? 22 : 0))
    }
    open override func draw(_ dirtyRect: NSRect) {
        guard inner == nil else { return }
        let r = bounds
        if isBordered, !isTransparent {
            // Square styles are square, with a hairline edge; the rest are rounded.
            let square = [.shadowlessSquare, .smallSquare, .texturedSquare].contains(bezelStyle)
            let path = bezelStyle == .circular ? NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
                : square ? NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)) : NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            (isHighlighted || state == .on && buttonCell.buttonType != .momentaryPushIn ? NSColor.selectedControlColor : NSColor.controlColor).setFill()
            path.fill()
            if square || bezelStyle == .circular { NSColor.separatorColor.setStroke(); path.lineWidth = 1; path.stroke() }
        } else if isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
        }
        let tint = isEnabled ? (contentTintColor ?? (state == .on && buttonCell.buttonType == .toggle ? .controlAccentColor : .labelColor)) : .disabledControlTextColor
        var textRect = r
        if let img = (state == .on ? alternateImage : nil) ?? image, imagePosition != .noImage {
            var size = img.size
            let maxSize = NSSize(width: r.width - (title.isEmpty || imagePosition == .imageOnly ? 0 : 0), height: r.height)
            if size.width > maxSize.width || size.height > maxSize.height || imageScaling == .scaleProportionallyUpOrDown {
                let s = min(maxSize.width / max(1, size.width), maxSize.height / max(1, size.height)); size = NSSize(width: size.width * s, height: size.height * s)
            }
            let onlyImage = title.isEmpty || imagePosition == .imageOnly
            let x = onlyImage ? r.midX - size.width / 2 : (imagePosition == .imageRight || imagePosition == .imageTrailing ? r.maxX - size.width - 2 : r.minX + 2)
            let ir = NSRect(x: x, y: r.midY - size.height / 2, width: size.width, height: size.height)
            NSImage.tint = tint
            img.draw(in: ir.integral)
            NSImage.tint = nil
            if !onlyImage { textRect = imagePosition == .imageRight || imagePosition == .imageTrailing ? NSRect(x: r.minX, y: r.minY, width: ir.minX - r.minX - 4, height: r.height) : NSRect(x: ir.maxX + 4, y: r.minY, width: r.maxX - ir.maxX - 4, height: r.height) }
            else { return }
        }
        guard !title.isEmpty else { return }
        let layout = AttributedLayout.make(NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: tint]), width: nil)
        let x = image == nil || imagePosition == .noImage ? textRect.midX - CGFloat(layout.width) / 2 : textRect.minX
        Drawing.text(layout, at: NSPoint(x: x, y: isFlipped ? textRect.midY - CGFloat(layout.height) / 2 : textRect.midY + CGFloat(layout.height) / 2))
    }
}

// MARK: Text fields

open class NSTextField: NSControl, NSTextInputClient_, @unchecked Sendable {
    public enum BezelStyle: UInt, Sendable { case squareBezel, roundedBezel }
    open override class var cellClass: AnyClass? { get { NSTextFieldCell.self } set {} }
    override func makeCell() -> NSCell { let c = NSTextFieldCell(); c.isEditable = true; c.isSelectable = true; c.isBezeled = true; c.drawsBackground = true; c.backgroundColor = .textBackgroundColor; return c }
    var textCell: NSTextFieldCell { cell as! NSTextFieldCell }
    open weak var delegate: NSTextFieldDelegate?

    public convenience init(string: String) { self.init(frame: .zero); stringValue = string }
    public convenience init(labelWithString s: String) {
        self.init(frame: .zero)
        (isEditable, isSelectable, isBezeled, isBordered, drawsBackground) = (false, false, false, false, false)
        stringValue = s
    }
    public convenience init(wrappingLabelWithString s: String) {
        self.init(labelWithString: s)
        isSelectable = true
        cell?.wraps = true
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        setContentCompressionResistancePriority(.init(250), for: .horizontal)
    }
    public convenience init(labelWithAttributedString s: NSAttributedString) { self.init(labelWithString: s.string); attributedStringValue = s }

    open var isEditable: Bool { get { textCell.isEditable } set { textCell.isEditable = newValue; rebuild() } }
    open var isSelectable: Bool { get { textCell.isSelectable } set { textCell.isSelectable = newValue } }
    open var isBezeled: Bool { get { textCell.isBezeled } set { textCell.isBezeled = newValue; rebuild() } }
    open var isBordered: Bool { get { textCell.isBordered } set { textCell.isBordered = newValue; needsDisplay = true } }
    open var drawsBackground: Bool { get { textCell.drawsBackground } set { textCell.drawsBackground = newValue; needsDisplay = true } }
    open var backgroundColor: NSColor? { get { textCell.backgroundColor } set { textCell.backgroundColor = newValue; needsDisplay = true } }
    open var textColor: NSColor? { get { textCell.textColor } set { textCell.textColor = newValue; needsDisplay = true } }
    open var bezelStyle: BezelStyle { get { textCell.bezelStyle } set { textCell.bezelStyle = newValue } }
    open var placeholderString: String? { get { textCell.placeholderString } set { textCell.placeholderString = newValue; field?.placeholder = newValue ?? "" } }
    open var placeholderAttributedString: NSAttributedString? { get { textCell.placeholderAttributedString } set { placeholderString = newValue?.string } }
    open var preferredMaxLayoutWidth: CGFloat = 0 { didSet { invalidateIntrinsicContentSize() } }
    open var maximumNumberOfLines = 1 { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    open var allowsDefaultTighteningForTruncation = false
    open var allowsEditingTextAttributes = false
    open var importsGraphics = false
    open var isAutomaticTextCompletionEnabled = false
    open var allowsCharacterPickerTouchBarItem = false
    open var lineBreakStrategy: Int = 0

    /// The Larkspur field while the text can be edited.
    var field: TextField? { inner as? TextField }
    var isSecure: Bool { false }
    override func setUp() { rebuild() }
    func rebuild() {
        if textCell.isEditable {
            guard field == nil else { field?.isEnabled = isEnabled; return }
            let f = TextField(stringValue, placeholder: placeholderString ?? "", isSecure: isSecure, font: (font ?? .systemFont(ofSize: 13)).kit, isPlain: !isBezeled)
            f.isEnabled = isEnabled
            f.onChange = { [unowned self] text in
                textCell.objectValue = text
                if !editing { editing = true; notify(NSControl.textDidBeginEditingNotification, delegate?.controlTextDidBeginEditing) }
                notify(NSControl.textDidChangeNotification, delegate?.controlTextDidChange)
                if isContinuous { sendAction(action, to: target) }
            }
            f.onSubmit = { [unowned self] _ in
                if commandByDelegate("insertNewline:") { return true }
                endEditing(sendAction: true)
                return true
            }
            f.onCancel = { [unowned self] in commandByDelegate("cancelOperation:") }
            f.onKey = { [unowned self] e in
                guard let command = KeyBindings.command(for: NSEvent.key(e, down: true, window: window)) else { return false }
                if command.name == "insertNewline:" || command.name == "cancelOperation:" { return false }
                return commandByDelegate(command.name)
            }
            f.onFocus = { [unowned self] focused in if !focused { endEditing(sendAction: textCell.sendsActionOnEndEditing || editing) } }
            inner = f
        } else {
            inner = nil
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }
    private var editing = false
    private func endEditing(sendAction send: Bool) {
        let was = editing
        editing = false
        if let f = field, let fmt = formatter {
            if let obj = NSCell.value(of: f.text, by: fmt) { textCell.objectValue = obj }
        }
        if was { notify(NSControl.textDidEndEditingNotification, delegate?.controlTextDidEndEditing) }
        if send { sendAction(action, to: target) }
    }
    /// Lets the delegate handle a command such as Return or an arrow; true if it did.
    private func commandByDelegate(_ name: String) -> Bool {
        guard let delegate else { return false }
        return delegate.control(self, textView: fieldEditor, doCommandBy: Selector(name))
    }
    /// What the delegate is told edits the text: a stand-in for AppKit's field editor.
    lazy var fieldEditor: NSTextView = { let t = NSTextView(frame: .zero); t.isFieldEditor = true; t.fieldOwner = self; return t }()
    open override func currentEditor() -> NSText? { field?.isFocused == true ? fieldEditor : nil }
    func notify(_ name: Notification.Name, _ call: ((Notification) -> Void)?) {
        let n = Notification(name: name, object: self, userInfo: ["NSFieldEditor": fieldEditor])
        call?(n)
        NotificationCenter.default.post(n)
    }
    override func cellChanged() {
        super.cellChanged()
        if let f = field {
            if f.text != stringValue { f.text = stringValue }
            f.isEnabled = isEnabled
        }
        invalidateIntrinsicContentSize()
    }
    open override var font: NSFont? { didSet { if let f = field { inner = nil; _ = f; rebuild() } } }
    open func selectText(_ sender: Any?) { _ = window?.makeFirstResponder(self); field?.selectAll() }
    open override var acceptsFirstResponder: Bool { field != nil && isEnabled }
    open override func becomeFirstResponder() -> Bool { notify(NSControl.textDidBeginEditingNotification, nil); return true }
    open func textShouldBeginEditing(_ text: NSText) -> Bool { delegate?.control(self, textShouldBeginEditing: text) ?? true }
    open func textShouldEndEditing(_ text: NSText) -> Bool { delegate?.control(self, textShouldEndEditing: text) ?? true }

    open override var intrinsicContentSize: NSSize {
        if let field { let s = field.naturalSize(forWidth: nil); return NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(s.height)) }
        let width: CGFloat? = cell?.wraps == true || maximumNumberOfLines != 1 ? (preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : (frame.width > 4 ? frame.width - 4 : nil)) : nil
        let layout = labelLayout(width: width)
        return NSSize(width: ceil(CGFloat(layout.width)) + 4, height: ceil(CGFloat(layout.height)) + (isBezeled ? 6 : 0))
    }
    open override var firstBaselineOffsetFromTop: CGFloat { CGFloat(labelLayout(width: nil).baseline) + (isBezeled ? 3 : 0) }
    open override var lastBaselineOffsetFromBottom: CGFloat { let l = labelLayout(width: nil); return CGFloat(l.height - l.baseline) }
    private func labelLayout(width: CGFloat?) -> TextLayout {
        let text = NSMutableAttributedString(attributedString: attributedStringValue)
        let whole = NSRange(location: 0, length: text.length)
        if text.length == 0 { return AttributedLayout.make(NSAttributedString(string: " ", attributes: [.font: font ?? .systemFont(ofSize: 13)]), width: width) }
        if text.attribute(.font, at: 0, effectiveRange: nil) == nil { text.addAttribute(.font, value: font ?? .systemFont(ofSize: 13), range: whole) }
        // On one line the text is placed by draw(_:) for its alignment; laid out unwrapped it has no width to align in.
        return AttributedLayout.make(text, width: width, defaultColor: isEnabled ? (textColor ?? .labelColor) : .disabledControlTextColor, alignment: width == nil ? .left : alignment)
    }
    open override func draw(_ dirtyRect: NSRect) {
        guard field == nil else { return }
        let r = bounds
        if drawsBackground, let bg = backgroundColor { bg.setFill(); NSRectFill(r) }
        if isBordered { NSColor.separatorColor.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke() }
        let wraps = cell?.wraps == true || maximumNumberOfLines != 1
        let layout = labelLayout(width: wraps ? max(1, r.width - 4) : nil)
        var x = r.minX + 2
        if !wraps {
            switch alignment {
            case .center: x = r.midX - CGFloat(layout.width) / 2
            case .right: x = r.maxX - 2 - CGFloat(layout.width)
            default: break
            }
            if CGFloat(layout.width) > r.width - 4 {
                // Cut off at the end, as a single line would be.
                let font = (attributedStringValue.length > 0 ? attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil) ?? self.font ?? .systemFont(ofSize: 13)
                let single = TextLayout(stringValue, font: font.kit, color: (isEnabled ? (textColor ?? .labelColor) : .disabledControlTextColor).kit, alignment: alignment.kit, maxLines: 1, maxWidth: Double(max(1, r.width - 4)))
                Drawing.text(single, at: NSPoint(x: r.minX + 2, y: isFlipped ? r.minY + (isBezeled ? 3 : 0) : r.maxY - (isBezeled ? 3 : 0)))
                return
            }
        }
        let top = isBezeled ? CGFloat(3) : 0
        Drawing.text(layout, in: NSRect(x: x, y: isFlipped ? r.minY + top : r.minY, width: max(r.width, CGFloat(layout.width)), height: r.height - top))
    }
    open override func mouseDown(with event: NSEvent) {
        // A label passes the click on, as one in a table row does.
        super.mouseDown(with: event)
    }
}
/// Marks views that take typed text; nothing more is needed on Larkspur.
public protocol NSTextInputClient_ {}
public protocol NSTextInputClient {}

open class NSSecureTextField: NSTextField, @unchecked Sendable {
    override var isSecure: Bool { true }
    override func makeCell() -> NSCell { let c = NSSecureTextFieldCell(); c.isEditable = true; c.isSelectable = true; c.isBezeled = true; return c }
}

open class NSSearchField: NSTextField, @unchecked Sendable {
    open var recentSearches: [String] = []
    open var recentsAutosaveName: String?
    open var sendsWholeSearchString = false
    open var sendsSearchStringImmediately = false
    open var maximumRecents = 10
    open var searchMenuTemplate: NSMenu?
    open var centersPlaceholder = false
    open var searchTextBounds: NSRect { bounds }
    override func makeCell() -> NSCell { let c = NSSearchFieldCell(); c.isEditable = true; c.isSelectable = true; c.isBezeled = true; c.placeholderString = "Search"; return c }
    override func setUp() { super.setUp(); isContinuous = true }
}
public protocol NSSearchFieldDelegate: NSTextFieldDelegate {
    func searchFieldDidStartSearching(_ sender: NSSearchField)
    func searchFieldDidEndSearching(_ sender: NSSearchField)
}
extension NSSearchFieldDelegate {
    public func searchFieldDidStartSearching(_ sender: NSSearchField) {}
    public func searchFieldDidEndSearching(_ sender: NSSearchField) {}
}

open class NSComboBox: NSTextField, @unchecked Sendable {
    open var usesDataSource = false
    open var hasVerticalScroller = true
    open var numberOfVisibleItems = 5
    open var completes = false
    open var isButtonBordered = true
    public private(set) var objectValues: [Any] = []
    open func addItem(withObjectValue o: Any) { objectValues.append(o) }
    open func addItems(withObjectValues os: [Any]) { objectValues += os }
    open func removeAllItems() { objectValues = [] }
    open func removeItem(at i: Int) { objectValues.remove(at: i) }
    open var numberOfItems: Int { objectValues.count }
    open func itemObjectValue(at i: Int) -> Any { objectValues[i] }
    open var indexOfSelectedItem: Int { objectValues.firstIndex { "\($0)" == stringValue } ?? -1 }
    open func selectItem(at i: Int) { if objectValues.indices.contains(i) { stringValue = "\(objectValues[i])" } }
    open func selectItem(withObjectValue o: Any?) { stringValue = o.map { "\($0)" } ?? "" }
    open func reloadData() {}
    open func noteNumberOfItemsChanged() {}
    open func scrollItemAtIndexToTop(_ i: Int) {}
    open override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for o in objectValues { let item = NSMenuItem(title: "\(o)", action: nil, keyEquivalent: ""); menu.addItem(item) }
        _ = menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }
}

// MARK: Sliders, pop-ups and the like

open class NSSlider: NSControl, @unchecked Sendable {
    public enum SliderType: UInt, Sendable { case linear, circular }
    public enum TickMarkPosition: UInt, Sendable { case below, above, leading, trailing }
    override func makeCell() -> NSCell { let c = NSSliderCell(); c.doubleValue = 0; c.isContinuous = true; return c }
    var sliderCell: NSSliderCell { cell as! NSSliderCell }
    public convenience init(value: Double, minValue: Double, maxValue: Double, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        (self.minValue, self.maxValue) = (minValue, maxValue)
        doubleValue = value
        (self.target, self.action) = (target, action)
    }
    open var minValue: Double { get { sliderCell.minValue } set { sliderCell.minValue = newValue; rebuild() } }
    open var maxValue: Double { get { sliderCell.maxValue } set { sliderCell.maxValue = newValue; rebuild() } }
    open var numberOfTickMarks: Int { get { sliderCell.numberOfTickMarks } set { sliderCell.numberOfTickMarks = newValue; rebuild() } }
    open var allowsTickMarkValuesOnly: Bool { get { sliderCell.allowsTickMarkValuesOnly } set { sliderCell.allowsTickMarkValuesOnly = newValue; rebuild() } }
    open var tickMarkPosition = TickMarkPosition.below
    open var sliderType = SliderType.linear
    open var isVertical = false
    open var altIncrementValue = 0.0
    open var trackFillColor: NSColor?
    open var knobThickness: CGFloat { 20 }
    open func tickMarkValue(at i: Int) -> Double { numberOfTickMarks > 1 ? minValue + (maxValue - minValue) * Double(i) / Double(numberOfTickMarks - 1) : minValue }
    override func setUp() { rebuild() }
    private func rebuild() {
        let range = minValue...max(minValue + 1e-9, maxValue)
        let step = allowsTickMarkValuesOnly && numberOfTickMarks > 1 ? (maxValue - minValue) / Double(numberOfTickMarks - 1) : 0
        let s = Slider(min(max(doubleValue, range.lowerBound), range.upperBound), in: range, step: step, showsTicks: numberOfTickMarks > 0) { [unowned self] v in
            sliderCell.doubleValue = v
            sendAction(action, to: target)
        }
        s.isEnabled = isEnabled
        inner = s
    }
    override func cellChanged() { super.cellChanged(); if let s = inner as? Slider, s.value != doubleValue { s.set(doubleValue) } }
    open override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 22) }
}

open class NSPopUpButton: NSButton, @unchecked Sendable {
    public static let willPopUpNotification = Notification.Name("NSPopUpButtonWillPopUpNotification")
    open var menu_: NSMenu?
    open override var menu: NSMenu? { get { menuStore } set { menuStore = newValue; refresh() } }
    private var menuStore: NSMenu? = NSMenu()
    open var pullsDown = false { didSet { refresh() } }
    open var autoenablesItems = true
    open var preferredEdge = NSRectEdge.maxY
    public private(set) var indexOfSelectedItem = -1

    public convenience init(frame: NSRect, pullsDown: Bool) { self.init(frame: frame); self.pullsDown = pullsDown }
    override func makeCell() -> NSCell { let c = NSPopUpButtonCell(); c.isBordered = true; return c }
    override func rebuild() {
        guard !(inner is PopUpButton) else { return }
        let p = PopUpButton([], selected: 0) { [unowned self] i in choose(i) }
        inner = p
        refresh()
    }
    private var items: [NSMenuItem] { menuStore?.items ?? [] }
    open var itemArray: [NSMenuItem] { items }
    open var numberOfItems: Int { items.count }
    open var itemTitles: [String] { items.map(\.title) }
    open var selectedItem: NSMenuItem? { items.indices.contains(indexOfSelectedItem) ? items[indexOfSelectedItem] : nil }
    open var titleOfSelectedItem: String? { selectedItem?.title }
    open var selectedTag: Int { selectedItem?.tag ?? -1 }
    open var lastItem: NSMenuItem? { items.last }
    open override var title: String { get { pullsDown ? (items.first?.title ?? "") : (selectedItem?.title ?? "") } set { setTitle(newValue) } }
    open func setTitle(_ s: String) { if let i = items.firstIndex(where: { $0.title == s }) { selectItem(at: i) } else if !pullsDown { addItem(withTitle: s); selectItem(at: items.count - 1) } }
    open func addItem(withTitle t: String) { menuStore?.addItem(NSMenuItem(title: t, action: nil, keyEquivalent: "")); refresh() }
    open func addItems(withTitles ts: [String]) { for t in ts { menuStore?.addItem(NSMenuItem(title: t, action: nil, keyEquivalent: "")) }; refresh() }
    open func insertItem(withTitle t: String, at i: Int) { menuStore?.insertItem(NSMenuItem(title: t, action: nil, keyEquivalent: ""), at: i); refresh() }
    open func removeItem(withTitle t: String) { if let i = items.firstIndex(where: { $0.title == t }) { removeItem(at: i) } }
    open func removeItem(at i: Int) { menuStore?.removeItem(at: i); if indexOfSelectedItem >= items.count { indexOfSelectedItem = items.count - 1 }; refresh() }
    open func removeAllItems() { menuStore?.removeAllItems(); indexOfSelectedItem = -1; refresh() }
    open func item(at i: Int) -> NSMenuItem? { menuStore?.item(at: i) }
    open func item(withTitle t: String) -> NSMenuItem? { menuStore?.item(withTitle: t) }
    open func itemTitle(at i: Int) -> String { item(at: i)?.title ?? "" }
    open func index(of item: NSMenuItem) -> Int { menuStore?.index(of: item) ?? -1 }
    open func indexOfItem(withTitle t: String) -> Int { menuStore?.indexOfItem(withTitle: t) ?? -1 }
    open func indexOfItem(withTag t: Int) -> Int { menuStore?.indexOfItem(withTag: t) ?? -1 }
    open func indexOfItem(withRepresentedObject o: Any?) -> Int { menuStore?.indexOfItem(withRepresentedObject: o) ?? -1 }
    open func select(_ item: NSMenuItem?) { selectItem(at: item.map { index(of: $0) } ?? -1) }
    open func selectItem(at i: Int) { indexOfSelectedItem = items.indices.contains(i) ? i : -1; for (k, it) in items.enumerated() where !pullsDown { it.state = k == indexOfSelectedItem ? .on : .off }; refresh() }
    open func selectItem(withTitle t: String) { selectItem(at: indexOfItem(withTitle: t)) }
    @discardableResult open func selectItem(withTag t: Int) -> Bool { let i = indexOfItem(withTag: t); selectItem(at: i); return i >= 0 }
    open func synchronizeTitleAndSelectedItem() { refresh() }
    open override var objectValue: Any? { get { NSNumber(value: indexOfSelectedItem) } set { selectItem(at: (newValue as? NSNumber)?.intValue ?? (newValue as? Int) ?? -1) } }
    open override var integerValue: Int { get { indexOfSelectedItem } set { selectItem(at: newValue) } }
    /// Brings Larkspur's pop-up up to date with the menu.
    func refresh() {
        guard let p = inner as? PopUpButton else { return }
        let visible = items.filter { !$0.isSeparatorItem && !$0.isHidden }
        if pullsDown {
            p.choices = [items.first?.title ?? ""]
            p.selected = 0
        } else {
            p.choices = visible.map(\.title)
            if let sel = selectedItem, let i = visible.firstIndex(where: { $0 === sel }) { p.selected = i } else if indexOfSelectedItem < 0, !visible.isEmpty { indexOfSelectedItem = items.firstIndex { $0 === visible[0] } ?? 0; p.selected = 0 }
        }
        p.isEnabled = isEnabled
        invalidateIntrinsicContentSize()
    }
    private func choose(_ i: Int) {
        let visible = items.filter { !$0.isSeparatorItem && !$0.isHidden }
        guard visible.indices.contains(i) else { return }
        let item = visible[i]
        if !pullsDown { selectItem(at: index(of: item)) }
        if let a = item.action { NSApp.sendAction(a, to: item.target, from: item) }
        sendAction(action, to: target)
    }
    open override func mouseDown(with event: NSEvent) {
        NotificationCenter.default.post(name: NSPopUpButton.willPopUpNotification, object: self)
        guard pullsDown, let menu = menuStore else { return super.mouseDown(with: event) }
        let shown = NSMenu(); for it in items.dropFirst() { shown.addItem(it.copy() as! NSMenuItem) }
        _ = shown.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height : 0), in: self)
        _ = menu
    }
}
public enum NSRectEdge: UInt, Sendable { case minX, minY, maxX, maxY }

open class NSSegmentedControl: NSControl, @unchecked Sendable {
    public enum TrackingMode: UInt, Sendable { case selectOne, selectAny, momentary, momentaryAccelerator }
    public enum Style: Int, Sendable { case automatic, rounded, roundRect, texturedSquare, smallSquare, separated, texturedRounded, capsule }
    public enum Distribution: Int, Sendable { case fit, fill, fillEqually, fillProportionally }
    override func makeCell() -> NSCell { NSSegmentedCell() }
    private var labels: [String] = []
    private var images: [NSImage?] = []
    private var enabled: [Bool] = []
    private var selected: Set<Int> = []
    private var tags: [Int] = []
    private var menus: [NSMenu?] = []
    open var trackingMode = TrackingMode.selectOne
    open var segmentStyle = Style.automatic
    open var segmentDistribution = Distribution.fit
    open var selectedSegmentBezelColor: NSColor?
    /// For views made of a segmented control, such as tab views.
    var onSelect: ((Int) -> Void)?
    public convenience init(labels: [String], trackingMode: TrackingMode, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        segmentCount = labels.count
        for (i, l) in labels.enumerated() { setLabel(l, forSegment: i) }
        self.trackingMode = trackingMode
        (self.target, self.action) = (target, action)
    }
    public convenience init(images: [NSImage], trackingMode: TrackingMode, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        segmentCount = images.count
        for (i, im) in images.enumerated() { setImage(im, forSegment: i) }
        self.trackingMode = trackingMode
        (self.target, self.action) = (target, action)
    }
    open var segmentCount: Int {
        get { labels.count }
        set {
            labels = Array(labels.prefix(newValue)) + Array(repeating: "", count: max(0, newValue - labels.count))
            images = Array(images.prefix(newValue)) + Array(repeating: nil, count: max(0, newValue - images.count))
            enabled = Array(enabled.prefix(newValue)) + Array(repeating: true, count: max(0, newValue - enabled.count))
            tags = Array(tags.prefix(newValue)) + Array(repeating: 0, count: max(0, newValue - tags.count))
            menus = Array(menus.prefix(newValue)) + Array(repeating: nil, count: max(0, newValue - menus.count))
            rebuild()
        }
    }
    open var selectedSegment: Int {
        get { selected.min() ?? -1 }
        set { selected = newValue >= 0 ? [newValue] : []; if let s = inner as? SegmentedControl, newValue >= 0, s.selected != newValue { s.select(newValue) } }
    }
    open var indexOfSelectedItem: Int { selectedSegment }
    open func setLabel(_ l: String, forSegment i: Int) { guard labels.indices.contains(i) else { return }; labels[i] = l; rebuild() }
    open func label(forSegment i: Int) -> String? { labels.indices.contains(i) ? labels[i] : nil }
    open func setImage(_ im: NSImage?, forSegment i: Int) { guard images.indices.contains(i) else { return }; images[i] = im; rebuild() }
    open func image(forSegment i: Int) -> NSImage? { images.indices.contains(i) ? images[i] : nil }
    open func setEnabled(_ on: Bool, forSegment i: Int) { if enabled.indices.contains(i) { enabled[i] = on } }
    open func isEnabled(forSegment i: Int) -> Bool { enabled.indices.contains(i) ? enabled[i] : false }
    open func setSelected(_ on: Bool, forSegment i: Int) { if on { if trackingMode == .selectOne { selected = [i] } else { selected.insert(i) } } else { selected.remove(i) }; if on, let s = inner as? SegmentedControl, trackingMode == .selectOne { s.select(i) } }
    open func isSelected(forSegment i: Int) -> Bool { selected.contains(i) }
    open func setTag(_ t: Int, forSegment i: Int) { if tags.indices.contains(i) { tags[i] = t } }
    open func tag(forSegment i: Int) -> Int { tags.indices.contains(i) ? tags[i] : 0 }
    open func setMenu(_ m: NSMenu?, forSegment i: Int) { if menus.indices.contains(i) { menus[i] = m } }
    open func menu(forSegment i: Int) -> NSMenu? { menus.indices.contains(i) ? menus[i] : nil }
    open func setWidth(_ w: CGFloat, forSegment i: Int) {}
    open func width(forSegment i: Int) -> CGFloat { 0 }
    open func setToolTip(_ t: String?, forSegment i: Int) {}
    open func setImageScaling(_ s: NSImageScaling, forSegment i: Int) {}
    open func setAlignment(_ a: NSTextAlignment, forSegment i: Int) {}
    open func selectSegment(withTag t: Int) -> Bool { if let i = tags.firstIndex(of: t) { selectedSegment = i; return true }; return false }
    private func rebuild() {
        let titles = labels.enumerated().map { i, l in l.isEmpty ? (images[i]?.accessibilityDescription ?? images[i]?.name ?? "\(i + 1)") : l }
        let s = SegmentedControl(titles, selected: max(0, selectedSegment)) { [unowned self] i in
            if trackingMode == .selectAny { if selected.contains(i) { selected.remove(i) } else { selected.insert(i) } } else { selected = [i] }
            if let m = menus[i] { _ = m.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: self) }
            onSelect?(i)
            sendAction(action, to: target)
        }
        s.isEnabled = isEnabled
        inner = s
    }
}

open class NSProgressIndicator: NSView, @unchecked Sendable {
    public enum Style: UInt, Sendable { case bar, spinning }
    open var style = Style.bar { didSet { rebuild() } }
    open var isIndeterminate = true { didSet { rebuild() } }
    open var isDisplayedWhenStopped = true { didSet { rebuild() } }
    open var doubleValue = 0.0 { didSet { (inner as? ProgressBar)?.value = isIndeterminate ? nil : (doubleValue - minValue) / max(1e-9, maxValue - minValue) } }
    open var minValue = 0.0, maxValue = 100.0
    open var controlSize = NSControl.ControlSize.regular
    open var usesThreadedAnimation = false
    open var isBezeled = true
    private var running = false
    private var inner: View? { didSet { oldValue?.removeFromSuperview(); if let inner { host.addSubview(inner); inner.frame = host.bounds } } }
    public override init(frame: NSRect) { super.init(frame: frame); rebuild() }
    public required init?(coder: NSCoder) { super.init(coder: coder); rebuild() }
    override func syncHostFrame() { super.syncHostFrame(); inner?.frame = host.bounds }
    private func rebuild() {
        if style == .spinning { inner = running || isDisplayedWhenStopped && false ? Spinner() : nil }
        else { let p = ProgressBar(isIndeterminate ? nil : (doubleValue - minValue) / max(1e-9, maxValue - minValue)); inner = isIndeterminate && !running && !isDisplayedWhenStopped ? nil : p }
    }
    open func startAnimation(_ sender: Any?) { running = true; rebuild() }
    open func stopAnimation(_ sender: Any?) { running = false; rebuild() }
    open func increment(by delta: Double) { doubleValue += delta }
    open func sizeToFit() { setFrameSize(intrinsicContentSize) }
    open override var intrinsicContentSize: NSSize { style == .spinning ? NSSize(width: 16, height: 16) : NSSize(width: NSView.noIntrinsicMetric, height: 6) }
}

open class NSImageView: NSControl, @unchecked Sendable {
    public enum FrameStyle: UInt, Sendable { case none, photo, grayBezel, groove, button }
    override func makeCell() -> NSCell { NSImageCell() }
    public convenience init(image: NSImage) { self.init(frame: NSRect(origin: .zero, size: image.size)); self.image = image }
    open var image: NSImage? { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    open var imageScaling = NSImageScaling.scaleProportionallyDown { didSet { needsDisplay = true } }
    open var imageAlignment = NSImageAlignment.alignCenter
    open var imageFrameStyle = FrameStyle.none
    open var isEditable = false
    open var animates = true
    open var allowsCutCopyPaste = true
    open var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    open var symbolConfiguration: NSImage.SymbolConfiguration?
    open override var objectValue: Any? { get { image } set { image = newValue as? NSImage } }
    open override var intrinsicContentSize: NSSize { image?.size ?? NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    static func rect(for size: NSSize, in r: NSRect, scaling: NSImageScaling) -> NSRect {
        guard size.width > 0, size.height > 0 else { return r }
        switch scaling {
        case .scaleAxesIndependently: return r
        case .scaleNone: return NSRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height)
        case .scaleProportionallyDown, .scaleProportionallyUpOrDown:
            var s = min(r.width / size.width, r.height / size.height)
            if scaling == .scaleProportionallyDown { s = min(s, 1) }
            return NSRect(x: r.midX - size.width * s / 2, y: r.midY - size.height * s / 2, width: size.width * s, height: size.height * s)
        }
    }
    open override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        NSImage.tint = contentTintColor
        image.draw(in: NSImageView.rect(for: image.size, in: bounds, scaling: imageScaling), from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.5)
        NSImage.tint = nil
    }
}

open class NSBox: NSView, @unchecked Sendable {
    public enum BoxType: UInt, Sendable { case primary, secondary, separator, oldStyle, custom }
    public enum TitlePosition: UInt, Sendable { case noTitle, aboveTop, atTop, belowTop, aboveBottom, atBottom, belowBottom }
    open var boxType = BoxType.primary { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    open var title = "" { didSet { needsDisplay = true } }
    open var titlePosition = TitlePosition.atTop
    open var titleFont = NSFont.systemFont(ofSize: 11)
    open var borderWidth: CGFloat = 1
    open var cornerRadius: CGFloat = 6
    open var borderColor = NSColor.separatorColor
    open var fillColor = NSColor.clear
    open var isTransparent = false
    open var contentViewMargins = NSSize(width: 5, height: 5)
    open var contentView: NSView? {
        didSet { oldValue?.removeFromSuperview(); if let v = contentView { addSubview(v); v.frame = contentRect } }
    }
    var contentRect: NSRect { bounds.insetBy(dx: contentViewMargins.width, dy: contentViewMargins.height) }
    open override var intrinsicContentSize: NSSize {
        boxType == .separator ? (bounds.width >= bounds.height ? NSSize(width: NSView.noIntrinsicMetric, height: 1) : NSSize(width: 1, height: NSView.noIntrinsicMetric)) : super.intrinsicContentSize
    }
    open func sizeToFit() {}
    open override func draw(_ dirtyRect: NSRect) {
        guard !isTransparent else { return }
        let r = bounds
        switch boxType {
        case .separator:
            NSColor.separatorColor.setFill()
            if r.width >= r.height { NSRectFill(NSRect(x: r.minX, y: r.midY - 0.5, width: r.width, height: 1)) } else { NSRectFill(NSRect(x: r.midX - 0.5, y: r.minY, width: 1, height: r.height)) }
        case .custom:
            let path = NSBezierPath(roundedRect: r.insetBy(dx: borderWidth / 2, dy: borderWidth / 2), xRadius: cornerRadius, yRadius: cornerRadius)
            fillColor.setFill(); path.fill()
            if borderWidth > 0 { borderColor.setStroke(); path.lineWidth = borderWidth; path.stroke() }
        default:
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            NSColor.labelColor.withAlphaComponent(0.04).setFill(); path.fill()
            NSColor.separatorColor.setStroke(); path.stroke()
            if !title.isEmpty, titlePosition != .noTitle {
                (title as NSString).draw(at: NSPoint(x: 8, y: isFlipped ? 2 : r.maxY - 2), withAttributes: [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor])
            }
        }
    }
}

open class NSStepper: NSControl, @unchecked Sendable {
    open var minValue = 0.0, maxValue = 59.0, increment = 1.0
    open var valueWraps = true, autorepeat = true
    open override var intrinsicContentSize: NSSize { NSSize(width: 15, height: 22) }
    open override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.controlColor.setFill(); p.fill(); NSColor.separatorColor.setStroke(); p.stroke()
        NSBezierPath.strokeLine(from: NSPoint(x: r.minX + 2, y: r.midY), to: NSPoint(x: r.maxX - 2, y: r.midY))
    }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let up = isFlipped ? p.y < bounds.midY : p.y > bounds.midY
        var v = doubleValue + (up ? increment : -increment)
        if v > maxValue { v = valueWraps ? minValue : maxValue }
        if v < minValue { v = valueWraps ? maxValue : minValue }
        doubleValue = v
        sendAction(action, to: target)
    }
}

open class NSColorWell: NSControl, @unchecked Sendable {
    open var color = NSColor.black { didSet { needsDisplay = true } }
    open var isBordered = true
    open var isActive: Bool { false }
    open func activate(_ exclusive: Bool) {}
    open func deactivate() {}
    open override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 23) }
    open override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 4, yRadius: 4)
        color.setFill(); p.fill(); NSColor.separatorColor.setStroke(); p.stroke()
    }
}

open class NSLevelIndicator: NSControl, @unchecked Sendable {
    public enum Style: UInt, Sendable { case relevancy, continuousCapacity, discreteCapacity, rating }
    open var levelIndicatorStyle = Style.continuousCapacity
    open var minValue = 0.0, maxValue = 1.0, warningValue = 0.0, criticalValue = 0.0
    open override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 2)
        NSColor.separatorColor.setFill(); NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
        let f = CGFloat((doubleValue - minValue) / max(1e-9, maxValue - minValue))
        NSColor.controlAccentColor.setFill(); NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: r.width * max(0, min(1, f)), height: r.height), xRadius: 3, yRadius: 3).fill()
    }
}

open class NSDatePicker: NSControl, @unchecked Sendable {
    public enum Style: UInt, Sendable { case textFieldAndStepper, clockAndCalendar, textField }
    public struct ElementFlags: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let hourMinute = ElementFlags(rawValue: 0xc), hourMinuteSecond = ElementFlags(rawValue: 0xe), yearMonthDay = ElementFlags(rawValue: 0xe0), yearMonth = ElementFlags(rawValue: 0xc0) }
    open var dateValue = Date() { didSet { needsDisplay = true } }
    open var datePickerStyle = Style.textFieldAndStepper
    open var datePickerElements: ElementFlags = .yearMonthDay
    open var minDate: Date?, maxDate: Date?
    open var timeZone: TimeZone?
    open var calendar: Calendar?
    open var locale: Locale?
    open var isBezeled = true, drawsBackground = false
    open override var objectValue: Any? { get { dateValue } set { if let d = newValue as? Date { dateValue = d } } }
    open override var intrinsicContentSize: NSSize { NSSize(width: 110, height: 22) }
    open override func draw(_ dirtyRect: NSRect) {
        let f = DateFormatter()
        f.dateStyle = datePickerElements.contains(.yearMonth) ? .medium : .none
        f.timeStyle = datePickerElements.contains(.hourMinute) ? .short : .none
        (f.string(from: dateValue) as NSString).draw(at: NSPoint(x: 4, y: isFlipped ? 3 : bounds.maxY - 3), withAttributes: [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
    }
}

open class NSPathControl: NSControl, @unchecked Sendable {
    open var url: URL? { didSet { needsDisplay = true } }
    open var pathStyle = 0
    open override func draw(_ dirtyRect: NSRect) {
        ((url?.path ?? "") as NSString).draw(at: NSPoint(x: 2, y: isFlipped ? 2 : bounds.maxY - 2), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
    }
}

open class NSSwitch: NSControl, @unchecked Sendable {
    open var state = NSControl.StateValue.off { didSet { (inner as? Switch)?.isOn = state == .on } }
    override func setUp() {
        let s = Switch(isOn: state == .on) { [unowned self] on in state = on ? .on : .off; sendAction(action, to: target) }
        inner = s
    }
}
