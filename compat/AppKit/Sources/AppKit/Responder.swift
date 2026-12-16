import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Something the user did: a key, the mouse, the scroll wheel or a trackpad.
open class NSEvent: NSObject, NSCopying, @unchecked Sendable {
    public enum EventType: UInt, Sendable {
        case leftMouseDown = 1, leftMouseUp, rightMouseDown, rightMouseUp, mouseMoved, leftMouseDragged, rightMouseDragged, mouseEntered, mouseExited
        case keyDown, keyUp, flagsChanged, appKitDefined, systemDefined, applicationDefined, periodic, cursorUpdate
        case scrollWheel = 22, tabletPoint, tabletProximity, otherMouseDown, otherMouseUp, otherMouseDragged
        case rotate = 18, beginGesture, endGesture
        case gesture = 29, magnify, swipe, smartMagnify, quickLook, pressure, directTouch = 37, changeMode
    }
    public struct EventTypeMask: OptionSet, Sendable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }
        public init(type: EventType) { rawValue = 1 << type.rawValue }
        public static let leftMouseDown = EventTypeMask(type: .leftMouseDown), leftMouseUp = EventTypeMask(type: .leftMouseUp)
        public static let rightMouseDown = EventTypeMask(type: .rightMouseDown), rightMouseUp = EventTypeMask(type: .rightMouseUp)
        public static let mouseMoved = EventTypeMask(type: .mouseMoved), leftMouseDragged = EventTypeMask(type: .leftMouseDragged)
        public static let rightMouseDragged = EventTypeMask(type: .rightMouseDragged), mouseEntered = EventTypeMask(type: .mouseEntered), mouseExited = EventTypeMask(type: .mouseExited)
        public static let keyDown = EventTypeMask(type: .keyDown), keyUp = EventTypeMask(type: .keyUp), flagsChanged = EventTypeMask(type: .flagsChanged)
        public static let scrollWheel = EventTypeMask(type: .scrollWheel), otherMouseDown = EventTypeMask(type: .otherMouseDown), otherMouseUp = EventTypeMask(type: .otherMouseUp)
        public static let otherMouseDragged = EventTypeMask(type: .otherMouseDragged), magnify = EventTypeMask(type: .magnify), swipe = EventTypeMask(type: .swipe)
        public static let applicationDefined = EventTypeMask(type: .applicationDefined), appKitDefined = EventTypeMask(type: .appKitDefined)
        public static let any = EventTypeMask(rawValue: .max)
    }
    public struct ModifierFlags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = ModifierFlags(rawValue: 1 << 16), shift = ModifierFlags(rawValue: 1 << 17), control = ModifierFlags(rawValue: 1 << 18)
        public static let option = ModifierFlags(rawValue: 1 << 19), command = ModifierFlags(rawValue: 1 << 20), numericPad = ModifierFlags(rawValue: 1 << 21)
        public static let help = ModifierFlags(rawValue: 1 << 22), function = ModifierFlags(rawValue: 1 << 23)
        public static let deviceIndependentFlagsMask = ModifierFlags(rawValue: 0xffff0000)
        init(_ m: Modifiers) {
            var f: ModifierFlags = []
            if m.contains(.shift) { f.insert(.shift) }
            if m.contains(.control) { f.insert(.control) }
            if m.contains(.option) { f.insert(.option) }
            if m.contains(.command) { f.insert(.command) }
            self = f
        }
        var kit: Modifiers {
            var m: Modifiers = []
            if contains(.shift) { m.insert(.shift) }
            if contains(.control) { m.insert(.control) }
            if contains(.option) { m.insert(.option) }
            if contains(.command) { m.insert(.command) }
            return m
        }
    }
    public enum Phase: Sendable { case none, began, stationary, changed, ended, cancelled, mayBegin }
    public struct PhaseSet: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let began = PhaseSet(rawValue: 1), stationary = PhaseSet(rawValue: 2), changed = PhaseSet(rawValue: 4)
        public static let ended = PhaseSet(rawValue: 8), cancelled = PhaseSet(rawValue: 16), mayBegin = PhaseSet(rawValue: 32)
    }
    public struct SpecialKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let upArrow = SpecialKey(rawValue: 0xF700), downArrow = SpecialKey(rawValue: 0xF701), leftArrow = SpecialKey(rawValue: 0xF702), rightArrow = SpecialKey(rawValue: 0xF703)
        public static let delete = SpecialKey(rawValue: 0x7F), deleteForward = SpecialKey(rawValue: 0xF728), carriageReturn = SpecialKey(rawValue: 0x0D), enter = SpecialKey(rawValue: 0x03)
        public static let tab = SpecialKey(rawValue: 0x09), backTab = SpecialKey(rawValue: 0x19), home = SpecialKey(rawValue: 0xF729), end = SpecialKey(rawValue: 0xF72B)
        public static let pageUp = SpecialKey(rawValue: 0xF72C), pageDown = SpecialKey(rawValue: 0xF72D), newline = SpecialKey(rawValue: 0x0A)
        public static let f1 = SpecialKey(rawValue: 0xF704), f2 = SpecialKey(rawValue: 0xF705), f3 = SpecialKey(rawValue: 0xF706), f4 = SpecialKey(rawValue: 0xF707)
    }

    public let type: EventType
    public let modifierFlags: ModifierFlags
    public let timestamp: TimeInterval
    public private(set) weak var window: NSWindow?
    public var windowNumber: Int { window?.windowNumber ?? 0 }
    /// In the window's coordinates: from its bottom left.
    public let locationInWindow: NSPoint
    public let clickCount: Int
    public let buttonNumber: Int
    public let characters: String?
    public let charactersIgnoringModifiers: String?
    public let keyCode: UInt16
    public let isARepeat: Bool
    public let scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat
    public let hasPreciseScrollingDeltas: Bool
    public let phase: Phase, momentumPhase: Phase
    public let magnification: CGFloat, rotation: Float
    public var deltaX: CGFloat { scrollingDeltaX }
    public var deltaY: CGFloat { scrollingDeltaY }
    public var deltaZ: CGFloat { 0 }
    public var isDirectionInvertedFromDevice: Bool { false }
    public var pressure: Float { type == .leftMouseDown || type == .leftMouseDragged ? 1 : 0 }
    public var eventNumber: Int { 0 }
    public var trackingArea: NSTrackingArea?
    public var userData: UnsafeMutableRawPointer? { nil }
    public var subtype: Int16 { 0 }
    public var data1: Int { 0 }
    public var data2: Int { 0 }
    public var specialKey: SpecialKey? {
        guard let scalar = characters?.unicodeScalars.first else { return nil }
        let v = Int(scalar.value)
        return v >= 0xF700 || [0x7F, 0x0D, 0x03, 0x09, 0x19, 0x0A].contains(v) ? SpecialKey(rawValue: v) : nil
    }
    let kitKey: KeyEvent?

    init(type: EventType, location: NSPoint, modifiers: ModifierFlags, window: NSWindow?, clickCount: Int = 0, button: Int = 0,
         characters: String? = nil, ignoring: String? = nil, keyCode: UInt16 = 0, isRepeat: Bool = false,
         scroll: (CGFloat, CGFloat, Bool, Phase, Phase) = (0, 0, false, .none, .none), magnification: CGFloat = 0, rotation: Float = 0, key: KeyEvent? = nil) {
        (self.type, locationInWindow, modifierFlags, self.window, self.clickCount, buttonNumber) = (type, location, modifiers, window, clickCount, button)
        (self.characters, charactersIgnoringModifiers, self.keyCode, isARepeat) = (characters, ignoring, keyCode, isRepeat)
        (scrollingDeltaX, scrollingDeltaY, hasPreciseScrollingDeltas, phase, momentumPhase) = scroll
        (self.magnification, self.rotation, kitKey) = (magnification, rotation, key)
        timestamp = ProcessInfo.processInfo.systemUptime
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }

    /// The key event as AppKit has it: AppKit key codes, and the private-use characters of arrows and function keys.
    static func key(_ e: KeyEvent, down: Bool, window: NSWindow?) -> NSEvent {
        let (chars, code) = NSEvent.translate(e)
        let ignoring: String
        if case .character(let c) = e.key { ignoring = e.modifiers.contains(.shift) ? String(c).uppercased() : String(c) } else { ignoring = chars }
        return NSEvent(type: down ? .keyDown : .keyUp, location: window?.mouseLocationOutsideOfEventStream ?? .zero, modifiers: ModifierFlags(e.modifiers),
                       window: window, characters: chars, ignoring: ignoring, keyCode: code, isRepeat: e.isRepeat, key: e)
    }
    static func translate(_ e: KeyEvent) -> (String, UInt16) {
        func s(_ v: Int) -> String { String(UnicodeScalar(UInt32(v)).map(Character.init) ?? " ") }
        switch e.key {
        case .left: return (s(0xF702), 123)
        case .right: return (s(0xF703), 124)
        case .down: return (s(0xF701), 125)
        case .up: return (s(0xF700), 126)
        case .home: return (s(0xF729), 115)
        case .end: return (s(0xF72B), 119)
        case .pageUp: return (s(0xF72C), 116)
        case .pageDown: return (s(0xF72D), 121)
        case .returnKey: return ("\r", 36)
        case .tab: return (e.modifiers.contains(.shift) ? s(0x19) : "\t", 48)
        case .escape: return (s(0x1B), 53)
        case .space: return (" ", 49)
        case .deleteBackward: return (s(0x7F), 51)
        case .deleteForward: return (s(0xF728), 117)
        case .function(let n): return (s(0xF703 + n), [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111][max(0, min(11, n - 1))])
        case .character(let c): return (e.characters.isEmpty ? String(c) : e.characters, macKeyCodes[c] ?? 0)
        case .other: return (e.characters, 0)
        }
    }
    static let macKeyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
        "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    // MARK: Made by apps

    public class func keyEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int,
                               context: NSGraphicsContext?, characters: String, charactersIgnoringModifiers: String, isARepeat: Bool, keyCode: UInt16) -> NSEvent? {
        NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.window(withWindowNumber: windowNumber),
                characters: characters, ignoring: charactersIgnoringModifiers, keyCode: keyCode, isRepeat: isARepeat)
    }
    public class func mouseEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int,
                                 context: NSGraphicsContext?, eventNumber: Int, clickCount: Int, pressure: Float) -> NSEvent? {
        NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.window(withWindowNumber: windowNumber), clickCount: clickCount)
    }
    public class func otherEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int,
                                 context: NSGraphicsContext?, subtype: Int16, data1: Int, data2: Int) -> NSEvent? {
        NSEvent(type: type, location: location, modifiers: modifierFlags, window: NSApp.window(withWindowNumber: windowNumber))
    }

    public class var modifierFlags: ModifierFlags { ModifierFlags(kitApp.modifiers) }
    public class var pressedMouseButtons: Int { NSApplication.mouseIsDown ? 1 : 0 }
    public class var mouseLocation: NSPoint { NSApp.keyWindow.map { $0.convertPoint(toScreen: $0.mouseLocationOutsideOfEventStream) } ?? .zero }
    public class var doubleClickInterval: TimeInterval { 0.4 }
    public class var keyRepeatDelay: TimeInterval { 0.5 }
    public class var keyRepeatInterval: TimeInterval { 0.05 }
    public class var isMouseCoalescingEnabled: Bool { get { true } set {} }

    // MARK: Watching events

    final class Monitor: NSObject {
        let mask: EventTypeMask, handler: (NSEvent) -> NSEvent?, isLocal: Bool
        init(_ mask: EventTypeMask, _ isLocal: Bool, _ handler: @escaping (NSEvent) -> NSEvent?) { (self.mask, self.isLocal, self.handler) = (mask, isLocal, handler) }
    }
    nonisolated(unsafe) static var monitors: [Monitor] = []
    /// Sees the app's own events before they are handled, and may change or drop them.
    public class func addLocalMonitorForEvents(matching mask: EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        let m = Monitor(mask, true, handler); monitors.append(m); return m
    }
    /// Events of other apps are not shown to an app on Larkspur; the handler is kept but not called.
    public class func addGlobalMonitorForEvents(matching mask: EventTypeMask, handler: @escaping (NSEvent) -> Void) -> Any? {
        let m = Monitor(mask, false, { handler($0); return $0 }); monitors.append(m); return m
    }
    public class func removeMonitor(_ monitor: Any) { monitors.removeAll { $0 === monitor as AnyObject } }
    /// The event after local monitors had their say; nil if one dropped it.
    static func monitored(_ event: NSEvent) -> NSEvent? {
        var e: NSEvent? = event
        for m in monitors where m.isLocal && m.mask.contains(EventTypeMask(type: event.type)) {
            guard let current = e else { break }
            e = m.handler(current)
        }
        return e
    }
}

/// An object in the chain that events and actions travel along: views, then their window,
/// its controller and delegate, the application and its delegate.
open class NSResponder: NSObject, NSCoding {
    open var nextResponder: NSResponder?
    open var menu: NSMenu?
    open var acceptsFirstResponder: Bool { false }
    public override init() { super.init() }
    public required init?(coder: NSCoder) { super.init() }
    open func encode(with coder: NSCoder) {}
    /// After a nib made it and set its outlets.
    open func awakeFromNib() {}
    open func prepareForInterfaceBuilder() {}
    open func becomeFirstResponder() -> Bool { true }
    open func resignFirstResponder() -> Bool { true }
    open func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }

    /// Whether an event went unheard at the end of the chain.
    nonisolated(unsafe) static var unhandled = false

    open func mouseDown(with event: NSEvent) { nextResponder?.mouseDown(with: event) }
    open func mouseUp(with event: NSEvent) { nextResponder?.mouseUp(with: event) }
    open func mouseDragged(with event: NSEvent) { nextResponder?.mouseDragged(with: event) }
    open func mouseMoved(with event: NSEvent) { nextResponder?.mouseMoved(with: event) }
    open func mouseEntered(with event: NSEvent) { nextResponder?.mouseEntered(with: event) }
    open func mouseExited(with event: NSEvent) { nextResponder?.mouseExited(with: event) }
    open func rightMouseDown(with event: NSEvent) { nextResponder?.rightMouseDown(with: event) }
    open func rightMouseUp(with event: NSEvent) { nextResponder?.rightMouseUp(with: event) }
    open func rightMouseDragged(with event: NSEvent) { nextResponder?.rightMouseDragged(with: event) }
    open func otherMouseDown(with event: NSEvent) { nextResponder?.otherMouseDown(with: event) }
    open func otherMouseUp(with event: NSEvent) { nextResponder?.otherMouseUp(with: event) }
    open func otherMouseDragged(with event: NSEvent) { nextResponder?.otherMouseDragged(with: event) }
    open func scrollWheel(with event: NSEvent) { if let n = nextResponder { n.scrollWheel(with: event) } else { NSResponder.unhandled = true } }
    open func magnify(with event: NSEvent) { nextResponder?.magnify(with: event) }
    open func rotate(with event: NSEvent) { nextResponder?.rotate(with: event) }
    open func swipe(with event: NSEvent) { nextResponder?.swipe(with: event) }
    open func smartMagnify(with event: NSEvent) { nextResponder?.smartMagnify(with: event) }
    open func pressureChange(with event: NSEvent) {}
    open func cursorUpdate(with event: NSEvent) { nextResponder?.cursorUpdate(with: event) }
    open func keyDown(with event: NSEvent) { if let n = nextResponder { n.keyDown(with: event) } else { NSResponder.unhandled = true } }
    open func keyUp(with event: NSEvent) { nextResponder?.keyUp(with: event) }
    open func flagsChanged(with event: NSEvent) { nextResponder?.flagsChanged(with: event) }
    open func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    open func noResponder(for selector: Selector) { if selector.name == "keyDown:" { NSBeep() } }
    open func menu(for event: NSEvent) -> NSMenu? { menu }
    open func presentError(_ error: Error) -> Bool {
        if let next = nextResponder { return next.presentError(error) }
        NSAlert(error: error).runModal()
        return false
    }
    open func presentError(_ error: Error, modalFor window: NSWindow, delegate: Any?, didPresent selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        let alert = NSAlert(error: error)
        alert.beginSheetModal(for: window) { _ in
            if let selector, let delegate = delegate as AnyObject? { ObjCRuntime.perform(delegate, selector, [true, contextInfo]) }
        }
    }
    open func willPresentError(_ error: Error) -> Error { error }
    open var undoManager: UndoManager? { nextResponder?.undoManager }
    open func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? { nil }
    open func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        nextResponder?.validRequestor(forSendType: sendType, returnType: returnType)
    }
    open func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool { false }
    open func wantsForwardedScrollEvents(for axis: NSEvent.GestureAxis) -> Bool { false }
    open func encodeRestorableState(with coder: NSCoder) {}
    open func restoreState(with coder: NSCoder) {}
    open func invalidateRestorableState() {}
    open func updateUserActivityState(_ activity: NSUserActivity) {}
    open var userActivity: NSUserActivity?
    open func showContextHelp(_ sender: Any?) {}

    /// Whether this object itself, not only NSResponder's pass-along, has the method.
    func implements(_ selector: Selector) -> Bool { ObjCRuntime.implementingClass(self, selector).map { $0 != NSResponder.self } ?? false }

    /// Tries this object and the rest of the chain.
    open func tryToPerform(_ action: Selector, with object: Any?) -> Bool {
        var r: NSResponder? = self
        while let current = r {
            if current.implements(action) { ObjCRuntime.perform(current, action, [object]); return true }
            if let target = current.supplementalTarget(forAction: action, sender: object) as AnyObject?, ObjCRuntime.responds(target, to: action) {
                ObjCRuntime.perform(target, action, [object]); return true
            }
            r = current.nextResponder
        }
        return false
    }

    /// Key bindings: turns keys into text and commands, as the text system does.
    open func interpretKeyEvents(_ events: [NSEvent]) {
        for event in events {
            if let command = KeyBindings.command(for: event) { doCommand(by: command) }
            else if let text = event.characters, !text.isEmpty, !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.control),
                    text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && $0.value < 0xF700 }) {
                insertText(text)
            } else {
                NSResponder.unhandled = true
            }
        }
    }
    open func doCommand(by selector: Selector) {
        if implements(selector) { ObjCRuntime.perform(self, selector, [nil]); return }
        if let next = nextResponder { next.doCommand(by: selector) } else { NSResponder.unhandled = true; noResponder(for: selector) }
    }
    open func insertText(_ string: Any) {
        if let next = nextResponder { next.insertText(string) } else { NSResponder.unhandled = true; NSBeep() }
    }
    open func flushBufferedKeyEvents() {}

    // The standard commands of key bindings. NSResponder passes them along; text views and apps
    // that override them act.
    open func insertNewline(_ sender: Any?) { pass("insertNewline:", sender) }
    open func insertTab(_ sender: Any?) { pass("insertTab:", sender) }
    open func insertBacktab(_ sender: Any?) { pass("insertBacktab:", sender) }
    open func insertLineBreak(_ sender: Any?) { pass("insertLineBreak:", sender) }
    open func insertParagraphSeparator(_ sender: Any?) { pass("insertParagraphSeparator:", sender) }
    open func insertNewlineIgnoringFieldEditor(_ sender: Any?) { pass("insertNewlineIgnoringFieldEditor:", sender) }
    open func insertTabIgnoringFieldEditor(_ sender: Any?) { pass("insertTabIgnoringFieldEditor:", sender) }
    open func cancelOperation(_ sender: Any?) { pass("cancelOperation:", sender) }
    open func complete(_ sender: Any?) { pass("complete:", sender) }
    open func deleteBackward(_ sender: Any?) { pass("deleteBackward:", sender) }
    open func deleteForward(_ sender: Any?) { pass("deleteForward:", sender) }
    open func deleteWordBackward(_ sender: Any?) { pass("deleteWordBackward:", sender) }
    open func deleteWordForward(_ sender: Any?) { pass("deleteWordForward:", sender) }
    open func deleteToBeginningOfLine(_ sender: Any?) { pass("deleteToBeginningOfLine:", sender) }
    open func deleteToEndOfLine(_ sender: Any?) { pass("deleteToEndOfLine:", sender) }
    open func deleteBackwardByDecomposingPreviousCharacter(_ sender: Any?) { pass("deleteBackwardByDecomposingPreviousCharacter:", sender) }
    open func moveUp(_ sender: Any?) { pass("moveUp:", sender) }
    open func moveDown(_ sender: Any?) { pass("moveDown:", sender) }
    open func moveLeft(_ sender: Any?) { pass("moveLeft:", sender) }
    open func moveRight(_ sender: Any?) { pass("moveRight:", sender) }
    open func moveForward(_ sender: Any?) { pass("moveForward:", sender) }
    open func moveBackward(_ sender: Any?) { pass("moveBackward:", sender) }
    open func moveUpAndModifySelection(_ sender: Any?) { pass("moveUpAndModifySelection:", sender) }
    open func moveDownAndModifySelection(_ sender: Any?) { pass("moveDownAndModifySelection:", sender) }
    open func moveLeftAndModifySelection(_ sender: Any?) { pass("moveLeftAndModifySelection:", sender) }
    open func moveRightAndModifySelection(_ sender: Any?) { pass("moveRightAndModifySelection:", sender) }
    open func moveWordLeft(_ sender: Any?) { pass("moveWordLeft:", sender) }
    open func moveWordRight(_ sender: Any?) { pass("moveWordRight:", sender) }
    open func moveWordLeftAndModifySelection(_ sender: Any?) { pass("moveWordLeftAndModifySelection:", sender) }
    open func moveWordRightAndModifySelection(_ sender: Any?) { pass("moveWordRightAndModifySelection:", sender) }
    open func moveToBeginningOfLine(_ sender: Any?) { pass("moveToBeginningOfLine:", sender) }
    open func moveToEndOfLine(_ sender: Any?) { pass("moveToEndOfLine:", sender) }
    open func moveToLeftEndOfLine(_ sender: Any?) { pass("moveToLeftEndOfLine:", sender) }
    open func moveToRightEndOfLine(_ sender: Any?) { pass("moveToRightEndOfLine:", sender) }
    open func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) { pass("moveToLeftEndOfLineAndModifySelection:", sender) }
    open func moveToRightEndOfLineAndModifySelection(_ sender: Any?) { pass("moveToRightEndOfLineAndModifySelection:", sender) }
    open func moveToBeginningOfDocument(_ sender: Any?) { pass("moveToBeginningOfDocument:", sender) }
    open func moveToEndOfDocument(_ sender: Any?) { pass("moveToEndOfDocument:", sender) }
    open func moveToBeginningOfDocumentAndModifySelection(_ sender: Any?) { pass("moveToBeginningOfDocumentAndModifySelection:", sender) }
    open func moveToEndOfDocumentAndModifySelection(_ sender: Any?) { pass("moveToEndOfDocumentAndModifySelection:", sender) }
    open func moveToBeginningOfParagraph(_ sender: Any?) { pass("moveToBeginningOfParagraph:", sender) }
    open func moveToEndOfParagraph(_ sender: Any?) { pass("moveToEndOfParagraph:", sender) }
    open func pageUp(_ sender: Any?) { pass("pageUp:", sender) }
    open func pageDown(_ sender: Any?) { pass("pageDown:", sender) }
    open func pageUpAndModifySelection(_ sender: Any?) { pass("pageUpAndModifySelection:", sender) }
    open func pageDownAndModifySelection(_ sender: Any?) { pass("pageDownAndModifySelection:", sender) }
    open func scrollPageUp(_ sender: Any?) { pass("scrollPageUp:", sender) }
    open func scrollPageDown(_ sender: Any?) { pass("scrollPageDown:", sender) }
    open func scrollLineUp(_ sender: Any?) { pass("scrollLineUp:", sender) }
    open func scrollLineDown(_ sender: Any?) { pass("scrollLineDown:", sender) }
    open func scrollToBeginningOfDocument(_ sender: Any?) { pass("scrollToBeginningOfDocument:", sender) }
    open func scrollToEndOfDocument(_ sender: Any?) { pass("scrollToEndOfDocument:", sender) }
    open func selectAll(_ sender: Any?) { pass("selectAll:", sender) }
    open func selectLine(_ sender: Any?) { pass("selectLine:", sender) }
    open func selectParagraph(_ sender: Any?) { pass("selectParagraph:", sender) }
    open func selectWord(_ sender: Any?) { pass("selectWord:", sender) }
    open func transpose(_ sender: Any?) { pass("transpose:", sender) }
    open func capitalizeWord(_ sender: Any?) { pass("capitalizeWord:", sender) }
    open func uppercaseWord(_ sender: Any?) { pass("uppercaseWord:", sender) }
    open func lowercaseWord(_ sender: Any?) { pass("lowercaseWord:", sender) }
    open func centerSelectionInVisibleArea(_ sender: Any?) { pass("centerSelectionInVisibleArea:", sender) }
    open func quickLookPreviewItems(_ sender: Any?) { pass("quickLookPreviewItems:", sender) }

    private func pass(_ name: String, _ sender: Any?) {
        guard let next = nextResponder else { NSResponder.unhandled = true; return }
        ObjCRuntime.perform(next, Selector(name), [sender])
    }

    static let standardCommands = [
        "insertNewline:", "insertTab:", "insertBacktab:", "insertLineBreak:", "insertParagraphSeparator:", "insertNewlineIgnoringFieldEditor:", "insertTabIgnoringFieldEditor:",
        "cancelOperation:", "complete:", "deleteBackward:", "deleteForward:", "deleteWordBackward:", "deleteWordForward:", "deleteToBeginningOfLine:", "deleteToEndOfLine:",
        "deleteBackwardByDecomposingPreviousCharacter:", "moveUp:", "moveDown:", "moveLeft:", "moveRight:", "moveForward:", "moveBackward:",
        "moveUpAndModifySelection:", "moveDownAndModifySelection:", "moveLeftAndModifySelection:", "moveRightAndModifySelection:",
        "moveWordLeft:", "moveWordRight:", "moveWordLeftAndModifySelection:", "moveWordRightAndModifySelection:",
        "moveToBeginningOfLine:", "moveToEndOfLine:", "moveToLeftEndOfLine:", "moveToRightEndOfLine:",
        "moveToLeftEndOfLineAndModifySelection:", "moveToRightEndOfLineAndModifySelection:", "moveToBeginningOfDocument:", "moveToEndOfDocument:",
        "moveToBeginningOfDocumentAndModifySelection:", "moveToEndOfDocumentAndModifySelection:", "moveToBeginningOfParagraph:", "moveToEndOfParagraph:",
        "pageUp:", "pageDown:", "pageUpAndModifySelection:", "pageDownAndModifySelection:", "scrollPageUp:", "scrollPageDown:", "scrollLineUp:", "scrollLineDown:",
        "scrollToBeginningOfDocument:", "scrollToEndOfDocument:", "selectAll:", "selectLine:", "selectParagraph:", "selectWord:", "transpose:",
        "capitalizeWord:", "uppercaseWord:", "lowercaseWord:", "centerSelectionInVisibleArea:", "quickLookPreviewItems:",
    ]
    /// Registers NSResponder's methods under their selectors, so subclasses that override them are found.
    static func registerStandardCommands() {
        let table: [String: (NSResponder, Any?) -> Void] = [
            "insertNewline:": { $0.insertNewline($1) }, "insertTab:": { $0.insertTab($1) }, "insertBacktab:": { $0.insertBacktab($1) },
            "insertLineBreak:": { $0.insertLineBreak($1) }, "insertParagraphSeparator:": { $0.insertParagraphSeparator($1) },
            "insertNewlineIgnoringFieldEditor:": { $0.insertNewlineIgnoringFieldEditor($1) }, "insertTabIgnoringFieldEditor:": { $0.insertTabIgnoringFieldEditor($1) },
            "cancelOperation:": { $0.cancelOperation($1) }, "complete:": { $0.complete($1) },
            "deleteBackward:": { $0.deleteBackward($1) }, "deleteForward:": { $0.deleteForward($1) }, "deleteWordBackward:": { $0.deleteWordBackward($1) },
            "deleteWordForward:": { $0.deleteWordForward($1) }, "deleteToBeginningOfLine:": { $0.deleteToBeginningOfLine($1) }, "deleteToEndOfLine:": { $0.deleteToEndOfLine($1) },
            "deleteBackwardByDecomposingPreviousCharacter:": { $0.deleteBackwardByDecomposingPreviousCharacter($1) },
            "moveUp:": { $0.moveUp($1) }, "moveDown:": { $0.moveDown($1) }, "moveLeft:": { $0.moveLeft($1) }, "moveRight:": { $0.moveRight($1) },
            "moveForward:": { $0.moveForward($1) }, "moveBackward:": { $0.moveBackward($1) },
            "moveUpAndModifySelection:": { $0.moveUpAndModifySelection($1) }, "moveDownAndModifySelection:": { $0.moveDownAndModifySelection($1) },
            "moveLeftAndModifySelection:": { $0.moveLeftAndModifySelection($1) }, "moveRightAndModifySelection:": { $0.moveRightAndModifySelection($1) },
            "moveWordLeft:": { $0.moveWordLeft($1) }, "moveWordRight:": { $0.moveWordRight($1) },
            "moveWordLeftAndModifySelection:": { $0.moveWordLeftAndModifySelection($1) }, "moveWordRightAndModifySelection:": { $0.moveWordRightAndModifySelection($1) },
            "moveToBeginningOfLine:": { $0.moveToBeginningOfLine($1) }, "moveToEndOfLine:": { $0.moveToEndOfLine($1) },
            "moveToLeftEndOfLine:": { $0.moveToLeftEndOfLine($1) }, "moveToRightEndOfLine:": { $0.moveToRightEndOfLine($1) },
            "moveToLeftEndOfLineAndModifySelection:": { $0.moveToLeftEndOfLineAndModifySelection($1) }, "moveToRightEndOfLineAndModifySelection:": { $0.moveToRightEndOfLineAndModifySelection($1) },
            "moveToBeginningOfDocument:": { $0.moveToBeginningOfDocument($1) }, "moveToEndOfDocument:": { $0.moveToEndOfDocument($1) },
            "moveToBeginningOfDocumentAndModifySelection:": { $0.moveToBeginningOfDocumentAndModifySelection($1) },
            "moveToEndOfDocumentAndModifySelection:": { $0.moveToEndOfDocumentAndModifySelection($1) },
            "moveToBeginningOfParagraph:": { $0.moveToBeginningOfParagraph($1) }, "moveToEndOfParagraph:": { $0.moveToEndOfParagraph($1) },
            "pageUp:": { $0.pageUp($1) }, "pageDown:": { $0.pageDown($1) }, "pageUpAndModifySelection:": { $0.pageUpAndModifySelection($1) },
            "pageDownAndModifySelection:": { $0.pageDownAndModifySelection($1) }, "scrollPageUp:": { $0.scrollPageUp($1) }, "scrollPageDown:": { $0.scrollPageDown($1) },
            "scrollLineUp:": { $0.scrollLineUp($1) }, "scrollLineDown:": { $0.scrollLineDown($1) },
            "scrollToBeginningOfDocument:": { $0.scrollToBeginningOfDocument($1) }, "scrollToEndOfDocument:": { $0.scrollToEndOfDocument($1) },
            "selectAll:": { $0.selectAll($1) }, "selectLine:": { $0.selectLine($1) }, "selectParagraph:": { $0.selectParagraph($1) }, "selectWord:": { $0.selectWord($1) },
            "transpose:": { $0.transpose($1) }, "capitalizeWord:": { $0.capitalizeWord($1) }, "uppercaseWord:": { $0.uppercaseWord($1) },
            "lowercaseWord:": { $0.lowercaseWord($1) }, "centerSelectionInVisibleArea:": { $0.centerSelectionInVisibleArea($1) },
            "quickLookPreviewItems:": { $0.quickLookPreviewItems($1) },
        ]
        for (name, call) in table { ObjCRuntime.register(name, NSResponder.self) { call($0, $1.first ?? nil); return nil } }
    }
}

extension NSEvent {
    public enum GestureAxis: Int, Sendable { case none, horizontal, vertical }
}

/// AppKit's standard key bindings: which key means which command of the text system.
enum KeyBindings {
    static func command(for event: NSEvent) -> Selector? {
        guard let key = event.kitKey?.key else {
            switch event.keyCode {
            case 36, 76: return "insertNewline:"
            case 48: return event.modifierFlags.contains(.shift) ? "insertBacktab:" : "insertTab:"
            case 53: return "cancelOperation:"
            case 51: return "deleteBackward:"
            case 117: return "deleteForward:"
            case 123: return "moveLeft:"
            case 124: return "moveRight:"
            case 125: return "moveDown:"
            case 126: return "moveUp:"
            default: return nil
            }
        }
        let m = event.modifierFlags
        let shift = m.contains(.shift), opt = m.contains(.option), cmd = m.contains(.command), ctrl = m.contains(.control)
        func pick(_ plain: String, _ modify: String) -> Selector { Selector(shift ? modify : plain) }
        switch key {
        case .returnKey: return opt ? "insertNewlineIgnoringFieldEditor:" : ctrl ? "insertLineBreak:" : "insertNewline:"
        case .tab: return opt ? "insertTabIgnoringFieldEditor:" : shift ? "insertBacktab:" : "insertTab:"
        case .escape: return "cancelOperation:"
        case .deleteBackward: return cmd ? "deleteToBeginningOfLine:" : opt ? "deleteWordBackward:" : "deleteBackward:"
        case .deleteForward: return opt ? "deleteWordForward:" : "deleteForward:"
        case .left: return cmd ? pick("moveToLeftEndOfLine:", "moveToLeftEndOfLineAndModifySelection:") : opt ? pick("moveWordLeft:", "moveWordLeftAndModifySelection:") : pick("moveLeft:", "moveLeftAndModifySelection:")
        case .right: return cmd ? pick("moveToRightEndOfLine:", "moveToRightEndOfLineAndModifySelection:") : opt ? pick("moveWordRight:", "moveWordRightAndModifySelection:") : pick("moveRight:", "moveRightAndModifySelection:")
        case .up: return cmd ? pick("moveToBeginningOfDocument:", "moveToBeginningOfDocumentAndModifySelection:") : pick("moveUp:", "moveUpAndModifySelection:")
        case .down: return cmd ? pick("moveToEndOfDocument:", "moveToEndOfDocumentAndModifySelection:") : pick("moveDown:", "moveDownAndModifySelection:")
        case .home: return "scrollToBeginningOfDocument:"
        case .end: return "scrollToEndOfDocument:"
        case .pageUp: return "scrollPageUp:"
        case .pageDown: return "scrollPageDown:"
        case .character(let c) where ctrl && !cmd:
            switch c {
            case "a": return "moveToBeginningOfParagraph:"
            case "e": return "moveToEndOfParagraph:"
            case "f": return "moveForward:"
            case "b": return "moveBackward:"
            case "n": return "moveDown:"
            case "p": return "moveUp:"
            case "d": return "deleteForward:"
            case "h": return "deleteBackward:"
            case "k": return "deleteToEndOfLine:"
            case "t": return "transpose:"
            case "o": return "insertNewlineIgnoringFieldEditor:"
            default: return nil
            }
        default: return nil
        }
    }
}
