import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Attributed text that tells its layout managers when it changes.
open class NSTextStorage: NSMutableAttributedString {
    public struct EditActions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let editedAttributes = EditActions(rawValue: 1), editedCharacters = EditActions(rawValue: 2) }
    public static let willProcessEditingNotification = Notification.Name("NSTextStorageWillProcessEditingNotification")
    public static let didProcessEditingNotification = Notification.Name("NSTextStorageDidProcessEditingNotification")
    open weak var delegate: NSTextStorageDelegate?
    public private(set) var layoutManagers: [NSLayoutManager] = []
    public private(set) var editedMask: EditActions = []
    public private(set) var editedRange = NSRange(location: NSNotFound, length: 0)
    public private(set) var changeInLength = 0
    private var depth = 0
    /// Set while the text view itself changes the text, so it is not told again.
    var quiet = false
    public convenience init() { self.init(string: "") }
    open var fixesAttributesLazily: Bool { false }
    open var font: NSFont? { get { length > 0 ? attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil } set { if let f = newValue { addAttribute(.font, value: f, range: NSRange(location: 0, length: length)) } } }
    open var foregroundColor: NSColor? { get { length > 0 ? attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil } set { if let c = newValue { addAttribute(.foregroundColor, value: c, range: NSRange(location: 0, length: length)) } } }
    open func addLayoutManager(_ m: NSLayoutManager) { layoutManagers.append(m); m.textStorage = self }
    open func removeLayoutManager(_ m: NSLayoutManager) { layoutManagers.removeAll { $0 === m } }
    open func edited(_ mask: EditActions, range: NSRange, changeInLength delta: Int) {
        editedMask.formUnion(mask)
        editedRange = editedRange.location == NSNotFound ? NSRange(location: range.location, length: range.length + delta) : NSUnionRange(editedRange, NSRange(location: range.location, length: range.length + delta))
        changeInLength += delta
        if depth == 0 { processEditing() }
    }
    open func processEditing() {
        delegate?.textStorage(self, willProcessEditing: editedMask, range: editedRange, changeInLength: changeInLength)
        NotificationCenter.default.post(name: NSTextStorage.willProcessEditingNotification, object: self)
        delegate?.textStorage(self, didProcessEditing: editedMask, range: editedRange, changeInLength: changeInLength)
        NotificationCenter.default.post(name: NSTextStorage.didProcessEditingNotification, object: self)
        let chars = editedMask.contains(.editedCharacters)
        (editedMask, editedRange, changeInLength) = ([], NSRange(location: NSNotFound, length: 0), 0)
        if !quiet { for m in layoutManagers { m.storageChanged(characters: chars) } }
    }
    open override func beginEditing() { depth += 1; super.beginEditing() }
    open override func endEditing() { super.endEditing(); depth -= 1; if depth == 0, !editedMask.isEmpty { processEditing() } }

    open override func replaceCharacters(in range: NSRange, with str: String) {
        super.replaceCharacters(in: range, with: str)
        edited(.editedCharacters, range: range, changeInLength: (str as NSString).length - range.length)
    }
    open override func replaceCharacters(in range: NSRange, with str: NSAttributedString) {
        beginEditing(); super.replaceCharacters(in: range, with: str); edited([.editedCharacters, .editedAttributes], range: range, changeInLength: str.length - range.length); endEditing()
    }
    open override func setAttributes(_ attrs: [NSAttributedString.Key: Any]?, range: NSRange) {
        super.setAttributes(attrs, range: range); edited(.editedAttributes, range: range, changeInLength: 0)
    }
    open override func addAttribute(_ name: NSAttributedString.Key, value: Any, range: NSRange) {
        super.addAttribute(name, value: value, range: range); edited(.editedAttributes, range: range, changeInLength: 0)
    }
    open override func addAttributes(_ attrs: [NSAttributedString.Key: Any], range: NSRange) {
        super.addAttributes(attrs, range: range); edited(.editedAttributes, range: range, changeInLength: 0)
    }
    open override func removeAttribute(_ name: NSAttributedString.Key, range: NSRange) {
        super.removeAttribute(name, range: range); edited(.editedAttributes, range: range, changeInLength: 0)
    }
    open override func setAttributedString(_ s: NSAttributedString) {
        let old = length
        beginEditing(); super.setAttributedString(s); edited([.editedCharacters, .editedAttributes], range: NSRange(location: 0, length: old), changeInLength: s.length - old); endEditing()
    }
    open override func append(_ s: NSAttributedString) {
        let at = length
        beginEditing(); super.append(s); edited([.editedCharacters, .editedAttributes], range: NSRange(location: at, length: 0), changeInLength: s.length); endEditing()
    }
    open override func insert(_ s: NSAttributedString, at loc: Int) {
        beginEditing(); super.insert(s, at: loc); edited([.editedCharacters, .editedAttributes], range: NSRange(location: loc, length: 0), changeInLength: s.length); endEditing()
    }
    open override func deleteCharacters(in range: NSRange) {
        beginEditing(); super.deleteCharacters(in: range); edited(.editedCharacters, range: range, changeInLength: -range.length); endEditing()
    }
}
public protocol NSTextStorageDelegate: AnyObject {
    func textStorage(_ s: NSTextStorage, willProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int)
    func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int)
}
extension NSTextStorageDelegate {
    public func textStorage(_ s: NSTextStorage, willProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int) {}
    public func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions, range: NSRange, changeInLength delta: Int) {}
}

open class NSTextContainer: NSObject, @unchecked Sendable {
    open var size: NSSize
    open var containerSize: NSSize { get { size } set { size = newValue } }
    open var widthTracksTextView = true
    open var heightTracksTextView = false
    open var lineFragmentPadding: CGFloat = 5
    open var maximumNumberOfLines = 0
    open var lineBreakMode = NSLineBreakMode.byWordWrapping
    open var exclusionPaths: [NSBezierPath] = []
    open weak var textView: NSTextView?
    open weak var layoutManager: NSLayoutManager?
    public init(size: NSSize) { self.size = size }
    public convenience init(containerSize: NSSize) { self.init(size: containerSize) }
    public convenience override init() { self.init(size: NSSize(width: 1e7, height: 1e7)) }
}

/// Where the text of a text view is: Larkspur's text view does the layout, this answers questions about it.
open class NSLayoutManager: NSObject, @unchecked Sendable {
    open weak var textStorage: NSTextStorage?
    public private(set) var textContainers: [NSTextContainer] = []
    open weak var delegate: AnyObject?
    open var allowsNonContiguousLayout = false
    open var showsInvisibleCharacters = false
    open var showsControlCharacters = false
    open var usesFontLeading = true
    open var backgroundLayoutEnabled = true
    open var defaultLineHeight: CGFloat { 16 }
    open func addTextContainer(_ c: NSTextContainer) { textContainers.append(c); c.layoutManager = self }
    open func removeTextContainer(at i: Int) { textContainers.remove(at: i) }
    var textView: NSTextView? { textContainers.first?.textView }
    func storageChanged(characters: Bool) { textView?.storageChanged() }
    open var numberOfGlyphs: Int { textStorage?.length ?? 0 }
    open func glyphRange(for c: NSTextContainer) -> NSRange { NSRange(location: 0, length: numberOfGlyphs) }
    open func glyphRange(forCharacterRange r: NSRange, actualCharacterRange: UnsafeMutablePointer<NSRange>?) -> NSRange { actualCharacterRange?.pointee = r; return r }
    open func characterRange(forGlyphRange r: NSRange, actualGlyphRange: UnsafeMutablePointer<NSRange>?) -> NSRange { actualGlyphRange?.pointee = r; return r }
    open func characterIndexForGlyph(at i: Int) -> Int { i }
    open func glyphIndexForCharacter(at i: Int) -> Int { i }
    open func ensureLayout(for c: NSTextContainer) {}
    open func ensureLayout(forCharacterRange r: NSRange) {}
    open func ensureLayout(forGlyphRange r: NSRange) {}
    open func invalidateLayout(forCharacterRange r: NSRange, actualCharacterRange: UnsafeMutablePointer<NSRange>?) {}
    open func invalidateDisplay(forCharacterRange r: NSRange) { textView?.needsDisplay = true }
    open func invalidateDisplay(forGlyphRange r: NSRange) { textView?.needsDisplay = true }
    open func usedRect(for c: NSTextContainer) -> NSRect {
        guard let t = c.textView ?? textView, let k = t.kit else { return .zero }
        let s = k.naturalSize(forWidth: Double(t.bounds.width))
        return NSRect(x: 0, y: 0, width: CGFloat(s.width), height: CGFloat(s.height))
    }
    /// The rectangle around a range of the text, in the text view's coordinates.
    open func boundingRect(forGlyphRange r: NSRange, in c: NSTextContainer) -> NSRect {
        guard let t = c.textView ?? textView, let k = t.kit else { return .zero }
        let a = k.caretRect(at: r.location), b = k.caretRect(at: r.location + r.length)
        let top = min(a.y, b.y), bottom = max(a.y + a.height, b.y + b.height)
        let rect = Rect(min(a.x, b.x), top, a.y == b.y ? abs(b.x - a.x) + 1 : Double(t.bounds.width), bottom - top)
        return t.rectFromHost(rect)
    }
    open func lineFragmentRect(forGlyphAt i: Int, effectiveRange: UnsafeMutablePointer<NSRange>?) -> NSRect {
        guard let t = textView, let k = t.kit else { return .zero }
        let c = k.caretRect(at: i)
        return t.rectFromHost(Rect(0, c.y, Double(t.bounds.width), c.height))
    }
    open func lineFragmentUsedRect(forGlyphAt i: Int, effectiveRange: UnsafeMutablePointer<NSRange>?) -> NSRect { lineFragmentRect(forGlyphAt: i, effectiveRange: effectiveRange) }
    open func location(forGlyphAt i: Int) -> NSPoint { .zero }
    open func glyphIndex(for p: NSPoint, in c: NSTextContainer) -> Int {
        guard let t = c.textView ?? textView, let k = t.kit else { return 0 }
        return k.offset(at: t.pointToHost(p))
    }
    open func characterIndex(for p: NSPoint, in c: NSTextContainer, fractionOfDistanceBetweenInsertionPoints f: UnsafeMutablePointer<CGFloat>?) -> Int { glyphIndex(for: p, in: c) }
    open func drawBackground(forGlyphRange r: NSRange, at p: NSPoint) {}
    open func drawGlyphs(forGlyphRange r: NSRange, at p: NSPoint) {}
    open func enumerateLineFragments(forGlyphRange r: NSRange, using block: (NSRect, NSRect, NSTextContainer, NSRange, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    open func addTemporaryAttribute(_ key: NSAttributedString.Key, value: Any, forCharacterRange r: NSRange) {}
    open func addTemporaryAttributes(_ attrs: [NSAttributedString.Key: Any], forCharacterRange r: NSRange) {}
    open func removeTemporaryAttribute(_ key: NSAttributedString.Key, forCharacterRange r: NSRange) {}
    open func setTemporaryAttributes(_ attrs: [NSAttributedString.Key: Any], forCharacterRange r: NSRange) {}
}

extension TextView {
    func caretRect(at offset: Int) -> Rect {
        let saved = selectedRange
        select(offset..<offset)
        let r = caretRect
        select(saved)
        return r
    }
    func offset(at p: Point) -> Int {
        textOffset(at: p)
    }
}

/// Text that can be shown and edited.
open class NSText: NSView, @unchecked Sendable {
    public static let didBeginEditingNotification = Notification.Name("NSTextDidBeginEditingNotification")
    public static let didEndEditingNotification = Notification.Name("NSTextDidEndEditingNotification")
    public static let didChangeNotification = Notification.Name("NSTextDidChangeNotification")
    public static let movementUserInfoKey = "NSTextMovement"
    public enum Movement: Int, Sendable { case other = 0, `return` = 0x10, tab = 0x11, backtab = 0x12, left = 0x13, right = 0x14, up = 0x15, down = 0x16, cancel = 0x17 }
    /// Made as itself, an NSText is a working text view on the Mac: here it holds one that
    /// fills it and does the work. Subclasses (NSTextView) do it themselves.
    private var plain: NSTextView?
    public override init(frame: NSRect) {
        super.init(frame: frame)
        if type(of: self) == NSText.self { makePlain() }
    }
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        if type(of: self) == NSText.self { makePlain() }
    }
    private func makePlain() {
        let t = NSTextView(frame: bounds)
        t.autoresizingMask = [.width, .height]
        addSubview(t)
        plain = t
    }
    open var string: String { get { plain?.string ?? "" } set { plain?.string = newValue } }
    open var isEditable = true { didSet { plain?.isEditable = isEditable } }
    open var isSelectable = true { didSet { plain?.isSelectable = isSelectable } }
    open var isRichText = true { didSet { plain?.isRichText = isRichText } }
    open var importsGraphics = false
    open var isFieldEditor = false
    open var usesFontPanel = true
    open var drawsBackground = true { didSet { plain?.drawsBackground = drawsBackground } }
    open var backgroundColor = NSColor.textBackgroundColor { didSet { plain?.backgroundColor = backgroundColor } }
    open var textColor: NSColor? { didSet { plain?.textColor = textColor } }
    open var font: NSFont? { didSet { plain?.font = font } }
    open var alignment = NSTextAlignment.natural { didSet { plain?.alignment = alignment } }
    open var baseWritingDirection = NSWritingDirection.natural
    open var maxSize = NSSize(width: 1e7, height: 1e7)
    open var minSize = NSSize.zero
    open var isVerticallyResizable = true
    open var isHorizontallyResizable = false
    open weak var delegate: AnyObject?
    open func selectAll_(_ sender: Any?) {}
    open func sizeToFit() { plain?.sizeToFit() }
    open func scrollRangeToVisible(_ r: NSRange) { plain?.scrollRangeToVisible(r) }
    open func replaceCharacters(in r: NSRange, with s: String) { plain?.replaceCharacters(in: r, with: s) }
    open func setTextColor(_ c: NSColor?, range: NSRange) { plain?.setTextColor(c, range: range) }
    open func setFont(_ f: NSFont, range: NSRange) { plain?.setFont(f, range: range) }
    open func checkSpelling(_ sender: Any?) {}
    open func showGuessPanel(_ sender: Any?) {}
    open func toggleRuler(_ sender: Any?) {}
    open func underline(_ sender: Any?) {}
    open func alignLeft(_ sender: Any?) { alignment = .left }
    open func alignCenter(_ sender: Any?) { alignment = .center }
    open func alignRight(_ sender: Any?) { alignment = .right }
    open func alignJustified(_ sender: Any?) { alignment = .justified }
}

public protocol NSTextDelegate: AnyObject {
    func textShouldBeginEditing(_ text: NSText) -> Bool
    func textShouldEndEditing(_ text: NSText) -> Bool
    func textDidBeginEditing(_ n: Notification)
    func textDidEndEditing(_ n: Notification)
    func textDidChange(_ n: Notification)
}
extension NSTextDelegate {
    public func textShouldBeginEditing(_ text: NSText) -> Bool { true }
    public func textShouldEndEditing(_ text: NSText) -> Bool { true }
    public func textDidBeginEditing(_ n: Notification) {}
    public func textDidEndEditing(_ n: Notification) {}
    public func textDidChange(_ n: Notification) {}
}
public protocol NSTextViewDelegate: NSTextDelegate {
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool
    func textViewDidChangeSelection(_ n: Notification)
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool
    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu?
    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange
    func textView(_ textView: NSTextView, completions words: [String], forPartialWordRange r: NSRange, indexOfSelectedItem i: UnsafeMutablePointer<Int>?) -> [String]
    func undoManager(for view: NSTextView) -> UndoManager?
}
extension NSTextViewDelegate {
    public func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool { true }
    public func textViewDidChangeSelection(_ n: Notification) {}
    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool { false }
    public func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool { false }
    public func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu? { menu }
    public func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange { new }
    public func textView(_ textView: NSTextView, completions words: [String], forPartialWordRange r: NSRange, indexOfSelectedItem i: UnsafeMutablePointer<Int>?) -> [String] { [] }
    public func undoManager(for view: NSTextView) -> UndoManager? { nil }
}

/// A text view on Larkspur's: plain text in one font and color. Attributes kept in the
/// text storage are kept, but not shown.
open class NSTextView: NSText, NSTextInputClient, NSUserInterfaceValidations, @unchecked Sendable {
    public static let didChangeSelectionNotification = Notification.Name("NSTextViewDidChangeSelectionNotification")
    public static let willChangeNotifyingTextViewNotification = Notification.Name("NSTextViewWillChangeNotifyingTextViewNotification")
    public enum SelectionGranularity: UInt, Sendable { case selectByCharacter, selectByWord, selectByParagraph }
    public enum SelectionAffinity: UInt, Sendable { case upstream, downstream }

    public private(set) var textStorage: NSTextStorage?
    public private(set) var layoutManager: NSLayoutManager?
    open var textContainer: NSTextContainer? { didSet { textContainer?.textView = self } }
    var kit: TextView? { kitView }
    private(set) var kitView: TextView?
    /// For the field editor of a text field: the field whose text this is.
    weak var fieldOwner: NSTextField?
    open var textContainerInset = NSSize(width: 0, height: 0) { didSet { kitView?.textInset = Size(Double(textContainerInset.width) + 5, Double(textContainerInset.height)) } }
    open var textContainerOrigin: NSPoint { NSPoint(x: textContainerInset.width, y: textContainerInset.height) }
    open var allowsUndo = true
    open var usesFindBar = false
    open var usesFindPanel = false
    open var isIncrementalSearchingEnabled = false
    open var isContinuousSpellCheckingEnabled = false
    open var isGrammarCheckingEnabled = false
    open var isAutomaticQuoteSubstitutionEnabled = false
    open var isAutomaticDashSubstitutionEnabled = false
    open var isAutomaticTextReplacementEnabled = false
    open var isAutomaticSpellingCorrectionEnabled = false
    open var isAutomaticLinkDetectionEnabled = false
    open var isAutomaticDataDetectionEnabled = false
    open var isAutomaticTextCompletionEnabled = false
    open var smartInsertDeleteEnabled = false
    open var enabledTextCheckingTypes: UInt64 = 0
    open var allowsImageEditing = false
    open var usesInspectorBar = false
    open var usesRuler = false
    open var isRulerVisible = false
    open var displaysLinkToolTips = true
    open var allowsDocumentBackgroundColorChange = false
    open var insertionPointColor = NSColor.textColor
    open var selectedTextAttributes: [NSAttributedString.Key: Any] = [:]
    open var markedTextAttributes: [NSAttributedString.Key: Any]?
    open var linkTextAttributes: [NSAttributedString.Key: Any]?
    open var typingAttributes: [NSAttributedString.Key: Any] = [:]
    open var defaultParagraphStyle: NSParagraphStyle?
    open var selectionGranularity = SelectionGranularity.selectByCharacter
    open var selectionAffinity = SelectionAffinity.downstream
    open var rangeForUserCompletion: NSRange { selectedRange() }
    open var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    open var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    open var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    open var textLayoutManager: AnyObject? { nil }
    open var stronglyReferencesTextStorage: Bool { true }

    public convenience init(frame: NSRect, textContainer: NSTextContainer?) {
        self.init(frame: frame)
        if let textContainer { self.textContainer = textContainer; textContainer.layoutManager?.textStorage.map { adopt($0) } }
    }
    public override init(frame: NSRect) {
        super.init(frame: frame)
        setUpText()
    }
    public required init?(coder: NSCoder) { super.init(coder: coder); setUpText() }
    public convenience init(usingTextLayoutManager: Bool) { self.init(frame: .zero) }
    open class func scrollableTextView() -> NSScrollView {
        let s = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        s.hasVerticalScroller = true
        let t = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        t.autoresizingMask = [.width]
        s.documentView = t
        return s
    }
    open class func scrollablePlainDocumentContentTextView() -> NSScrollView { let s = scrollableTextView(); (s.documentView as? NSTextView)?.isRichText = false; return s }
    open class func scrollableDocumentContentTextView() -> NSScrollView { scrollableTextView() }
    open class func fieldEditor() -> NSTextView { let t = NSTextView(frame: .zero); t.isFieldEditor = true; return t }

    private func setUpText() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: frame.width, height: 1e7))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        textStorage = storage
        layoutManager = manager
        textContainer = container
        let k = TextView("")
        k.textInset = Size(5, 0)
        k.onChange = { [weak self] text in self?.kitChanged(text) }
        k.onSelect = { [weak self] in self?.kitSelected() }
        k.onKey = { [weak self] e in self?.kitKey(e) ?? false }
        k.onFocus = { [weak self] focused in self?.kitFocus(focused) }
        kitView = k
        host.addSubview(k)
        k.frame = host.bounds
    }
    private func adopt(_ storage: NSTextStorage) {
        textStorage = storage
        layoutManager = storage.layoutManagers.first
        storageChanged()
    }
    override func syncHostFrame() {
        super.syncHostFrame()
        kitView?.frame = host.bounds
        if textContainer?.widthTracksTextView ?? true { textContainer?.size.width = frame.width }
        // The kit's text view wraps at the width it was last measured for, which a scroll view
        // does for it; one that stands alone is measured here as its size changes.
        if !(superview is NSClipView), let k = kitView { _ = k.naturalSize(forWidth: Double(frame.width)) }
    }
    override var kitFocusTarget: View { kitView ?? host }
    open override var acceptsFirstResponder: Bool { isSelectable || isEditable }
    open override var isFlipped: Bool { true }
    open override var isEditable: Bool { didSet { kitView?.allowsEditing = isEditable; kitView?.isEnabled = isEditable || isSelectable } }
    open override var isSelectable: Bool { didSet { kitView?.isEnabled = isEditable || isSelectable } }
    open override var font: NSFont? { get { fontStore } set { fontStore = newValue; if let f = newValue { kitView?.font = f.kit; textStorage?.quiet = true; textStorage?.font = f; textStorage?.quiet = false; typingAttributes[.font] = f }; fitHeight() } }
    private var fontStore: NSFont? = .systemFont(ofSize: 13)
    open override var drawsBackground: Bool { didSet { needsDisplay = true } }
    open override var backgroundColor: NSColor { didSet { needsDisplay = true } }
    open var isFieldEditor_: Bool { isFieldEditor }

    // MARK: The text

    open override var string: String {
        get { fieldOwner?.field?.text ?? kitView?.text ?? "" }
        set {
            if let owner = fieldOwner { owner.stringValue = newValue; return }
            guard let k = kitView else { return }
            setting = true
            k.text = newValue
            textStorage?.quiet = true
            textStorage?.setAttributedString(NSAttributedString(string: newValue, attributes: storageAttributes))
            textStorage?.quiet = false
            setting = false
            fitHeight()
        }
    }
    private var storageAttributes: [NSAttributedString.Key: Any] {
        var a = typingAttributes
        if a[.font] == nil { a[.font] = font ?? .systemFont(ofSize: 13) }
        return a
    }
    private var setting = false
    /// The storage changed: the app wrote into it.
    func storageChanged() {
        guard !setting, let k = kitView, let s = textStorage else { return }
        setting = true
        if k.text != s.string { k.text = s.string }
        if let f = s.font, f !== fontStore { fontStore = f; k.font = f.kit }
        setting = false
        fitHeight()
        needsDisplay = true
    }
    private func kitChanged(_ text: String) {
        guard !setting else { return }
        setting = true
        textStorage?.quiet = true
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: storageAttributes))
        textStorage?.quiet = false
        setting = false
        fitHeight()
        if !began { began = true; post(NSText.didBeginEditingNotification, (delegate as? NSTextDelegate)?.textDidBeginEditing) }
        post(NSText.didChangeNotification, (delegate as? NSTextDelegate)?.textDidChange)
        scrollRangeToVisible(selectedRange())
    }
    private var began = false
    private func kitSelected() {
        post(NSTextView.didChangeSelectionNotification, (delegate as? NSTextViewDelegate)?.textViewDidChangeSelection)
        scrollRangeToVisible(selectedRange())
    }
    private func kitFocus(_ focused: Bool) {
        if !focused, began {
            began = false
            post(NSText.didEndEditingNotification, (delegate as? NSTextDelegate)?.textDidEndEditing)
        }
    }
    /// Keys that a delegate may take as commands, as AppKit's key bindings make them.
    private func kitKey(_ e: KeyEvent) -> Bool {
        guard let d = delegate as? NSTextViewDelegate else { return false }
        let event = NSEvent.key(e, down: true, window: window)
        guard let command = KeyBindings.command(for: event) else { return false }
        return d.textView(self, doCommandBy: command)
    }
    func post(_ name: Notification.Name, _ call: ((Notification) -> Void)?) {
        let n = Notification(name: name, object: self)
        call?(n)
        NotificationCenter.default.post(n)
    }
    /// A text view in a scroll view grows with its text, as AppKit's does.
    func fitHeight() {
        guard isVerticallyResizable, let k = kitView, let clip = superview as? NSClipView else { return }
        let natural = CGFloat(k.naturalSize(forWidth: Double(frame.width)).height)
        let h = max(clip.bounds.height, min(maxSize.height, max(minSize.height, natural)))
        if abs(frame.height - h) > 0.5 { setFrameSize(NSSize(width: frame.width, height: h)) }
    }
    open override func viewDidMoveToSuperview() { fitHeight() }
    open override func resize(withOldSuperviewSize old: NSSize) { super.resize(withOldSuperviewSize: old); fitHeight() }

    open func selectedRange() -> NSRange {
        if let f = fieldOwner?.field { let r = f.selectedRange; return NSRange(location: r.lowerBound, length: r.count) }
        guard let r = kitView?.selectedRange else { return NSRange(location: 0, length: 0) }
        return NSRange(location: r.lowerBound, length: r.count)
    }
    open var selectedRanges: [NSValue] {
        get { [NSValue(range: selectedRange())] }
        set { if let r = newValue.first?.rangeValue { setSelectedRange(r) } }
    }
    open func setSelectedRange(_ r: NSRange) {
        let length = (string as NSString).length
        let lo = max(0, min(r.location, length)), hi = max(lo, min(r.location + r.length, length))
        if let f = fieldOwner?.field { f.select(lo..<hi); return }
        kitView?.select(lo..<hi)
    }
    open func setSelectedRange(_ r: NSRange, affinity: SelectionAffinity, stillSelecting: Bool) { setSelectedRange(r) }
    open func insertText(_ string: Any, replacementRange: NSRange) {
        let s = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        let r = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        guard shouldChangeText(in: r, replacementString: s) else { return }
        if let f = fieldOwner?.field { f.select(r.location..<(r.location + r.length)); f.insertText(s); return }
        kitView?.replace([(r.location..<(r.location + r.length), s)], selecting: (r.location + (s as NSString).length)..<(r.location + (s as NSString).length))
    }
    open override func insertText(_ string: Any) { insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    open override func replaceCharacters(in r: NSRange, with s: String) {
        if let f = fieldOwner?.field { var t = f.text as NSString; t = t.replacingCharacters(in: r, with: s) as NSString; f.text = t as String; return }
        kitView?.replace([(r.location..<(r.location + r.length), s)])
        if kitView?.allowsEditing == false {
            let t = (self.string as NSString).replacingCharacters(in: r, with: s)
            self.string = t
        }
    }
    open func shouldChangeText(in r: NSRange, replacementString s: String?) -> Bool {
        (delegate as? NSTextViewDelegate)?.textView(self, shouldChangeTextIn: r, replacementString: s) ?? true
    }
    open func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
        ranges.enumerated().allSatisfy { shouldChangeText(in: $0.element.rangeValue, replacementString: replacementStrings?[$0.offset]) }
    }
    open func didChangeText() { post(NSText.didChangeNotification, (delegate as? NSTextDelegate)?.textDidChange) }
    open func breakUndoCoalescing() {}
    open override func scrollRangeToVisible(_ r: NSRange) {
        guard let k = kitView, superview is NSClipView else { return }
        let a = k.caretRect(at: min(r.location + r.length, (string as NSString).length))
        _ = scrollToVisible(rectFromHost(Rect(a.x, a.y - 4, max(2, a.width), a.height + 8)))
    }
    open func showFindIndicator(for r: NSRange) {}
    open func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {}
    open func unmarkText() {}
    open func hasMarkedText() -> Bool { false }
    open func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    open func characterIndexForInsertion(at p: NSPoint) -> Int { kitView?.offset(at: pointToHost(p)) ?? 0 }
    open func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect { layoutManager.flatMap { m in textContainer.map { m.boundingRect(forGlyphRange: r, in: $0) } } ?? .zero }
    open func complete_(_ sender: Any?) {}
    open func updateInsertionPointStateAndRestartTimer(_ restart: Bool) {}
    open func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout: Bool) { needsDisplay = true }
    open func setAlignment(_ a: NSTextAlignment, range: NSRange) { alignment = a }
    open override func setTextColor(_ c: NSColor?, range: NSRange) { if let c { textStorage?.addAttribute(.foregroundColor, value: c, range: range) } }
    open override func setFont(_ f: NSFont, range: NSRange) { textStorage?.addAttribute(.font, value: f, range: range) }
    open func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    open func toggleContinuousSpellChecking(_ sender: Any?) { isContinuousSpellCheckingEnabled.toggle() }
    open func performFindPanelAction(_ sender: Any?) {}
    open func performTextFinderAction(_ sender: Any?) {}
    open func orderFrontSharingServicePicker(_ sender: Any?) {}
    open func startSpeaking(_ sender: Any?) {}
    open func stopSpeaking(_ sender: Any?) {}

    // MARK: Editing commands, for menus and key bindings

    open func copy(_ sender: Any?) { _ = kitView?.copy() }
    open func cut(_ sender: Any?) { kitView?.cut() }
    open func paste(_ sender: Any?) { kitView?.paste() }
    open func delete(_ sender: Any?) { kitView?.perform(.delete) }
    open override func selectAll(_ sender: Any?) { kitView?.selectAll() }
    open func undo(_ sender: Any?) { kitView?.perform(.undo) }
    open func redo(_ sender: Any?) { kitView?.perform(.redo) }
    open override func insertNewline(_ sender: Any?) { insertText("\n") }
    open override func insertTab(_ sender: Any?) { insertText("\t") }
    open override func insertLineBreak(_ sender: Any?) { insertText("\u{2028}") }
    open override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { insertText("\n") }
    open override func insertTabIgnoringFieldEditor(_ sender: Any?) { insertText("\t") }
    open override func deleteBackward(_ sender: Any?) {
        let r = selectedRange()
        if r.length > 0 { replaceCharacters(in: r, with: "") } else if r.location > 0 { replaceCharacters(in: NSRange(location: r.location - 1, length: 1), with: "") }
    }
    open override func deleteForward(_ sender: Any?) {
        let r = selectedRange()
        if r.length > 0 { replaceCharacters(in: r, with: "") } else if r.location < (string as NSString).length { replaceCharacters(in: NSRange(location: r.location, length: 1), with: "") }
    }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let r = selectedRange()
        switch item.action?.name {
        case "copy:": return r.length > 0
        case "cut:", "delete:": return r.length > 0 && isEditable
        case "paste:", "pasteAsPlainText:": return isEditable
        case "undo:": return kitView?.canPerform(.undo) ?? false
        case "redo:": return kitView?.canPerform(.redo) ?? false
        default: return true
        }
    }
    open override var undoManager: UndoManager? { (delegate as? NSTextViewDelegate)?.undoManager(for: self) ?? super.undoManager }
    open override func draw(_ dirtyRect: NSRect) {
        if drawsBackground { backgroundColor.setFill(); NSRectFill(dirtyRect) }
    }
    open override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}
