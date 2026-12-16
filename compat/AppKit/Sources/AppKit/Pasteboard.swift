import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit
import LarkspurSystem
import UniformTypeIdentifiers

// MARK: Pasteboard

public protocol NSPasteboardWriting: AnyObject {
    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType]
    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any?
}
public protocol NSPasteboardReading: AnyObject {
    static func readableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType]
    init?(pasteboardPropertyList list: Any, ofType type: NSPasteboard.PasteboardType)
}

/// The clipboard, and what a drag carries. The general pasteboard is Larkspur's clipboard:
/// text, pictures and files go both ways; other kinds stay within the app.
open class NSPasteboard: NSObject, @unchecked Sendable {
    public struct PasteboardType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let string = PasteboardType("public.utf8-plain-text"), URL = PasteboardType("public.url"), fileURL = PasteboardType("public.file-url")
        public static let png = PasteboardType("public.png"), tiff = PasteboardType("public.tiff"), pdf = PasteboardType("com.adobe.pdf"), rtf = PasteboardType("public.rtf"), html = PasteboardType("public.html")
        public static let color = PasteboardType("com.apple.cocoa.pasteboard.color"), font = PasteboardType("com.apple.cocoa.pasteboard.character-formatting"), sound = PasteboardType("com.apple.cocoa.pasteboard.sound")
        public static let tabularText = PasteboardType("public.utf8-tab-separated-values-text"), multipleTextSelection = PasteboardType("com.apple.cocoa.pasteboard.multiple-text-selection"), rtfd = PasteboardType("com.apple.flat-rtfd")
        public static let ruler = PasteboardType("com.apple.cocoa.pasteboard.paragraph-formatting"), textFinderOptions = PasteboardType("com.apple.cocoa.pasteboard.find-panel-search-options")
    }
    public struct Name: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let general = Name("Apple CFPasteboard general"), drag = Name("Apple CFPasteboard drag"), find = Name("Apple CFPasteboard find"), font = Name("Apple CFPasteboard font"), ruler = Name("Apple CFPasteboard ruler")
    }
    public struct ContentsOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let currentHostOnly = ContentsOptions(rawValue: 1) }
    public struct ReadingOptionKey: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let urlReadingFileURLsOnly = ReadingOptionKey(rawValue: "NSPasteboardURLReadingFileURLsOnlyKey"), urlReadingContentsConformToTypes = ReadingOptionKey(rawValue: "NSPasteboardURLReadingContentsConformToTypesKey") }

    nonisolated(unsafe) private static var named: [Name: NSPasteboard] = [:]
    public static var general: NSPasteboard { NSPasteboard(name: .general) }
    public let name: Name
    public private(set) var changeCount = 0
    /// What this app put on it, by kind.
    private var items: [NSPasteboardItem] = []
    /// Files carried by a drag.
    var files: [String]?
    private var isGeneral: Bool { name == .general }
    private var wroteGeneral = false

    public convenience init(name: Name) {
        if let p = NSPasteboard.named[name] { self.init(copying: p) } else { self.init(fresh: name) }
    }
    private init(fresh name: Name) { self.name = name; super.init(); NSPasteboard.named[name] = self }
    private convenience init(copying p: NSPasteboard) { self.init(fresh: p.name); NSPasteboard.named[p.name] = p }
    public static func withUniqueName() -> NSPasteboard { NSPasteboard(fresh: Name(UUID().uuidString)) }
    public static func forDrag(_ files: [String]) -> NSPasteboard { let p = NSPasteboard(fresh: .drag); p.files = files; return p }

    @discardableResult open func clearContents() -> Int {
        items = []
        files = nil
        changeCount += 1
        if isGeneral { Clipboard.shared.clear() }
        return changeCount
    }
    @discardableResult open func declareTypes(_ types: [PasteboardType], owner: Any?) -> Int { clearContents(); items = [NSPasteboardItem()]; return changeCount }
    @discardableResult open func addTypes(_ types: [PasteboardType], owner: Any?) -> Int { if items.isEmpty { items = [NSPasteboardItem()] }; return changeCount }
    @discardableResult open func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        for o in objects {
            if let item = o as? NSPasteboardItem { items.append(item); continue }
            let item = NSPasteboardItem()
            for t in o.writableTypes(for: self) {
                guard let v = o.pasteboardPropertyList(forType: t) else { continue }
                if let d = v as? Data { item.setData(d, forType: t) } else if let s = v as? String { item.setString(s, forType: t) } else { item.setPropertyList(v, forType: t) }
            }
            items.append(item)
        }
        changeCount += 1
        publish()
        return true
    }
    @discardableResult open func setString(_ s: String, forType t: PasteboardType) -> Bool {
        if items.isEmpty { items = [NSPasteboardItem()] }
        items[0].setString(s, forType: t)
        changeCount += 1
        publish()
        return true
    }
    @discardableResult open func setData(_ d: Data?, forType t: PasteboardType) -> Bool {
        if items.isEmpty { items = [NSPasteboardItem()] }
        if let d { items[0].setData(d, forType: t) }
        changeCount += 1
        publish()
        return true
    }
    @discardableResult open func setPropertyList(_ p: Any, forType t: PasteboardType) -> Bool {
        if items.isEmpty { items = [NSPasteboardItem()] }
        items[0].setPropertyList(p, forType: t)
        changeCount += 1
        publish()
        return true
    }
    /// Puts what other apps can read on Larkspur's clipboard.
    private func publish() {
        guard isGeneral else { return }
        let urls = items.compactMap { $0.string(forType: .fileURL) }.compactMap { URL(string: $0) }.filter(\.isFileURL)
        if !urls.isEmpty { Clipboard.shared.copy(files: urls.map(\.path)); wroteGeneral = true; return }
        var content: [(type: String, data: Data)] = []
        if let s = items.first?.string(forType: .string) ?? items.first?.string(forType: .URL) { content.append(("text/plain;charset=utf-8", Data(s.utf8))); content.append(("UTF8_STRING", Data(s.utf8))) }
        if let png = items.first?.data(forType: .png) ?? items.first?.data(forType: .tiff) { content.append(("image/png", png)) }
        if let html = items.first?.data(forType: .html) { content.append(("text/html", html)) }
        if !content.isEmpty { Clipboard.shared.copy(content); wroteGeneral = true }
    }
    /// What is on the clipboard now, which another app may have put there.
    private var outside: Bool { isGeneral && !Clipboard.shared.isOwn }
    open var types: [PasteboardType]? {
        if outside {
            var t: [PasteboardType] = []
            let kinds = Clipboard.shared.contentTypes
            if Clipboard.shared.hasFiles { t += [.fileURL, .URL] }
            if kinds.contains(where: { $0.hasPrefix("text/plain") || $0 == "UTF8_STRING" || $0 == "STRING" }) { t.append(.string) }
            if kinds.contains("image/png") { t += [.png, .tiff] }
            if kinds.contains("text/html") { t.append(.html) }
            return t
        }
        if let files { return files.isEmpty ? [] : [.fileURL, .URL, PasteboardType("NSFilenamesPboardType")] }
        var seen: [PasteboardType] = []
        for i in items { for t in i.types where !seen.contains(t) { seen.append(t) } }
        return seen
    }
    open var pasteboardItems: [NSPasteboardItem]? {
        if outside || files != nil {
            if let urls = readFileURLs(), !urls.isEmpty { return urls.map { u in let i = NSPasteboardItem(); i.setString(u.absoluteString, forType: .fileURL); return i } }
            let i = NSPasteboardItem()
            if let s = string(forType: .string) { i.setString(s, forType: .string) }
            if let d = data(forType: .png) { i.setData(d, forType: .png) }
            return [i]
        }
        return items
    }
    open func availableType(from types: [PasteboardType]) -> PasteboardType? { let have = self.types ?? []; return types.first { have.contains($0) } }
    open func canReadItem(withDataConformingToTypes types: [String]) -> Bool { availableType(from: types.map { PasteboardType(rawValue: $0) }) != nil }
    open func canReadObject(forClasses classes: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> Bool {
        (readObjects(forClasses: classes, options: options)?.isEmpty == false)
    }
    open func string(forType t: PasteboardType) -> String? {
        if outside {
            guard t == .string || t == .URL || t == .fileURL else { return data(forType: t).flatMap { String(data: $0, encoding: .utf8) } }
            if t != .string, let first = readFileURLs()?.first { return first.absoluteString }
            for kind in ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "STRING"] where Clipboard.shared.contentTypes.contains(kind) {
                if let d = Clipboard.shared.wait(for: kind) { return String(decoding: d, as: UTF8.self) }
            }
            return nil
        }
        if let files, t == .fileURL || t == .URL { return files.first.map { URL(fileURLWithPath: $0).absoluteString } }
        if let files, t == .string { return files.first }
        return items.first?.string(forType: t)
    }
    open func data(forType t: PasteboardType) -> Data? {
        if outside {
            let kind = t == .png || t == .tiff ? "image/png" : t == .html ? "text/html" : t == .string ? "text/plain;charset=utf-8" : t.rawValue
            return Clipboard.shared.contentTypes.contains(kind) ? Clipboard.shared.wait(for: kind) : nil
        }
        return items.first?.data(forType: t)
    }
    open func propertyList(forType t: PasteboardType) -> Any? {
        if t.rawValue == "NSFilenamesPboardType" { return readFileURLs()?.map(\.path) }
        return items.first?.propertyList(forType: t) ?? string(forType: t)
    }
    private func readFileURLs() -> [URL]? {
        if let files { return files.map { URL(fileURLWithPath: $0) } }
        guard outside, Clipboard.shared.contentTypes.contains("text/uri-list"), let d = Clipboard.shared.wait(for: "text/uri-list") else { return nil }
        return String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }.filter(\.isFileURL)
    }
    open func readObjects(forClasses classes: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> [Any]? {
        var out: [Any] = []
        for c in classes {
            if c == NSURL.self || ObjCRuntime.name(of: c) == "URL" {
                let urls = readFileURLs() ?? (string(forType: .URL).flatMap { URL(string: $0) }.map { [$0] } ?? [])
                let onlyFiles = options?[.urlReadingFileURLsOnly] as? Bool ?? false
                out += urls.filter { !onlyFiles || $0.isFileURL }.map { $0 as NSURL }
            } else if c == NSString.self {
                if let s = string(forType: .string) { out.append(s as NSString) }
            } else if c == NSImage.self {
                if let d = data(forType: .png) ?? data(forType: .tiff), let i = NSImage(data: d) { out.append(i) }
            } else if c == NSColor.self {
                if let s = string(forType: .color), let c = NSColor.fromPasteboard(s) { out.append(c) }
            } else if c == NSAttributedString.self {
                if let s = string(forType: .string) { out.append(NSAttributedString(string: s)) }
            } else if let r = c as? NSPasteboardReading.Type {
                for item in items {
                    for t in r.readableTypes(for: self) {
                        if let v = item.propertyList(forType: t) ?? item.data(forType: t), let o = r.init(pasteboardPropertyList: v, ofType: t) { out.append(o); break }
                    }
                }
            }
        }
        return out
    }
    open func prepareForNewContents(with options: ContentsOptions = []) -> Int { clearContents() }
    open func releaseGlobally() {}
}

open class NSPasteboardItem: NSObject, NSPasteboardWriting, @unchecked Sendable {
    private var values: [(NSPasteboard.PasteboardType, Any)] = []
    open var types: [NSPasteboard.PasteboardType] { values.map(\.0) }
    @discardableResult open func setData(_ d: Data, forType t: NSPasteboard.PasteboardType) -> Bool { set(d, t) }
    @discardableResult open func setString(_ s: String, forType t: NSPasteboard.PasteboardType) -> Bool { set(s, t) }
    @discardableResult open func setPropertyList(_ p: Any, forType t: NSPasteboard.PasteboardType) -> Bool { set(p, t) }
    private func set(_ v: Any, _ t: NSPasteboard.PasteboardType) -> Bool { values.removeAll { $0.0 == t }; values.append((t, v)); return true }
    open func data(forType t: NSPasteboard.PasteboardType) -> Data? {
        guard let v = values.first(where: { $0.0 == t })?.1 else { return nil }
        if let d = v as? Data { return d }
        if let s = v as? String { return Data(s.utf8) }
        return try? PropertyListSerialization.data(fromPropertyList: v, format: .binary, options: 0)
    }
    open func string(forType t: NSPasteboard.PasteboardType) -> String? {
        guard let v = values.first(where: { $0.0 == t })?.1 else { return nil }
        if let s = v as? String { return s }
        if let d = v as? Data { return String(data: d, encoding: .utf8) }
        return nil
    }
    open func propertyList(forType t: NSPasteboard.PasteboardType) -> Any? {
        guard let v = values.first(where: { $0.0 == t })?.1 else { return nil }
        if let d = v as? Data { return (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) ?? d }
        return v
    }
    open func availableType(from types: [NSPasteboard.PasteboardType]) -> NSPasteboard.PasteboardType? { types.first { self.types.contains($0) } }
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { types }
    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { values.first { $0.0 == type }?.1 }
}

extension NSString: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.string] }
    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { self as String }
}
extension NSURL: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { isFileURL ? [.fileURL, .URL, .string] : [.URL, .string] }
    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { type == .string ? ((self as URL).isFileURL ? path : absoluteString) : absoluteString }
}
extension NSImage: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.png, .tiff] }
    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { tiffRepresentation }
}
extension NSColor: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.color] }
    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        let c = usingColorSpace(.sRGB) ?? self
        return "\(c.redComponent) \(c.greenComponent) \(c.blueComponent) \(c.alphaComponent)"
    }
    static func fromPasteboard(_ s: String) -> NSColor? {
        let parts = s.split(separator: " ").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
    }
}

// MARK: Dragging

public struct NSDragOperation: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let copy = NSDragOperation(rawValue: 1), link = NSDragOperation(rawValue: 2), generic = NSDragOperation(rawValue: 4), `private` = NSDragOperation(rawValue: 8)
    public static let move = NSDragOperation(rawValue: 16), delete = NSDragOperation(rawValue: 32), every = NSDragOperation(rawValue: .max)
    public static let all_Obsolete = every
}
public enum NSDraggingContext: Int, Sendable { case outsideApplication, withinApplication }
public enum NSDraggingFormation: Int, Sendable { case `default`, none, pile, list, stack }
public struct NSDraggingItemEnumerationOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let concurrent = NSDraggingItemEnumerationOptions(rawValue: 1), clearNonenumeratedImages = NSDraggingItemEnumerationOptions(rawValue: 1 << 16) }
public enum NSSpringLoadingHighlight: Int, Sendable { case none, standard, emphasized }

public protocol NSDraggingInfo: AnyObject {
    var draggingDestinationWindow: NSWindow? { get }
    var draggingSourceOperationMask: NSDragOperation { get }
    var draggingLocation: NSPoint { get }
    var draggedImageLocation: NSPoint { get }
    var draggedImage: NSImage? { get }
    var draggingPasteboard: NSPasteboard { get }
    var draggingSource: Any? { get }
    var draggingSequenceNumber: Int { get }
    var draggingFormation: NSDraggingFormation { get set }
    var animatesToDestination: Bool { get set }
    var numberOfValidItemsForDrop: Int { get set }
    var springLoadingHighlight: NSSpringLoadingHighlight { get }
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void)
    func resetSpringLoading()
}

/// A drag of files over one of our views, from Larkspur.
final class DraggingInfo: NSDraggingInfo {
    let drop: Drop
    weak var view: NSView?
    let draggingPasteboard: NSPasteboard
    init(_ drop: Drop, _ view: NSView, files: [String]? = nil) {
        (self.drop, self.view) = (drop, view)
        draggingPasteboard = .forDrag(files ?? drop.files ?? [])
    }
    var draggingDestinationWindow: NSWindow? { view?.window }
    var draggingSourceOperationMask: NSDragOperation { drop.operation == .move ? [.move, .generic] : drop.isOwn ? [.copy, .move, .generic] : [.copy, .generic, .link] }
    var draggingLocation: NSPoint {
        guard let view else { return .zero }
        return view.convert(view.pointFromHost(drop.location), to: nil)
    }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { drop.isOwn ? NSDraggingSession.current?.source : nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (i, o) in (draggingPasteboard.readObjects(forClasses: classes, options: searchOptions) ?? []).enumerated() {
            guard let w = o as? NSPasteboardWriting else { continue }
            block(NSDraggingItem(pasteboardWriter: w), i, &stop)
            if stop.boolValue { break }
        }
    }
    func resetSpringLoading() {}
}

public protocol NSDraggingSource: AnyObject {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation
    func draggingSession(_ session: NSDraggingSession, willBeginAt p: NSPoint)
    func draggingSession(_ session: NSDraggingSession, movedTo p: NSPoint)
    func draggingSession(_ session: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation)
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool
}
extension NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, willBeginAt p: NSPoint) {}
    public func draggingSession(_ session: NSDraggingSession, movedTo p: NSPoint) {}
    public func draggingSession(_ session: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {}
    public func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { false }
}
/// Views that take drags; on Larkspur every view can, by overriding the methods.
public protocol NSDraggingDestination: AnyObject {}

open class NSDraggingImageComponent: NSObject, @unchecked Sendable {
    public struct Key: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let icon = Key(rawValue: "icon"), label = Key(rawValue: "label") }
    open var key: Key
    open var contents: Any?
    open var frame = NSRect.zero
    public init(key: Key) { self.key = key }
}

open class NSDraggingItem: NSObject, @unchecked Sendable {
    public let item: Any
    open var draggingFrame = NSRect.zero
    open var imageComponents: [NSDraggingImageComponent]? { image.map { let c = NSDraggingImageComponent(key: .icon); c.contents = $0; c.frame = NSRect(origin: .zero, size: draggingFrame.size); return [c] } }
    open var imageComponentsProvider: (() -> [NSDraggingImageComponent])?
    var image: NSImage?
    public init(pasteboardWriter: NSPasteboardWriting) { item = pasteboardWriter }
    open func setDraggingFrame(_ frame: NSRect, contents: Any?) { draggingFrame = frame; image = contents as? NSImage }
}

/// A drag that started in one of our views. Larkspur drags files between apps: what
/// is dragged must have file URLs on it to leave the window.
open class NSDraggingSession: NSObject, @unchecked Sendable {
    nonisolated(unsafe) static var current: NSDraggingSession?
    public let draggingPasteboard = NSPasteboard.withUniqueName()
    open var draggingFormation = NSDraggingFormation.default
    open var animatesToStartingPositionsOnCancelOrFail = true
    open var draggingLeaderIndex = 0
    open var draggingSequenceNumber: Int { 1 }
    open var draggingLocation = NSPoint.zero
    let items: [NSDraggingItem]
    weak var source: NSDraggingSource?
    init(_ items: [NSDraggingItem], source: NSDraggingSource) {
        self.items = items
        self.source = source
        super.init()
        draggingPasteboard.writeObjects(items.compactMap { $0.item as? NSPasteboardWriting })
    }
    func start(from view: NSView, event: NSEvent) {
        let files = (draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL) }.compactMap { URL(string: $0) }.filter(\.isFileURL).map(\.path)
        let frame = items.first?.draggingFrame ?? NSRect(x: 0, y: 0, width: 32, height: 32)
        let p = view.convert(event.locationInWindow, from: nil)
        draggingLocation = event.locationInWindow
        source?.draggingSession(self, willBeginAt: event.locationInWindow)
        NSDraggingSession.current = self
        let image = items.first?.image ?? view.bitmapImageRepForCachingDisplay(in: frame).map { rep -> NSImage in let i = NSImage(size: frame.size); i.addRepresentation(rep); return i }
        let grab = Point(Double(p.x - frame.minX), Double(view.isFlipped ? p.y - frame.minY : frame.maxY - p.y))
        view.host.beginDrag(files: files, size: Size(Double(frame.width), Double(frame.height)), grab: grab, ended: { [weak self] op in
            guard let self else { return }
            NSDraggingSession.current = nil
            let done: NSDragOperation = op == .move ? .move : op == .copy ? .copy : []
            source?.draggingSession(self, endedAt: draggingLocation, operation: done)
        }) { canvas in
            if let cg = image?.cgImage, let kit = Drawing.kitImage(cg) { canvas.draw(kit, in: Rect(0, 0, Double(frame.width), Double(frame.height))) }
        }
    }
    open func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (i, item) in items.enumerated() { block(item, i, &stop); if stop.boolValue { break } }
    }
}
extension NSApplication {
    /// A cursor was set, pushed or hidden: windows show it.
    func cursorChanged() { for w in windows { w.updateCursor() } }
}

// MARK: Cursors

open class NSCursor: NSObject, @unchecked Sendable {
    let shape: CursorShape
    public let image: NSImage
    public let hotSpot: NSPoint
    init(_ shape: CursorShape) { self.shape = shape; image = NSImage(size: NSSize(width: 16, height: 16)); hotSpot = .zero }
    public init(image: NSImage, hotSpot: NSPoint) { shape = .arrow; self.image = image; self.hotSpot = hotSpot }
    nonisolated(unsafe) static var stack: [NSCursor] = []
    nonisolated(unsafe) static var set_: NSCursor?
    public static var current: NSCursor? { stack.last ?? set_ }
    public static var currentSystem: NSCursor? { current }
    public static let arrow = NSCursor(.arrow), iBeam = NSCursor(.text), pointingHand = NSCursor(.pointingHand), crosshair = NSCursor(.crosshair)
    public static let openHand = NSCursor(.openHand), closedHand = NSCursor(.closedHand), resizeLeftRight = NSCursor(.resizeHorizontal), resizeUpDown = NSCursor(.resizeVertical)
    public static let resizeLeft = NSCursor(.resizeHorizontal), resizeRight = NSCursor(.resizeHorizontal), resizeUp = NSCursor(.resizeVertical), resizeDown = NSCursor(.resizeVertical)
    public static let operationNotAllowed = NSCursor(.arrow), dragLink = NSCursor(.arrow), dragCopy = NSCursor(.arrow), contextualMenu = NSCursor(.arrow), disappearingItem = NSCursor(.arrow)
    public static let iBeamCursorForVerticalLayout = NSCursor(.text)
    open func set() { NSCursor.set_ = self; NSApp.cursorChanged() }
    open func push() { NSCursor.stack.append(self); NSApp.cursorChanged() }
    open func pop() { if !NSCursor.stack.isEmpty { NSCursor.stack.removeLast() }; NSApp.cursorChanged() }
    public static func pop() { if !stack.isEmpty { stack.removeLast() }; NSApp.cursorChanged() }
    public static func hide() { hidden = true; NSApp.cursorChanged() }
    public static func unhide() { hidden = false; NSApp.cursorChanged() }
    public static func setHiddenUntilMouseMoves(_ flag: Bool) {}
    nonisolated(unsafe) static var hidden = false
}

// MARK: Sounds

open class NSSound: NSObject, @unchecked Sendable {
    public typealias Name = String
    public static func beep() { LarkspurKit.Sound.alert() }
    public let name: Name?
    let url: URL?
    open var volume: Float = 1
    open var loops = false
    open var currentTime: TimeInterval = 0
    open var duration: TimeInterval { 0 }
    open var isPlaying: Bool { process?.isRunning ?? false }
    open weak var delegate: NSSoundDelegate?
    private var process: Process?
    public init?(named name: Name) {
        self.name = name
        let found = ["aiff", "wav", "mp3", "m4a", "caf", "ogg"].lazy.compactMap { Bundle.app.url(forResource: name, withExtension: $0) }.first
        url = found
        super.init()
        if found == nil, !["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"].contains(name) { return nil }
    }
    public init?(contentsOf url: URL, byReference: Bool) { self.url = url; name = nil; super.init() }
    public init?(data: Data) {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard (try? data.write(to: u)) != nil else { return nil }
        url = u; name = nil; super.init()
    }
    /// Through PipeWire's player; the original platform's system sounds play Larkspur's alert.
    @discardableResult open func play() -> Bool {
        guard let url else { LarkspurKit.Sound.alert(); return true }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pw-play")
        p.arguments = ["--volume", String(volume), url.path]
        // The handler runs on another thread; the sound is only touched back on the main one.
        weak let sound = self
        p.terminationHandler = { _ in DispatchQueue.main.async { guard let self = sound else { return }; if self.loops { self.play() } else { self.delegate?.sound(self, didFinishPlaying: true) } } }
        do { try p.run(); process = p; return true } catch { return false }
    }
    @discardableResult open func stop() -> Bool { loops = false; process?.terminate(); return true }
    @discardableResult open func pause() -> Bool { stop() }
    @discardableResult open func resume() -> Bool { play() }
}
public protocol NSSoundDelegate: AnyObject { func sound(_ sound: NSSound, didFinishPlaying ok: Bool) }
extension NSSoundDelegate { public func sound(_ sound: NSSound, didFinishPlaying ok: Bool) {} }

// MARK: Workspace

open class NSWorkspace: NSObject, @unchecked Sendable {
    public static let shared = NSWorkspace()
    public static let didLaunchApplicationNotification = Notification.Name("NSWorkspaceDidLaunchApplicationNotification")
    public static let didTerminateApplicationNotification = Notification.Name("NSWorkspaceDidTerminateApplicationNotification")
    public static let didActivateApplicationNotification = Notification.Name("NSWorkspaceDidActivateApplicationNotification")
    public static let willSleepNotification = Notification.Name("NSWorkspaceWillSleepNotification")
    public static let didWakeNotification = Notification.Name("NSWorkspaceDidWakeNotification")
    public static let screensDidSleepNotification = Notification.Name("NSWorkspaceScreensDidSleepNotification")
    public static let screensDidWakeNotification = Notification.Name("NSWorkspaceScreensDidWakeNotification")
    public static let activeSpaceDidChangeNotification = Notification.Name("NSWorkspaceActiveSpaceDidChangeNotification")
    public static let applicationUserInfoKey = "NSWorkspaceApplicationKey"
    public let notificationCenter = NotificationCenter()
    open class OpenConfiguration: NSObject, @unchecked Sendable {
        open var activates = true
        open var arguments: [String] = []
        open var environment: [String: String] = [:]
        open var promptsUserIfNeeded = true
        open var createsNewApplicationInstance = false
        open var hides = false
        open var addsToRecentItems = true
    }
    open var runningApplications: [NSRunningApplication] { [NSRunningApplication.current] }
    open var frontmostApplication: NSRunningApplication? { NSRunningApplication.current }
    open var menuBarOwningApplication: NSRunningApplication? { NSRunningApplication.current }
    @discardableResult open func open(_ url: URL) -> Bool {
        if url.isFileURL { var ok = true; FileApps.open([url.path]) { _, _ in ok = false }; return ok }
        return launch("xdg-open", [url.absoluteString])
    }
    open func open(_ url: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        let ok = open(url)
        completionHandler?(nil, ok ? nil : CocoaError(.fileNoSuchFile))
    }
    open func open(_ urls: [URL], withApplicationAt app: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        let ok = launch(app.path, urls.map(\.path))
        completionHandler?(nil, ok ? nil : CocoaError(.fileNoSuchFile))
    }
    open func openApplication(at url: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        let ok = launch(url.path, configuration.arguments)
        completionHandler?(nil, ok ? nil : CocoaError(.fileNoSuchFile))
    }
    @discardableResult open func openFile(_ path: String) -> Bool { open(URL(fileURLWithPath: path)) }
    @discardableResult open func openFile(_ path: String, withApplication app: String?) -> Bool { open(URL(fileURLWithPath: path)) }
    @discardableResult open func selectFile(_ path: String?, inFileViewerRootedAtPath root: String) -> Bool {
        let target = path ?? root
        return launch("larkspur-files", ["--reveal", target]) || open(URL(fileURLWithPath: (target as NSString).deletingLastPathComponent))
    }
    open func activateFileViewerSelecting(_ urls: [URL]) { for u in urls { selectFile(u.path, inFileViewerRootedAtPath: "") } }
    open func icon(forFile path: String) -> NSImage { NSImage(named: (path as NSString).pathExtension.isEmpty ? NSImage.folderName : "NSGenericDocument") ?? NSImage(size: NSSize(width: 32, height: 32)) }
    open func icon(for type: UTType) -> NSImage { icon(forFile: "x." + (type.preferredFilenameExtension ?? "")) }
    open func icon(forFiles paths: [String]) -> NSImage? { paths.first.map(icon(forFile:)) }
    open func urlForApplication(withBundleIdentifier id: String) -> URL? { nil }
    open func urlForApplication(toOpen url: URL) -> URL? { nil }
    open func urlsForApplications(toOpen url: URL) -> [URL] { [] }
    open func recycle(_ urls: [URL], completionHandler: (([URL: URL], Error?) -> Void)? = nil) {
        var done: [URL: URL] = [:]
        var failure: Error?
        for u in urls {
            if let out = Trash.move(u.path) { done[u] = URL(fileURLWithPath: out) }
            else { failure = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: u.path]) }
        }
        completionHandler?(done, failure)
    }
    open func isFilePackage(atPath path: String) -> Bool { ["app", "bundle", "framework", "rtfd", "pages"].contains((path as NSString).pathExtension) }
    open func type(ofFile path: String) throws -> String { UTType(filenameExtension: (path as NSString).pathExtension)?.identifier ?? "public.data" }
    open func setDesktopImageURL(_ url: URL, for screen: NSScreen, options: [String: Any]) throws {}
    open func desktopImageURL(for screen: NSScreen) -> URL? { nil }
    open var accessibilityDisplayShouldReduceMotion: Bool { false }
    open var accessibilityDisplayShouldIncreaseContrast: Bool { false }
    open var accessibilityDisplayShouldReduceTransparency: Bool { false }
    open var accessibilityDisplayShouldDifferentiateWithoutColor: Bool { false }
    open var accessibilityDisplayShouldInvertColors: Bool { false }
    open var isVoiceOverEnabled: Bool { false }
    private func launch(_ program: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: program.hasPrefix("/") ? program : "/usr/bin/env")
        p.arguments = program.hasPrefix("/") ? args : [program] + args
        return (try? p.run()) != nil
    }
}

// MARK: Activities

open class NSUserActivity: NSObject, @unchecked Sendable {
    public let activityType: String
    open var title: String?
    open var userInfo: [AnyHashable: Any]?
    open var webpageURL: URL?
    open var isEligibleForHandoff = false
    open var isEligibleForSearch = false
    open var isEligibleForPublicIndexing = false
    open var needsSave = false
    open var keywords: Set<String> = []
    open var requiredUserInfoKeys: Set<String>?
    open weak var delegate: AnyObject?
    public init(activityType: String) { self.activityType = activityType }
    open func becomeCurrent() {}
    open func resignCurrent() {}
    open func invalidate() {}
    open func addUserInfoEntries(from d: [AnyHashable: Any]) { userInfo = (userInfo ?? [:]).merging(d) { $1 } }
}
