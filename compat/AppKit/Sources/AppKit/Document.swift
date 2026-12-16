import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit
import LarkspurSystem
import UniformTypeIdentifiers

/// One document: its data, its windows, and saving, reverting and closing it.
open class NSDocument: NSObject, NSUserInterfaceValidations, @unchecked Sendable {
    public enum ChangeType: UInt, Sendable { case changeDone, changeUndone, changeRedone, changeCleared, changeReadOtherContents, changeAutosaved, changeDiscardable = 256 }
    public enum SaveOperationType: UInt, Sendable { case saveOperation, saveAsOperation, saveToOperation, autosaveInPlaceOperation, autosaveElsewhereOperation, autosaveAsOperation }

    open var fileURL: URL? { didSet { for wc in windowControllers { wc.synchronizeWindowTitleWithDocumentName() } } }
    open var fileType: String?
    open var fileModificationDate: Date?
    open var displayName: String {
        get { displayNameStore ?? fileURL.map { $0.deletingPathExtension().lastPathComponent } ?? untitledName }
        set { displayNameStore = newValue }
    }
    private var displayNameStore: String?
    private lazy var untitledName: String = NSDocumentController.shared.nextUntitledName()
    public private(set) var windowControllers: [NSWindowController] = []
    open var windowForSheet: NSWindow? { windowControllers.first?.window ?? NSApp.mainWindow }
    open var windowNibName: NSNibName? { nil }
    open var hasUndoManager = true
    open var undoManager: UndoManager? {
        get {
            if undoStore == nil, hasUndoManager {
                let u = UndoManager()
                undoStore = u
                observeUndo(u)
            }
            return undoStore
        }
        set { undoStore = newValue; if let newValue { observeUndo(newValue) } }
    }
    private var undoStore: UndoManager?
    private var observers: [NSObjectProtocol] = []
    /// Changes since the last save: undo takes one away, as AppKit does.
    private var changeCount = 0 { didSet { if (oldValue == 0) != (changeCount == 0) { editedChanged() } } }
    open var isDocumentEdited: Bool { changeCount != 0 }
    open var hasUnautosavedChanges: Bool { isDocumentEdited }
    open var isDraft = false
    open var isLocked: Bool { false }
    open var isInViewingMode: Bool { false }
    open var isEntireFileLoaded: Bool { true }
    open var autosavingFileType: String? { fileType }
    open var autosavedContentsFileURL: URL?
    open var keepBackupFile: Bool { false }
    open var printInfo = NSPrintInfo.shared
    open var fileNameExtensionWasHiddenInLastRunSavePanel: Bool { false }
    open var userActivity: NSUserActivity?
    open class var autosavesInPlace: Bool { false }
    open class var autosavesDrafts: Bool { false }
    open class var preservesVersions: Bool { false }
    open class var usesUbiquitousStorage: Bool { false }
    open class var readableTypes: [String] { NSDocumentController.shared.types(for: self).readable }
    open class var writableTypes: [String] { NSDocumentController.shared.types(for: self).writable }
    open class func isNativeType(_ t: String) -> Bool { writableTypes.contains(t) }
    open class func canConcurrentlyReadDocuments(ofType t: String) -> Bool { false }

    public override init() { super.init() }
    public convenience init(type: String) throws { self.init(); fileType = type }
    public convenience init(contentsOf url: URL, ofType type: String) throws {
        self.init()
        (fileURL, fileType) = (url, type)
        try read(from: url, ofType: type)
        fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
    public convenience init(for url: URL?, withContentsOf contents: URL, ofType type: String) throws {
        try self.init(contentsOf: contents, ofType: type)
        fileURL = url
    }

    private func observeUndo(_ u: UndoManager) {
        let c = NotificationCenter.default
        observers.append(c.addObserver(forName: UndoManager.didCloseUndoGroupNotification, object: u, queue: nil) { [weak self] _ in self?.updateChangeCount(.changeDone) })
        observers.append(c.addObserver(forName: UndoManager.didUndoChangeNotification, object: u, queue: nil) { [weak self] _ in self?.updateChangeCount(.changeUndone) })
        observers.append(c.addObserver(forName: UndoManager.didRedoChangeNotification, object: u, queue: nil) { [weak self] _ in self?.updateChangeCount(.changeRedone) })
    }
    deinit { for o in observers { NotificationCenter.default.removeObserver(o) } }

    // MARK: Reading and writing: subclasses override one of each.

    open func read(from data: Data, ofType type: String) throws { throw NSDocument.unimplemented("read(from:ofType:)") }
    open func read(from wrapper: FileWrapper, ofType type: String) throws {
        guard let data = wrapper.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        try read(from: data, ofType: type)
    }
    open func read(from url: URL, ofType type: String) throws {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            try read(from: FileWrapper(url: url, options: .immediate), ofType: type)
        } else {
            try read(from: Data(contentsOf: url), ofType: type)
        }
    }
    open func data(ofType type: String) throws -> Data { throw NSDocument.unimplemented("data(ofType:)") }
    open func fileWrapper(ofType type: String) throws -> FileWrapper { FileWrapper(regularFileWithContents: try data(ofType: type)) }
    open func write(to url: URL, ofType type: String) throws {
        let wrapper = try fileWrapper(ofType: type)
        if wrapper.isDirectory { try wrapper.write(to: url, options: .atomic, originalContentsURL: nil) }
        else { try (wrapper.regularFileContents ?? Data()).write(to: url, options: .atomic) }
    }
    open func write(to url: URL, ofType type: String, for op: SaveOperationType, originalContentsURL: URL?) throws { try write(to: url, ofType: type) }
    open func writeSafely(to url: URL, ofType type: String, for op: SaveOperationType) throws { try write(to: url, ofType: type, for: op, originalContentsURL: fileURL) }
    open func revert(toContentsOf url: URL, ofType type: String) throws {
        try read(from: url, ofType: type)
        updateChangeCount(.changeCleared)
        undoManager?.removeAllActions()
    }
    static func unimplemented(_ what: String) -> Error {
        NSError(domain: NSCocoaErrorDomain, code: CocoaError.featureUnsupported.rawValue, userInfo: [NSLocalizedDescriptionKey: "The document cannot do this: \(what) is missing."])
    }

    // MARK: Windows

    open func makeWindowControllers() {
        if let name = windowNibName {
            let wc = NSWindowController(windowNibName: name, owner: self)
            addWindowController(wc)
        } else if let sb = NSDocumentController.shared.storyboardForDocuments, let wc = sb.instantiateInitialController() as? NSWindowController {
            addWindowController(wc)
            if let vc = wc.contentViewController { vc.representedObject = self }
        }
    }
    open func windowControllerWillLoadNib(_ wc: NSWindowController) {}
    open func windowControllerDidLoadNib(_ wc: NSWindowController) {}
    open func addWindowController(_ wc: NSWindowController) {
        guard !windowControllers.contains(where: { $0 === wc }) else { return }
        windowControllers.append(wc)
        wc.document = self
    }
    open func removeWindowController(_ wc: NSWindowController) { windowControllers.removeAll { $0 === wc }; if wc.document === self { wc.document = nil } }
    open func showWindows() {
        for wc in windowControllers {
            if wc.windowNibName != nil, !wc.isWindowLoaded { windowControllerWillLoadNib(wc); wc.loadWindowIfNeeded(); windowControllerDidLoadNib(wc) }
            wc.showWindow(self)
        }
    }
    open func setWindow(_ w: NSWindow?) { windowControllers.first?.window = w }
    private func editedChanged() {
        for wc in windowControllers { wc.setDocumentEdited(isDocumentEdited) }
    }
    open func updateChangeCount(_ change: ChangeType) {
        switch change {
        case .changeDone, .changeRedone: changeCount += 1
        case .changeUndone: changeCount -= 1
        case .changeCleared, .changeAutosaved: changeCount = 0
        default: break
        }
    }
    open func changeCountToken(for op: SaveOperationType) -> Any { changeCount }
    open func updateChangeCount(withToken token: Any, for op: SaveOperationType) { if let t = token as? Int, t == changeCount { changeCount = 0 } }

    // MARK: Saving

    open func save(_ sender: Any?) {
        if fileURL == nil || isDraft { return saveAs(sender) }
        save(to: fileURL!, ofType: fileType ?? defaultType, for: .saveOperation) { [weak self] error in if let error { self?.presentError(error) } }
    }
    open func saveAs(_ sender: Any?) {
        runSavePanel(for: .saveAsOperation) { [weak self] _ in _ = self }
    }
    open func saveTo(_ sender: Any?) { runSavePanel(for: .saveToOperation) { _ in } }
    open func duplicate(_ sender: Any?) { if let copy = try? duplicate() { copy.showWindows() } }
    open func duplicate() throws -> NSDocument {
        let type = fileType ?? defaultType
        let data = try data(ofType: type)
        let copy = try NSDocumentController.shared.makeUntitledDocument(ofType: type)
        try copy.read(from: data, ofType: type)
        NSDocumentController.shared.addDocument(copy)
        copy.makeWindowControllers()
        return copy
    }
    open func rename(_ sender: Any?) { saveAs(sender) }
    open func move(_ sender: Any?) { saveAs(sender) }
    open func revertToSaved(_ sender: Any?) {
        guard let url = fileURL, let type = fileType else { return }
        let alert = NSAlert()
        alert.messageText = "Revert to the last saved version of “\(displayName)”?"
        alert.informativeText = "Your current changes will be lost."
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        let go: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            do { try revert(toContentsOf: url, ofType: type) } catch { presentError(error) }
        }
        if let w = windowForSheet { alert.beginSheetModal(for: w, completionHandler: go) } else { go(alert.runModal()) }
    }
    open func browseDocumentVersions(_ sender: Any?) {}
    open func lock(_ sender: Any?) {}
    open func unlock(_ sender: Any?) {}
    open func printDocument(_ sender: Any?) { print(withSettings: [:], showPrintPanel: true, delegate: nil, didPrint: nil, contextInfo: nil) }
    open func runPageLayout(_ sender: Any?) {}
    open func print(withSettings settings: [NSPrintInfo.AttributeKey: Any], showPrintPanel: Bool, delegate: Any?, didPrint: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let op = try? printOperation(withSettings: settings) else { return }
        op.showsPrintPanel = showPrintPanel
        op.run()
    }
    open func printOperation(withSettings settings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let view = windowControllers.first?.window?.contentView else { throw NSDocument.unimplemented("printOperation(withSettings:)") }
        let op = NSPrintOperation(view: view, printInfo: printInfo)
        op.jobTitle = displayName
        return op
    }
    var defaultType: String { fileType ?? type(of: self).writableTypes.first ?? NSDocumentController.shared.defaultType ?? "public.data" }
    open func fileNameExtension(forType type: String, saveOperation: SaveOperationType) -> String? {
        NSDocumentController.shared.documentTypes.first { $0.name == type || $0.utis.contains(type) }?.extensions.first ?? UTType(type)?.preferredFilenameExtension
    }
    open var fileTypeFromLastRunSavePanel: String? { fileType }
    open func prepareSavePanel(_ panel: NSSavePanel) -> Bool { true }
    open var shouldRunSavePanelWithAccessoryView: Bool { true }
    open func runModalSavePanel(for op: SaveOperationType, delegate: Any?, didSave: Selector?, contextInfo: UnsafeMutableRawPointer?) { runSavePanel(for: op) { _ in } }
    func runSavePanel(for op: SaveOperationType, then: @escaping (Bool) -> Void) {
        let panel = NSSavePanel()
        let type = defaultType
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? (displayName + (fileNameExtension(forType: type, saveOperation: op).map { "." + $0 } ?? ""))
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        if let ext = fileNameExtension(forType: type, saveOperation: op), let t = UTType(filenameExtension: ext) { panel.allowedContentTypes = [t] }
        guard prepareSavePanel(panel) else { return then(false) }
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard let self, r == .OK, let url = panel.url else { return then(false) }
            save(to: url, ofType: type, for: op) { [weak self] error in
                if let error { self?.presentError(error) }
                then(error == nil)
            }
        }
        if let w = windowForSheet { panel.beginSheetModal(for: w, completionHandler: done) } else { done(panel.runModal()) }
    }
    open func save(to url: URL, ofType type: String, for op: SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        do {
            let token = changeCountToken(for: op)
            try writeSafely(to: url, ofType: type, for: op)
            if op != .saveToOperation {
                (fileURL, fileType) = (url, type)
                fileModificationDate = Date()
                isDraft = false
                updateChangeCount(withToken: token, for: op)
                NSDocumentController.shared.noteNewRecentDocument(self)
            }
            completionHandler(nil)
        } catch { completionHandler(error) }
    }
    open func autosave(withImplicitCancellability: Bool, completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }
    open func checkAutosavingSafety() throws {}
    open func scheduleAutosaving() {}

    // MARK: Closing

    /// Asks to save the changes first; `then` gets whether it may close.
    open func canClose(withDelegate delegate: Any?, shouldClose: Selector?, contextInfo: UnsafeMutableRawPointer?, _ then: @escaping (Bool) -> Void = { _ in }) {
        guard isDocumentEdited else { return then(true) }
        let alert = NSAlert()
        alert.messageText = "Do you want to keep the changes you made to “\(displayName)”?"
        alert.informativeText = "Your changes will be lost if you don’t keep them."
        alert.addButton(withTitle: "Save")
        let dont = alert.addButton(withTitle: "Don’t Save")
        dont.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard let self else { return then(false) }
            switch r {
            case .alertFirstButtonReturn:
                if fileURL == nil { runSavePanel(for: .saveOperation, then: then) }
                else {
                    save(to: fileURL!, ofType: fileType ?? defaultType, for: .saveOperation) { [weak self] e in
                        if let e { self?.presentError(e) }
                        then(e == nil)
                    }
                }
            case .alertSecondButtonReturn: then(true)
            default: then(false)
            }
        }
        if let w = windowForSheet { alert.beginSheetModal(for: w, completionHandler: answer) } else { answer(alert.runModal()) }
    }
    open func close() {
        let controllers = windowControllers
        windowControllers = []
        for wc in controllers { wc.document = nil; wc.close() }
        NSDocumentController.shared.removeDocument(self)
    }
    open func performClose(_ sender: Any?) { canClose(withDelegate: nil, shouldClose: nil, contextInfo: nil) { [weak self] ok in if ok { self?.close() } } }
    open func shouldCloseWindowController(_ wc: NSWindowController, delegate: Any?, shouldClose: Selector?, contextInfo: UnsafeMutableRawPointer?) {}

    // MARK: Errors and menus

    @discardableResult open func presentError(_ error: Error) -> Bool { NSAlert(error: willPresentError(error)).runModal(); return false }
    open func presentError(_ error: Error, modalFor window: NSWindow, delegate: Any?, didPresent: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        NSAlert(error: willPresentError(error)).beginSheetModal(for: window, completionHandler: nil)
    }
    open func willPresentError(_ error: Error) -> Error { error }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action?.name {
        case "revertDocumentToSaved:", "revertToSaved:": return fileURL != nil && isDocumentEdited
        case "saveDocument:", "save:": return true
        default: return true
        }
    }
    open func validateMenuItem(_ item: NSMenuItem) -> Bool { validateUserInterfaceItem(item) }
    // The menu commands under their AppKit names.
    open func saveDocument(_ sender: Any?) { save(sender) }
    open func saveDocumentAs(_ sender: Any?) { saveAs(sender) }
    open func saveDocumentTo(_ sender: Any?) { saveTo(sender) }
    open func revertDocumentToSaved(_ sender: Any?) { revertToSaved(sender) }
    open func runModalPageLayout(with info: NSPrintInfo, delegate: Any?, didRun: Selector?, contextInfo: UnsafeMutableRawPointer?) {}
    open func updateUserActivityState(_ activity: NSUserActivity) {}
    open func restoreUserActivityState(_ activity: NSUserActivity) {}
    open func performActivity(withSynchronousWaiting wait: Bool, using block: @escaping (@escaping () -> Void) -> Void) { block {} }
    open func continueActivityUsing(_ block: () -> Void) { block() }
    open func continueAsynchronousWorkOnMainThread(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }
    open func performSynchronousFileAccess(_ block: () -> Void) { block() }
    open func performAsynchronousFileAccess(_ block: @escaping (@escaping () -> Void) -> Void) { block {} }
}

/// The documents an app has open, and the File menu's New, Open and Open Recent.
open class NSDocumentController: NSObject, NSUserInterfaceValidations, @unchecked Sendable {
    nonisolated(unsafe) private static var made: NSDocumentController?
    nonisolated(unsafe) static var isMade: Bool { made != nil }
    /// The shared one: the first made, which may be the app's own subclass.
    public static var shared: NSDocumentController { made ?? NSDocumentController() }
    public override init() { super.init(); if NSDocumentController.made == nil { NSDocumentController.made = self } }

    /// The kinds of documents in Info.plist's CFBundleDocumentTypes.
    struct DocumentType {
        var name: String, role: String, className: String?, extensions: [String], utis: [String]
    }
    lazy var documentTypes: [DocumentType] = {
        guard let list = Bundle.app.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] else { return [] }
        let exported = (Bundle.app.infoDictionary?["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []) + (Bundle.app.infoDictionary?["UTImportedTypeDeclarations"] as? [[String: Any]] ?? [])
        return list.map { t in
            let utis = t["LSItemContentTypes"] as? [String] ?? []
            var exts = t["CFBundleTypeExtensions"] as? [String] ?? []
            for u in utis {
                if let decl = exported.first(where: { $0["UTTypeIdentifier"] as? String == u }), let tags = decl["UTTypeTagSpecification"] as? [String: Any] {
                    exts += (tags["public.filename-extension"] as? [String]) ?? ((tags["public.filename-extension"] as? String).map { [$0] } ?? [])
                } else if let e = UTType(u)?.preferredFilenameExtension { exts.append(e) }
            }
            let name = t["CFBundleTypeName"] as? String ?? utis.first ?? "Document"
            return DocumentType(name: name, role: t["CFBundleTypeRole"] as? String ?? "Editor", className: t["NSDocumentClass"] as? String, extensions: exts, utis: utis)
        }
    }()
    static var hasDocumentTypes: Bool { !shared.documentTypes.isEmpty && shared.documentTypes.contains { $0.className != nil } }
    var storyboardForDocuments: NSStoryboard? {
        (Bundle.app.infoDictionary?["NSMainStoryboardFile"] as? String).flatMap { NSStoryboard(name: $0, bundle: nil) as NSStoryboard? }
    }
    func types(for cls: NSDocument.Type) -> (readable: [String], writable: [String]) {
        let name = ObjCRuntime.name(of: cls)
        let mine = documentTypes.filter { $0.className.map { $0 == name || $0.hasSuffix("." + name) } ?? false }
        let ids = { (t: DocumentType) in t.utis.isEmpty ? [t.name] : t.utis }
        return (mine.flatMap(ids), mine.filter { $0.role == "Editor" }.flatMap(ids))
    }

    public private(set) var documents: [NSDocument] = []
    open var currentDocument: NSDocument? { (NSApp.mainWindow?.windowController?.document as? NSDocument) ?? documents.last }
    open var hasEditedDocuments: Bool { documents.contains(where: \.isDocumentEdited) }
    open var defaultType: String? { documentTypes.first { $0.role == "Editor" }.map { $0.utis.first ?? $0.name } }
    open var documentClassNames: [String] { documentTypes.compactMap(\.className) }
    open var autosavingDelay: TimeInterval = 0
    open var maximumRecentDocumentCount: Int { 10 }
    private var untitledCount = 0
    func nextUntitledName() -> String { untitledCount += 1; return untitledCount == 1 ? "Untitled" : "Untitled \(untitledCount)" }

    open func documentClass(forType type: String) -> AnyClass? {
        let t = documentTypes.first { $0.utis.contains(type) || $0.name == type } ?? documentTypes.first { $0.className != nil }
        guard let name = t?.className else { return nil }
        return ObjCRuntime.classes[name]?.type ?? ObjCRuntime.classes[name.components(separatedBy: ".").last ?? name]?.type ?? NSClassFromString(name)
    }
    open func typeForContents(of url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        if let t = documentTypes.first(where: { $0.extensions.map { $0.lowercased() }.contains(ext) }) { return t.utis.first ?? t.name }
        if let t = documentTypes.first(where: { $0.extensions.contains("*") }) { return t.utis.first ?? t.name }
        if let d = defaultType { return d }
        throw CocoaError(.fileReadUnknown)
    }
    open func displayName(forType type: String) -> String? { documentTypes.first { $0.utis.contains(type) || $0.name == type }?.name }
    private func make(_ type: String) throws -> NSDocument {
        guard let cls = documentClass(forType: type), let info = ObjCRuntime.classes[ObjCRuntime.name(of: cls)], let doc = info.make(nil) as? NSDocument else {
            throw NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadUnknown.rawValue, userInfo: [NSLocalizedDescriptionKey: "There is no kind of document for “\(type)”."])
        }
        return doc
    }
    open func makeUntitledDocument(ofType type: String) throws -> NSDocument { let d = try make(type); d.fileType = type; return d }
    open func makeDocument(withContentsOf url: URL, ofType type: String) throws -> NSDocument {
        let d = try make(type)
        (d.fileURL, d.fileType) = (url, type)
        try d.read(from: url, ofType: type)
        d.fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return d
    }
    open func addDocument(_ d: NSDocument) { if !documents.contains(where: { $0 === d }) { documents.append(d) } }
    open func removeDocument(_ d: NSDocument) { documents.removeAll { $0 === d } }
    open func document(for url: URL) -> NSDocument? { documents.first { $0.fileURL?.standardizedFileURL == url.standardizedFileURL } }
    open func document(for window: NSWindow) -> NSDocument? { window.windowController?.document as? NSDocument }

    @discardableResult open func openUntitledDocumentAndDisplay(_ display: Bool) throws -> NSDocument {
        guard let type = defaultType else { throw CocoaError(.fileReadUnknown) }
        let d = try makeUntitledDocument(ofType: type)
        addDocument(d)
        d.makeWindowControllers()
        if display { d.showWindows() }
        return d
    }
    open func newDocument(_ sender: Any?) {
        do { try openUntitledDocumentAndDisplay(true) } catch { presentError(error) }
    }
    open func openDocument(_ sender: Any?) {
        beginOpenPanel { [weak self] urls in
            for url in urls ?? [] { self?.openDocument(withContentsOf: url, display: true) { _, _, e in if let e { self?.presentError(e) } } }
        }
    }
    open func beginOpenPanel(completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        let exts = documentTypes.flatMap(\.extensions).filter { $0 != "*" }
        panel.allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
        panel.begin { r in completionHandler(r == .OK ? panel.urls : nil) }
    }
    open func runModalOpenPanel(_ panel: NSOpenPanel, forTypes types: [String]?) -> Int { panel.runModal().rawValue }
    open func urlsFromRunningOpenPanel() -> [URL]? { let p = NSOpenPanel(); p.allowsMultipleSelection = true; return p.runModal() == .OK ? p.urls : nil }
    open func openDocument(withContentsOf url: URL, display: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        if let open = document(for: url) {
            if display { open.showWindows() }
            return completionHandler(open, true, nil)
        }
        do {
            let d = try makeDocument(withContentsOf: url, ofType: try typeForContents(of: url))
            addDocument(d)
            d.makeWindowControllers()
            if display { d.showWindows() }
            noteNewRecentDocument(d)
            completionHandler(d, false, nil)
        } catch { completionHandler(nil, false, error) }
    }
    open func reopenDocument(for url: URL?, withContentsOf contents: URL, display: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        openDocument(withContentsOf: contents, display: display, completionHandler: completionHandler)
    }
    open func saveAllDocuments(_ sender: Any?) { for d in documents where d.isDocumentEdited { d.save(sender) } }
    open func closeAllDocuments(withDelegate delegate: Any?, didCloseAllSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        reviewUnsavedDocuments(alertTitle: nil, cancellable: true, delegate: nil, didReviewAllSelector: nil, contextInfo: nil) { [weak self] ok in if ok { for d in self?.documents ?? [] { d.close() } } }
    }
    /// Asks about each changed document in turn, as when quitting; `then` gets whether all may close.
    open func reviewUnsavedDocuments(alertTitle: String?, cancellable: Bool, delegate: Any?, didReviewAllSelector: Selector?, contextInfo: UnsafeMutableRawPointer?, _ then: @escaping (Bool) -> Void = { _ in }) {
        var edited = documents.filter(\.isDocumentEdited)
        func next() {
            guard let d = edited.first else { return then(true) }
            edited.removeFirst()
            d.windowControllers.first?.showWindow(nil)
            d.canClose(withDelegate: nil, shouldClose: nil, contextInfo: nil) { ok in ok ? next() : then(false) }
        }
        next()
    }

    // Open Recent.
    private let recentsKey = "NSRecentDocuments"
    open var recentDocumentURLs: [URL] { (UserDefaults.standard.stringArray(forKey: recentsKey) ?? []).map { URL(fileURLWithPath: $0) } }
    open func noteNewRecentDocumentURL(_ url: URL) {
        var list = recentDocumentURLs.map(\.path).filter { $0 != url.path }
        list.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(maximumRecentDocumentCount)), forKey: recentsKey)
    }
    open func noteNewRecentDocument(_ d: NSDocument) { if let u = d.fileURL { noteNewRecentDocumentURL(u) } }
    open func clearRecentDocuments(_ sender: Any?) { UserDefaults.standard.removeObject(forKey: recentsKey) }
    @discardableResult open func presentError(_ error: Error) -> Bool { NSAlert(error: error).runModal(); return false }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action?.name {
        case "clearRecentDocuments:": return !recentDocumentURLs.isEmpty
        case "saveAllDocuments:": return hasEditedDocuments
        default: return true
        }
    }
}

open class NSPersistentDocument: NSDocument, @unchecked Sendable {}
