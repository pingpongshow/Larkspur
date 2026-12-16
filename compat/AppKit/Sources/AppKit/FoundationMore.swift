import Foundation

// Foundation on Linux leaves out a few classes that AppKit apps lean on; these are they.

/// Undo and redo, in groups: by default one group for each pass of the event loop.
open class UndoManager: NSObject, @unchecked Sendable {
    public static let didUndoChangeNotification = Notification.Name("NSUndoManagerDidUndoChangeNotification")
    public static let didRedoChangeNotification = Notification.Name("NSUndoManagerDidRedoChangeNotification")
    public static let willUndoChangeNotification = Notification.Name("NSUndoManagerWillUndoChangeNotification")
    public static let willRedoChangeNotification = Notification.Name("NSUndoManagerWillRedoChangeNotification")
    public static let checkpointNotification = Notification.Name("NSUndoManagerCheckpointNotification")
    public static let didOpenUndoGroupNotification = Notification.Name("NSUndoManagerDidOpenUndoGroupNotification")
    public static let didCloseUndoGroupNotification = Notification.Name("NSUndoManagerDidCloseUndoGroupNotification")
    public static let willCloseUndoGroupNotification = Notification.Name("NSUndoManagerWillCloseUndoGroupNotification")
    public static let groupIsDiscardableKey = "NSUndoManagerGroupIsDiscardableKey"

    struct Action { weak var target: AnyObject?; let run: (AnyObject) -> Void }
    final class Group {
        var actions: [Action] = []
        var name = ""
        var discardable = false
        var parent: Group?
        init(parent: Group?) { self.parent = parent }
    }
    private var undoStack: [Group] = []
    private var redoStack: [Group] = []
    private var open: Group?
    private var disabled = 0
    private var autoGroupScheduled = false
    open private(set) var isUndoing = false
    open private(set) var isRedoing = false
    open var groupsByEvent = true
    open var levelsOfUndo = 0 { didSet { trim() } }
    open var runLoopModes: [RunLoop.Mode] = [.default]

    public override init() { super.init() }

    open var canUndo: Bool { !undoStack.isEmpty || (open.map { !$0.actions.isEmpty } ?? false) }
    open var canRedo: Bool { !redoStack.isEmpty }
    open var isUndoRegistrationEnabled: Bool { disabled == 0 }
    open func disableUndoRegistration() { disabled += 1 }
    open func enableUndoRegistration() { disabled = max(0, disabled - 1) }
    open var groupingLevel: Int {
        var n = 0, g = open
        while let cur = g { n += 1; g = cur.parent }
        return n
    }

    open func beginUndoGrouping() {
        open = Group(parent: open)
        NotificationCenter.default.post(name: Self.didOpenUndoGroupNotification, object: self)
    }
    open func endUndoGrouping() {
        guard let g = open else { return }
        NotificationCenter.default.post(name: Self.willCloseUndoGroupNotification, object: self, userInfo: g.discardable ? [Self.groupIsDiscardableKey: true] : nil)
        open = g.parent
        if let parent = g.parent {
            parent.actions.append(contentsOf: g.actions)
            if parent.name.isEmpty { parent.name = g.name }
        } else if !g.actions.isEmpty {
            if isUndoing { redoStack.append(g) } else {
                undoStack.append(g)
                if !isRedoing { redoStack.removeAll() }
                trim()
            }
        }
        NotificationCenter.default.post(name: Self.didCloseUndoGroupNotification, object: self, userInfo: g.discardable ? [Self.groupIsDiscardableKey: true] : nil)
    }
    private func trim() { if levelsOfUndo > 0, undoStack.count > levelsOfUndo { undoStack.removeFirst(undoStack.count - levelsOfUndo) } }

    /// Opens a group for this pass of the event loop, if none is open and grouping is by event.
    private func ensureGroup() {
        guard open == nil else { return }
        if groupsByEvent && !isUndoing && !isRedoing {
            beginUndoGrouping()
            if !autoGroupScheduled {
                autoGroupScheduled = true
                RunLoop.main.perform(inModes: runLoopModes) { [weak self] in
                    guard let self else { return }
                    self.autoGroupScheduled = false
                    while self.open != nil { self.endUndoGrouping() }
                }
            }
        } else { beginUndoGrouping() }
    }
    private func add(_ action: Action) {
        guard disabled == 0 else { return }
        ensureGroup()
        open?.actions.append(action)
    }

    open func registerUndo<Target: AnyObject>(withTarget target: Target, handler: @escaping (Target) -> Void) {
        add(Action(target: target) { handler($0 as! Target) })
    }
    open func registerUndo(withTarget target: Any, selector: Selector, object: Any?) {
        let t = target as AnyObject
        add(Action(target: t) { ObjCRuntime.perform($0, selector, [object]) })
    }
    open func setActionName(_ name: String) { (open ?? undoStack.last)?.name = name }
    open func setActionIsDiscardable(_ discardable: Bool) { open?.discardable = discardable }
    open var undoActionIsDiscardable: Bool { undoStack.last?.discardable ?? false }
    open var redoActionIsDiscardable: Bool { redoStack.last?.discardable ?? false }
    open var undoActionName: String { undoStack.last?.name ?? "" }
    open var redoActionName: String { redoStack.last?.name ?? "" }
    open var undoMenuItemTitle: String { undoMenuTitle(forUndoActionName: undoActionName) }
    open var redoMenuItemTitle: String { redoMenuTitle(forUndoActionName: redoActionName) }
    open func undoMenuTitle(forUndoActionName name: String) -> String { name.isEmpty ? "Undo" : "Undo \(name)" }
    open func redoMenuTitle(forUndoActionName name: String) -> String { name.isEmpty ? "Redo" : "Redo \(name)" }

    /// Closes the open group, then undoes the last one.
    open func undo() {
        while open?.parent != nil { endUndoGrouping() }
        if open != nil { endUndoGrouping() }
        undoNestedGroup()
    }
    open func undoNestedGroup() {
        guard let g = undoStack.popLast() else { return }
        NotificationCenter.default.post(name: Self.willUndoChangeNotification, object: self)
        isUndoing = true
        beginUndoGrouping()
        for a in g.actions.reversed() { if let t = a.target { a.run(t) } }
        open?.name = g.name
        endUndoGrouping()
        isUndoing = false
        NotificationCenter.default.post(name: Self.didUndoChangeNotification, object: self)
    }
    open func redo() {
        guard let g = redoStack.popLast() else { return }
        NotificationCenter.default.post(name: Self.willRedoChangeNotification, object: self)
        isRedoing = true
        beginUndoGrouping()
        for a in g.actions.reversed() { if let t = a.target { a.run(t) } }
        open?.name = g.name
        endUndoGrouping()
        isRedoing = false
        NotificationCenter.default.post(name: Self.didRedoChangeNotification, object: self)
    }
    open func removeAllActions() { undoStack.removeAll(); redoStack.removeAll(); open = nil }
    open func removeAllActions(withTarget target: Any) {
        let t = target as AnyObject
        for g in undoStack + redoStack { g.actions.removeAll { $0.target === t || $0.target == nil } }
        undoStack.removeAll { $0.actions.isEmpty }
        redoStack.removeAll { $0.actions.isEmpty }
    }
}

/// A file, a folder of them or a link, in memory, as document packages are read and written.
open class FileWrapper: NSObject, @unchecked Sendable {
    public struct ReadingOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let immediate = ReadingOptions(rawValue: 1), withoutMapping = ReadingOptions(rawValue: 2) }
    public struct WritingOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let atomic = WritingOptions(rawValue: 1), withNameUpdating = WritingOptions(rawValue: 2) }
    enum Kind { case file(Data), folder([String: FileWrapper]), link(URL) }
    var kind: Kind
    open var filename: String?
    open var preferredFilename: String?
    open var fileAttributes: [String: Any] = [:]

    public init(regularFileWithContents contents: Data) { kind = .file(contents); super.init() }
    public init(directoryWithFileWrappers children: [String: FileWrapper]) {
        for (name, w) in children { if w.preferredFilename == nil { w.preferredFilename = name }; if w.filename == nil { w.filename = name } }
        kind = .folder(children)
        super.init()
    }
    public init(symbolicLinkWithDestinationURL url: URL) { kind = .link(url); super.init() }
    public init(url: URL, options: ReadingOptions = []) throws {
        let fm = FileManager.default
        let path = url.path
        if let dest = try? fm.destinationOfSymbolicLink(atPath: path) { kind = .link(URL(fileURLWithPath: dest)) }
        else {
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isFolder) else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path]) }
            if isFolder.boolValue {
                var children: [String: FileWrapper] = [:]
                for name in try fm.contentsOfDirectory(atPath: path) { children[name] = try FileWrapper(url: url.appendingPathComponent(name), options: options) }
                kind = .folder(children)
            } else { kind = .file(try Data(contentsOf: url)) }
        }
        filename = url.lastPathComponent
        preferredFilename = filename
        super.init()
    }
    public convenience init?(serializedRepresentation data: Data) { self.init(regularFileWithContents: data) }

    open var isRegularFile: Bool { if case .file = kind { return true }; return false }
    open var isDirectory: Bool { if case .folder = kind { return true }; return false }
    open var isSymbolicLink: Bool { if case .link = kind { return true }; return false }
    open var regularFileContents: Data? { if case .file(let d) = kind { return d }; return nil }
    open var fileWrappers: [String: FileWrapper]? { if case .folder(let c) = kind { return c }; return nil }
    open var symbolicLinkDestinationURL: URL? { if case .link(let u) = kind { return u }; return nil }
    open var serializedRepresentation: Data? { regularFileContents }

    @discardableResult
    open func addFileWrapper(_ child: FileWrapper) -> String {
        guard case .folder(var children) = kind else { return "" }
        var name = child.preferredFilename ?? child.filename ?? UUID().uuidString
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while children[name] != nil { name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"; n += 1 }
        child.filename = name
        children[name] = child
        kind = .folder(children)
        return name
    }
    @discardableResult
    open func addRegularFile(withContents data: Data, preferredFilename name: String) -> String {
        let w = FileWrapper(regularFileWithContents: data)
        w.preferredFilename = name
        return addFileWrapper(w)
    }
    open func removeFileWrapper(_ child: FileWrapper) {
        guard case .folder(var children) = kind else { return }
        children = children.filter { $0.value !== child }
        kind = .folder(children)
    }
    open func keyForChildFileWrapper(_ child: FileWrapper) -> String? { fileWrappers?.first { $0.value === child }?.key }
    open func matchesContents(of url: URL) -> Bool {
        guard let other = try? FileWrapper(url: url) else { return false }
        switch (kind, other.kind) {
        case (.file(let a), .file(let b)): return a == b
        case (.link(let a), .link(let b)): return a == b
        case (.folder(let a), .folder(let b)): return Set(a.keys) == Set(b.keys)
        default: return false
        }
    }
    open func needsToBeUpdated(fromPath url: URL) -> Bool { !matchesContents(of: url) }
    open func read(from url: URL, options: ReadingOptions = []) throws {
        let fresh = try FileWrapper(url: url, options: options)
        kind = fresh.kind
    }
    open func write(to url: URL, options: WritingOptions = [], originalContentsURL: URL?) throws {
        let fm = FileManager.default
        switch kind {
        case .file(let data): try data.write(to: url, options: options.contains(.atomic) ? .atomic : [])
        case .link(let dest):
            try? fm.removeItem(at: url)
            try fm.createSymbolicLink(at: url, withDestinationURL: dest)
        case .folder(let children):
            if options.contains(.atomic), fm.fileExists(atPath: url.path) {
                let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
                try fm.createDirectory(at: temp, withIntermediateDirectories: true)
                for (name, child) in children { try child.write(to: temp.appendingPathComponent(name), options: options.subtracting(.atomic), originalContentsURL: nil) }
                _ = try fm.replaceItemAt(url, withItemAt: temp)
            } else {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                for (name, child) in children { try child.write(to: url.appendingPathComponent(name), options: options, originalContentsURL: nil) }
            }
        }
        if options.contains(.withNameUpdating) { filename = url.lastPathComponent }
    }
}


extension NSNotification.Name {
    public static let NSUndoManagerDidCloseUndoGroup = UndoManager.didCloseUndoGroupNotification
    public static let NSUndoManagerDidOpenUndoGroup = UndoManager.didOpenUndoGroupNotification
    public static let NSUndoManagerDidUndoChange = UndoManager.didUndoChangeNotification
    public static let NSUndoManagerDidRedoChange = UndoManager.didRedoChangeNotification
    public static let NSUndoManagerWillUndoChange = UndoManager.willUndoChangeNotification
    public static let NSUndoManagerWillRedoChange = UndoManager.willRedoChangeNotification
    public static let NSUndoManagerCheckpoint = UndoManager.checkpointNotification
}
