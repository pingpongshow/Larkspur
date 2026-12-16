import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit
import LarkspurSystem

public protocol NSApplicationDelegate: AnyObject {
    func applicationWillFinishLaunching(_ notification: Notification)
    func applicationDidFinishLaunching(_ notification: Notification)
    func applicationWillTerminate(_ notification: Notification)
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool
    func applicationWillBecomeActive(_ notification: Notification)
    func applicationDidBecomeActive(_ notification: Notification)
    func applicationWillResignActive(_ notification: Notification)
    func applicationDidResignActive(_ notification: Notification)
    func applicationWillHide(_ notification: Notification)
    func applicationDidHide(_ notification: Notification)
    func applicationWillUnhide(_ notification: Notification)
    func applicationDidUnhide(_ notification: Notification)
    func applicationWillUpdate(_ notification: Notification)
    func applicationDidUpdate(_ notification: Notification)
    func applicationDidChangeScreenParameters(_ notification: Notification)
    func applicationDidChangeOcclusionState(_ notification: Notification)
    func application(_ sender: NSApplication, openFile filename: String) -> Bool
    func application(_ sender: NSApplication, openFiles filenames: [String])
    func application(_ application: NSApplication, open urls: [URL])
    func application(_ sender: NSApplication, printFile filename: String) -> Bool
    func application(_ application: NSApplication, willPresentError error: Error) -> Error
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu?
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool
}
extension NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) {}
    public func applicationDidFinishLaunching(_ notification: Notification) {}
    public func applicationWillTerminate(_ notification: Notification) {}
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { true }
    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    public func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool { NSApplication.notImplemented = true; return false }
    public func applicationWillBecomeActive(_ notification: Notification) {}
    public func applicationDidBecomeActive(_ notification: Notification) {}
    public func applicationWillResignActive(_ notification: Notification) {}
    public func applicationDidResignActive(_ notification: Notification) {}
    public func applicationWillHide(_ notification: Notification) {}
    public func applicationDidHide(_ notification: Notification) {}
    public func applicationWillUnhide(_ notification: Notification) {}
    public func applicationDidUnhide(_ notification: Notification) {}
    public func applicationWillUpdate(_ notification: Notification) {}
    public func applicationDidUpdate(_ notification: Notification) {}
    public func applicationDidChangeScreenParameters(_ notification: Notification) {}
    public func applicationDidChangeOcclusionState(_ notification: Notification) {}
    public func application(_ sender: NSApplication, openFile filename: String) -> Bool { NSApplication.notImplemented = true; return false }
    public func application(_ sender: NSApplication, openFiles filenames: [String]) { NSApplication.notImplemented = true }
    public func application(_ application: NSApplication, open urls: [URL]) { NSApplication.notImplemented = true }
    public func application(_ sender: NSApplication, printFile filename: String) -> Bool { false }
    public func application(_ application: NSApplication, willPresentError error: Error) -> Error { error }
    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { nil }
    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { false }
}
extension NSApplicationDelegate {
    /// `@main` on the app's delegate: makes it, unless the main storyboard or nib does, and runs.
    public static func main() { NSApplication.main(delegate: Self.self) }
}
extension NSApplication {
    /// What `@main` on an app delegate does; portkit's registry calls it once the app's
    /// classes are registered.
    public static func main(delegate: NSApplicationDelegate.Type) -> Never {
        delegateClassForMain = delegate
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
        exit(0)
    }
}

/// The application; `NSApp` is the one there is.
public var NSApp: NSApplication! { NSApplication.shared }

/// Loads the main storyboard or nib that Info.plist names, and runs the app.
@discardableResult
public func NSApplicationMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32 {
    let app = NSApplication.shared
    let info = Bundle.app.infoDictionary ?? [:]
    if let name = info["NSMainStoryboardFile"] as? String, let storyboard = Optional(NSStoryboard(name: name, bundle: .app)) {
        if let controller = storyboard.instantiateInitialController() {
            if let wc = controller as? NSWindowController { app.launchControllers.append(wc); app.pendingShow.append { wc.showWindow(nil) } }
            else if let vc = controller as? NSViewController { let w = NSWindow(contentViewController: vc); app.pendingShow.append { w.makeKeyAndOrderFront(nil) } }
        }
    } else if let name = info["NSMainNibFile"] as? String {
        _ = Bundle.app.loadNibNamed(name, owner: app, topLevelObjects: nil)
    }
    if app.delegate == nil, let type = NSApplication.delegateClassForMain {
        let made = ObjCRuntime.classes[ObjCRuntime.name(of: type)]?.make(nil) as? NSApplicationDelegate
        app.strongDelegate = made
        app.delegate = made
    }
    app.run()
    return 0
}

open class NSApplication: NSResponder, NSUserInterfaceValidations, NSMenuItemValidation, NSAppearanceCustomization {
    public enum TerminateReply: UInt, Sendable { case terminateCancel, terminateNow, terminateLater }
    public enum ActivationPolicy: Int, Sendable { case regular, accessory, prohibited }
    public enum RequestUserAttentionType: UInt, Sendable { case criticalRequest = 0, informationalRequest = 10 }
    public enum DelegateReply: UInt, Sendable { case success, cancel, failure }
    public struct ModalResponse: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public init(_ v: Int) { rawValue = v }
        public static let OK = ModalResponse(1), cancel = ModalResponse(0), stop = ModalResponse(-1000), abort = ModalResponse(-1001), `continue` = ModalResponse(-1002)
        public static let alertFirstButtonReturn = ModalResponse(1000), alertSecondButtonReturn = ModalResponse(1001), alertThirdButtonReturn = ModalResponse(1002)
    }
    public typealias ModalSession = OpaquePointer
    public struct PresentationOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let autoHideDock = PresentationOptions(rawValue: 1), hideDock = PresentationOptions(rawValue: 2), autoHideMenuBar = PresentationOptions(rawValue: 4), hideMenuBar = PresentationOptions(rawValue: 8), fullScreen = PresentationOptions(rawValue: 1 << 10) }
    public struct OcclusionState: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let visible = OcclusionState(rawValue: 2) }

    public static let didFinishLaunchingNotification = Notification.Name("NSApplicationDidFinishLaunchingNotification")
    public static let willFinishLaunchingNotification = Notification.Name("NSApplicationWillFinishLaunchingNotification")
    public static let willTerminateNotification = Notification.Name("NSApplicationWillTerminateNotification")
    public static let didBecomeActiveNotification = Notification.Name("NSApplicationDidBecomeActiveNotification")
    public static let didResignActiveNotification = Notification.Name("NSApplicationDidResignActiveNotification")
    public static let willBecomeActiveNotification = Notification.Name("NSApplicationWillBecomeActiveNotification")
    public static let willResignActiveNotification = Notification.Name("NSApplicationWillResignActiveNotification")
    public static let didHideNotification = Notification.Name("NSApplicationDidHideNotification")
    public static let didUnhideNotification = Notification.Name("NSApplicationDidUnhideNotification")
    public static let didChangeScreenParametersNotification = Notification.Name("NSApplicationDidChangeScreenParametersNotification")
    public static let didUpdateNotification = Notification.Name("NSApplicationDidUpdateNotification")
    public static let willUpdateNotification = Notification.Name("NSApplicationWillUpdateNotification")
    public static let didChangeOcclusionStateNotification = Notification.Name("NSApplicationDidChangeOcclusionStateNotification")
    public static let launchIsDefaultLaunchKey = "NSApplicationLaunchIsDefaultLaunchKey"

    nonisolated(unsafe) private static var instance: NSApplication?
    nonisolated(unsafe) static var notImplemented = false
    nonisolated(unsafe) static var delegateClassForMain: AnyObject.Type?
    nonisolated(unsafe) static var mouseIsDown = false

    open class var shared: NSApplication {
        if let instance { return instance }
        let made = NSApplication()
        instance = made
        return made
    }
    public override init() {
        super.init()
        NSApplication.instance = NSApplication.instance ?? self
        Startup.once()
    }
    public required init?(coder: NSCoder) { super.init(coder: coder); NSApplication.instance = NSApplication.instance ?? self }

    open weak var delegate: NSApplicationDelegate? { didSet { if launched { updateDock() } } }
    var strongDelegate: NSApplicationDelegate?
    var launchControllers: [NSWindowController] = []
    var pendingShow: [() -> Void] = []
    open var mainMenu: NSMenu? { didSet { mainMenuChanged() } }
    open var windowsMenu: NSMenu?
    open var servicesMenu: NSMenu?
    open var helpMenu: NSMenu?
    open var servicesProvider: Any?
    open var appearance: NSAppearance? { didSet { for w in windows { w.contentView?.appearanceChanged() } } }
    open var effectiveAppearance: NSAppearance { appearance ?? NSAppearance(named: Theme.appearance == .dark ? .darkAqua : .aqua)! }
    open var applicationIconImage: NSImage?
    open var currentEvent: NSEvent?
    open var isActive: Bool { keyWindow != nil }
    public private(set) var isRunning = false
    open var isHidden = false
    open var presentationOptions: PresentationOptions = []
    open var currentSystemPresentationOptions: PresentationOptions { [] }
    open var occlusionState: OcclusionState { .visible }
    open var userInterfaceLayoutDirection = NSUserInterfaceLayoutDirection.leftToRight
    open var isFullKeyboardAccessEnabled: Bool { true }
    open var isAutomaticCustomizeTouchBarMenuItemEnabled = false
    open var dockTile = NSDockTile()
    open var enabledRemoteNotificationTypes: Int { 0 }
    private var policy = ActivationPolicy.regular
    open func activationPolicy() -> ActivationPolicy { policy }
    @discardableResult open func setActivationPolicy(_ p: ActivationPolicy) -> Bool { policy = p; return true }
    var appName: String {
        (Bundle.app.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (Bundle.app.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ProcessInfo.processInfo.processName
    }

    // MARK: Windows

    private var allWindows: [NSWindow] = []
    open var windows: [NSWindow] { allWindows }
    open var orderedWindows: [NSWindow] { allWindows.filter(\.isVisible).reversed() }
    public private(set) weak var keyWindow: NSWindow?
    public private(set) weak var mainWindow: NSWindow?
    public private(set) var modalWindow: NSWindow?
    func register(_ w: NSWindow) { if !allWindows.contains(where: { $0 === w }) { allWindows.append(w) } }
    func windowShown(_ w: NSWindow) { register(w); updateWindowsMenu() }
    func windowHidden(_ w: NSWindow) { if keyWindow === w { keyWindow = nil }; if mainWindow === w { mainWindow = nil }; updateWindowsMenu() }
    func windowClosed(_ w: NSWindow) {
        // Kept while others hold it, as AppKit's released-when-closed windows are.
        if w.windowController == nil || !w.isVisible { allWindows.removeAll { $0 === w } }
    }
    func keyWindowChanged(_ w: NSWindow?) {
        let was = keyWindow != nil
        keyWindow = w
        if was != (w != nil) {
            post(w != nil ? NSApplication.didBecomeActiveNotification : NSApplication.didResignActiveNotification, w != nil ? delegate?.applicationDidBecomeActive : delegate?.applicationDidResignActive)
        }
    }
    func mainWindowChanged(_ w: NSWindow?) { mainWindow = w }
    func afterWindowClosed() {
        DispatchQueue.main.async { [self] in
            guard launched, !windows.contains(where: \.isVisible) else { return }
            if delegate?.applicationShouldTerminateAfterLastWindowClosed(self) ?? false { terminate(nil) }
        }
    }
    open func window(withWindowNumber n: Int) -> NSWindow? { allWindows.first { $0.windowNumber == n } }
    open func makeWindowsPerform(_ selector: Selector, inOrder: Bool) -> NSWindow? {
        for w in orderedWindows { if let r = ObjCRuntime.perform(w, selector, []), let b = r as? Bool, b { return w } }
        return nil
    }
    open func updateWindows() { for w in windows where w.isVisible { w.update() } }
    open func setWindowsNeedUpdate(_ need: Bool) {}
    open func arrangeInFront(_ sender: Any?) { for w in windows where w.isVisible { w.orderFront(nil) } }
    open func miniaturizeAll(_ sender: Any?) { for w in windows where w.isVisible { w.miniaturize(nil) } }
    open func addWindowsItem(_ win: NSWindow, title: String, filename: Bool) {}
    open func changeWindowsItem(_ win: NSWindow, title: String, filename: Bool) {}
    open func removeWindowsItem(_ win: NSWindow) {}
    private func updateWindowsMenu() {}
    open var orderedDocuments: [NSDocument] { NSDocumentController.shared.documents }

    // MARK: Running

    private(set) var launched = false
    open func finishLaunching() {
        guard !launched else { return }
        let app = kitApp
        app.name = appName
        app.version = (Bundle.app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        app.copyright = (Bundle.app.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String) ?? ""
        app.staysWithoutWindows = true
        app.shouldQuit = { [unowned self] in self.terminate(nil); return false }
        app.onReopen = { [unowned self] in self.reopen() }
        post(NSApplication.willFinishLaunchingNotification, delegate?.applicationWillFinishLaunching)
        mainMenuChanged()
        for show in pendingShow { show() }
        pendingShow = []
        launched = true
        updateDock()
        let request: AppService.Request
        let files = AppService.files(Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-") })
        request = files.isEmpty ? .activate : .open(files)
        var first = true
        let id = (Bundle.app.bundleIdentifier ?? "org.larkspur.port." + ProcessInfo.processInfo.processName).replacingOccurrences(of: "-", with: "_")
        let handle: (AppService.Request, String?) -> Void = { [unowned self] request, token in
            switch request {
            case .open(let files): open(files.map { URL(fileURLWithPath: $0) })
            default: if first { openUntitledIfWanted() } else { reopen() }
            }
            if let token { (keyWindow ?? windows.last(where: \.isVisible))?.kit?.activate(token: token) }
            if first {
                first = false
                post(NSApplication.didFinishLaunchingNotification, delegate?.applicationDidFinishLaunching)
            }
        }
        if ProcessInfo.processInfo.environment["LARKSPUR_MAC_SINGLE"] == "0" { handle(request, nil) } else { AppService.start(id, request, handle) }
    }
    private func updateDock() {
        let menu = delegate?.applicationDockMenu(self)
        kitApp.dockMenu = menu?.kit()
    }
    open func run() {
        TestDump.install()
        finishLaunching()
        isRunning = true
        kitApp.run()
        isRunning = false
        exit(0)
    }
    open func stop(_ sender: Any?) {
        if modalWindow != nil || modalStack.count > 0 { stopModal(); return }
        kitApp.quit()
    }
    private func reopen() {
        let visible = windows.contains(where: \.isVisible)
        guard delegate?.applicationShouldHandleReopen(self, hasVisibleWindows: visible) ?? true else { return }
        if visible { (keyWindow ?? mainWindow ?? windows.last(where: \.isVisible))?.makeKeyAndOrderFront(nil) } else { openUntitledIfWanted() }
    }
    private func openUntitledIfWanted() {
        guard !windows.contains(where: \.isVisible) else { return }
        guard delegate?.applicationShouldOpenUntitledFile(self) ?? true else { return }
        NSApplication.notImplemented = false
        if delegate?.applicationOpenUntitledFile(self) == true { return }
        if NSDocumentController.hasDocumentTypes { NSDocumentController.shared.newDocument(nil) }
    }
    /// Files from the Files app, the Dock or the command line.
    func open(_ urls: [URL]) {
        guard let delegate else { return openWithDocuments(urls) }
        NSApplication.notImplemented = false
        delegate.application(self, open: urls)
        guard NSApplication.notImplemented else { return }
        NSApplication.notImplemented = false
        delegate.application(self, openFiles: urls.map(\.path))
        guard NSApplication.notImplemented else { return }
        var rest: [URL] = []
        for url in urls {
            NSApplication.notImplemented = false
            _ = delegate.application(self, openFile: url.path)
            if NSApplication.notImplemented { rest.append(url) }
        }
        openWithDocuments(rest)
    }
    private func openWithDocuments(_ urls: [URL]) {
        guard NSDocumentController.hasDocumentTypes else { return }
        for url in urls { NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
    }
    open func reply(toApplicationShouldTerminate shouldTerminate: Bool) { if shouldTerminate { finishTerminate() } }
    open func reply(toOpenOrPrint reply: DelegateReply) {}

    /// Quits, unless the delegate or documents with changes say otherwise.
    open func terminate(_ sender: Any?) {
        NSDocumentController.shared.reviewUnsavedDocuments(alertTitle: nil, cancellable: true, delegate: nil, didReviewAllSelector: nil, contextInfo: nil) { [unowned self] ok in
            guard ok else { return }
            switch delegate?.applicationShouldTerminate(self) ?? .terminateNow {
            case .terminateNow: finishTerminate()
            case .terminateCancel, .terminateLater: break
            }
        }
    }
    private func finishTerminate() {
        post(NSApplication.willTerminateNotification, delegate?.applicationWillTerminate)
        UserDefaults.standard.synchronize()
        kitApp.quit()
    }

    open func activate(ignoringOtherApps flag: Bool) { (keyWindow ?? windows.last(where: \.isVisible))?.kit?.activate() }
    open func activate() { activate(ignoringOtherApps: true) }
    open func yieldActivation(to app: NSRunningApplication) {}
    open func deactivate() {}
    open func hide(_ sender: Any?) {
        post(NSApplication.didHideNotification, delegate?.applicationDidHide)
        kitApp.hide()
    }
    open func unhide(_ sender: Any?) { activate(ignoringOtherApps: true) }
    open func unhideWithoutActivation() {}
    open func hideOtherApplications(_ sender: Any?) {}
    open func unhideAllApplications(_ sender: Any?) {}
    @discardableResult open func requestUserAttention(_ type: RequestUserAttentionType) -> Int { kitApp.requestAttention(); return 1 }
    open func cancelUserAttentionRequest(_ request: Int) {}
    open func orderFrontStandardAboutPanel(_ sender: Any?) { orderFrontStandardAboutPanel(options: [:]) }
    open func orderFrontStandardAboutPanel(options: [AboutPanelOptionKey: Any] = [:]) {
        let alert = NSAlert()
        alert.messageText = (options[.applicationName] as? String) ?? appName
        let version = (options[.applicationVersion] as? String) ?? (Bundle.app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let credits = (options[.credits] as? NSAttributedString)?.string ?? ""
        let copyright = (Bundle.app.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String) ?? ""
        alert.informativeText = [version.isEmpty ? "" : "Version \(version)", credits, copyright].filter { !$0.isEmpty }.joined(separator: "\n")
        alert.runModal()
    }
    public struct AboutPanelOptionKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let credits = AboutPanelOptionKey(rawValue: "Credits"), applicationName = AboutPanelOptionKey(rawValue: "ApplicationName")
        public static let applicationIcon = AboutPanelOptionKey(rawValue: "ApplicationIcon"), version = AboutPanelOptionKey(rawValue: "Version")
        public static let applicationVersion = AboutPanelOptionKey(rawValue: "ApplicationVersion")
    }
    open func orderFrontCharacterPalette(_ sender: Any?) {}
    open func orderFrontColorPanel(_ sender: Any?) { NSColorPanel.shared.orderFront(sender) }
    open func runPageLayout(_ sender: Any?) { _ = NSPageLayout().runModal() }
    open func showHelp(_ sender: Any?) {
        let alert = NSAlert(); alert.messageText = "Help isn’t available for \(appName)."; alert.runModal()
    }
    open func toggleTouchBarCustomizationPalette(_ sender: Any?) {}
    open func registerServicesMenuSendTypes(_ send: [NSPasteboard.PasteboardType], returnTypes: [NSPasteboard.PasteboardType]) {}
    open func registerForRemoteNotifications() {}
    open func unregisterForRemoteNotifications() {}
    open func registerUserInterfaceItemSearchHandler(_ handler: Any) {}
    open func disableRelaunchOnLogin() {}
    open func enableRelaunchOnLogin() {}
    open func invalidateRestorableState_() {}
    open func extendStateRestoration() {}
    open func completeStateRestoration() {}
    open override func presentError(_ error: Error, modalFor window: NSWindow, delegate: Any?, didPresent: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        NSAlert(error: delegate == nil ? error : error).beginSheetModal(for: window, completionHandler: nil)
    }
    open override func presentError(_ error: Error) -> Bool {
        let e = delegate?.application(self, willPresentError: error) ?? error
        NSAlert(error: e).runModal()
        return false
    }

    func post(_ name: Notification.Name, _ call: ((Notification) -> Void)?) {
        let n = Notification(name: name, object: self)
        call?(n)
        NotificationCenter.default.post(n)
    }

    // MARK: Events

    /// While a loop waits for events itself, as in a tracking loop, events queue up here.
    var trackingQueue: [NSEvent]?
    open func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        let outer = trackingQueue
        if trackingQueue == nil { trackingQueue = [] }
        defer { if outer == nil, trackingQueue?.isEmpty == true { trackingQueue = nil } }
        let deadline = expiration ?? .distantPast
        func take() -> NSEvent? {
            guard let i = trackingQueue?.firstIndex(where: { mask.contains(NSEvent.EventTypeMask(type: $0.type)) }) else { return nil }
            return dequeue ? trackingQueue?.remove(at: i) : trackingQueue?[i]
        }
        if let e = take() { return e }
        var timedOut = false
        if deadline > Date() {
            // The loop's own timer: it fires here, on this thread.
            let timer = kitApp.loop.schedule(after: deadline.timeIntervalSinceNow) { timedOut = true }
            kitApp.run(until: { timedOut || trackingQueue?.contains(where: { mask.contains(NSEvent.EventTypeMask(type: $0.type)) }) == true })
            timer.cancel()
        }
        let e = take()
        // Events nobody waits for any more go their usual way.
        if outer == nil, let rest = trackingQueue, !rest.isEmpty, e == nil || !dequeue {
            trackingQueue = nil
            for r in rest { r.window?.sendEvent(r) }
        }
        return e
    }
    open func discardEvents(matching mask: NSEvent.EventTypeMask, before event: NSEvent?) {
        trackingQueue?.removeAll { mask.contains(NSEvent.EventTypeMask(type: $0.type)) }
    }
    open func postEvent(_ event: NSEvent, atStart: Bool) {
        if trackingQueue != nil { atStart ? trackingQueue?.insert(event, at: 0) : trackingQueue?.append(event) }
        else { DispatchQueue.main.async { self.sendEvent(event) } }
    }
    open func sendEvent(_ event: NSEvent) {
        currentEvent = event
        if let w = event.window { w.sendEvent(event) } else if event.type == .keyDown { _ = keyWindow?.performKeyEquivalent(with: event) }
    }

    // MARK: Actions

    /// The first object that takes `action`: the given target, or the responder chains of the key and main windows,
    /// then the application, its delegate and the document controller.
    open func target(forAction action: Selector, to target: Any?, from sender: Any?) -> Any? {
        if let target = target as AnyObject? { return ObjCRuntime.responds(target, to: action) ? target : nil }
        func chain(_ window: NSWindow?) -> AnyObject? {
            guard let window else { return nil }
            var r: NSResponder? = window.firstResponder
            while let c = r {
                if ObjCRuntime.responds(c, to: action), !(ObjCRuntime.implementingClass(c, action) == NSResponder.self) { return c }
                if let s = c.supplementalTarget(forAction: action, sender: sender) as AnyObject? { return s }
                r = c.nextResponder
                if r == nil, c === window { break }
            }
            if ObjCRuntime.responds(window, to: action) { return window }
            if let d = window.delegate, ObjCRuntime.responds(d, to: action) { return d }
            if let wc = window.windowController {
                if ObjCRuntime.responds(wc, to: action) { return wc }
                if let doc = wc.document as AnyObject?, ObjCRuntime.responds(doc, to: action) { return doc }
            }
            return nil
        }
        let key = modalWindow ?? keyWindow ?? windows.last(where: \.isVisible)
        if let t = chain(key) { return t }
        if modalWindow == nil, mainWindow !== key, let t = chain(mainWindow) { return t }
        if ObjCRuntime.responds(self, to: action) { return self }
        if let d = delegate, ObjCRuntime.responds(d, to: action) { return d }
        if NSDocumentController.isMade, ObjCRuntime.responds(NSDocumentController.shared, to: action) { return NSDocumentController.shared }
        return nil
    }
    @discardableResult open func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        guard let t = self.target(forAction: action, to: target, from: sender) as AnyObject? else {
            if target == nil { NSBeep() }
            return false
        }
        ObjCRuntime.perform(t, action, [sender])
        return true
    }
    open override func tryToPerform(_ action: Selector, with object: Any?) -> Bool {
        if super.tryToPerform(action, with: object) { return true }
        if let d = delegate, ObjCRuntime.responds(d, to: action) { ObjCRuntime.perform(d, action, [object]); return true }
        return false
    }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action?.name {
        case "arrangeInFront:", "miniaturizeAll:": return windows.contains(where: \.isVisible)
        default: return true
        }
    }
    open func validateMenuItem(_ item: NSMenuItem) -> Bool { validateUserInterfaceItem(item) }

    // MARK: Modal windows

    private var modalStack: [(window: NSWindow?, response: ModalResponse?)] = []
    var sheetReturn: ModalResponse?
    /// Shows the window and waits until `stopModal` is called.
    @discardableResult open func runModal(for window: NSWindow) -> ModalResponse {
        modalStack.append((window, nil))
        let outer = modalWindow
        modalWindow = window
        window.makeKeyAndOrderFront(nil)
        let depth = modalStack.count
        kitApp.run(until: { [unowned self] in modalStack.count < depth || modalStack[depth - 1].response != nil || !window.isVisible })
        let response = modalStack.count >= depth ? modalStack[depth - 1].response : nil
        if modalStack.count >= depth { modalStack.removeLast(modalStack.count - depth + 1) }
        modalWindow = outer
        return response ?? .abort
    }
    open func stopModal() { stopModal(withCode: .stop) }
    open func stopModal(withCode code: ModalResponse) { if !modalStack.isEmpty { modalStack[modalStack.count - 1].response = code } }
    open func abortModal() { stopModal(withCode: .abort) }
    open func beginModalSession(for window: NSWindow) -> ModalSession {
        modalStack.append((window, nil)); modalWindow = window; window.makeKeyAndOrderFront(nil)
        return OpaquePointer(bitPattern: modalStack.count)!
    }
    open func runModalSession(_ session: ModalSession) -> ModalResponse {
        kitApp.runOnce()
        let i = Int(bitPattern: UnsafeRawPointer(session)) - 1
        return modalStack.indices.contains(i) ? modalStack[i].response ?? .continue : .abort
    }
    open func endModalSession(_ session: ModalSession) {
        let i = Int(bitPattern: UnsafeRawPointer(session)) - 1
        if modalStack.indices.contains(i) { modalStack.removeLast(modalStack.count - i) }
        modalWindow = modalStack.last?.window
    }
    open var modalWindow_: NSWindow? { modalWindow }
    open func beginSheet(_ sheet: NSWindow, modalFor window: NSWindow, modalDelegate: Any?, didEnd: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        window.beginSheet(sheet) { code in
            if let didEnd, let d = modalDelegate as AnyObject? { ObjCRuntime.perform(d, didEnd, [sheet, code.rawValue, contextInfo]) }
        }
    }
    open func endSheet(_ sheet: NSWindow) { sheet.sheetParent?.endSheet(sheet) }
    open func endSheet(_ sheet: NSWindow, returnCode: Int) { sheet.sheetParent?.endSheet(sheet, returnCode: ModalResponse(returnCode)) }

    // MARK: The main menu, shown by Larkspur's menu bar

    private var menuScheduled = false
    func mainMenuChanged() {
        guard !menuScheduled else { return }
        menuScheduled = true
        DispatchQueue.main.async { [weak self] in self?.menuScheduled = false; self?.installMenu() }
    }
    /// Larkspur's menu bar has the app menu and the standard parts of the File, Edit, View
    /// and Window menus itself; the app's own items go with them.
    func installMenu() {
        guard let menu = mainMenu else { kitApp.mainMenu = nil; return }
        let standard: Set<String> = ["performClose:", "undo:", "redo:", "cut:", "copy:", "paste:", "delete:", "selectAll:", "toggleFullScreen:",
                                     "performMiniaturize:", "performZoom:", "arrangeInFront:", "terminate:", "hide:", "hideOtherApplications:",
                                     "unhideAllApplications:", "orderFrontStandardAboutPanel:"]
        let skip: (NSMenuItem) -> Bool = { item in item.action.map { standard.contains($0.name) } ?? false }
        var out: [MenuItem] = []
        kitApp.onSettings = nil
        for (i, top) in menu.items.enumerated() {
            guard let sub = top.submenu, !top.isHidden else { continue }
            if i == 0 {
                // The app menu: Larkspur makes its own, which shows Settings when the app has some.
                if let settings = sub.items.first(where: { $0.keyEquivalent == "," || $0.action?.name == "showPreferences:" || $0.action?.name == "showSettings:" || $0.title.hasPrefix("Preferences") || $0.title.hasPrefix("Settings") }) {
                    kitApp.onSettings = { [weak settings] in settings?.perform() }
                }
                continue
            }
            let title = sub.title.isEmpty ? top.title : sub.title
            let kitMenu = sub.kit(skip)
            switch (top.title.isEmpty ? title : top.title) {
            case "File": out.append(MenuItem.file(kitMenu.items).withUpdate(sub, skip))
            case "Edit": out.append(MenuItem.edit(kitMenu.items).withUpdate(sub, skip))
            case "View": out.append(MenuItem.view(kitMenu.items).withUpdate(sub, skip))
            case "Window":
                let skipWindows: (NSMenuItem) -> Bool = { skip($0) || ($0.action?.name == "makeKeyAndOrderFront:") }
                out.append(MenuItem.window(sub.kitItems(skipWindows)).withUpdate(sub, skipWindows))
            case "Help": out.append(MenuItem.help(kitMenu.items).withUpdate(sub, skip))
            default: out.append(MenuItem(top.title, submenu: kitMenu))
            }
        }
        kitApp.mainMenu = LarkspurKit.Menu(out)
    }
}

extension MenuItem {
    /// Keeps a standard menu's app items up to date each time it opens.
    func withUpdate(_ menu: NSMenu, _ skip: @escaping (NSMenuItem) -> Bool) -> MenuItem {
        submenu?.willOpen = { [weak menu] kitMenu in
            guard let menu else { return }
            menu.delegate?.menuWillOpen(menu)
            menu.update()
            kitMenu.items = menu.kitItems(skip)
        }
        return self
    }
}

extension NSApplication {
    public enum PrintReply: UInt, Sendable { case printingCancelled, printingSuccess, printingFailure, printingReplyLater }
    public func reply(toApplicationShouldPrint reply: Bool) {}
}

/// The app's icon in the Dock.
open class NSDockTile: NSObject, @unchecked Sendable {
    open var badgeLabel: String? { didSet { kitApp.badge = badgeLabel } }
    open var contentView: NSView?
    open var showsApplicationBadge = true
    open var size: NSSize { NSSize(width: 128, height: 128) }
    open func display() {}
}

/// Another running app.
open class NSRunningApplication: NSObject, @unchecked Sendable {
    public struct ActivationOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let activateAllWindows = ActivationOptions(rawValue: 1), activateIgnoringOtherApps = ActivationOptions(rawValue: 2) }
    public let processIdentifier: pid_t
    public let localizedName: String?
    public let bundleIdentifier: String?
    public let bundleURL: URL?
    public let executableURL: URL?
    public var icon: NSImage? { nil }
    public var isActive: Bool { processIdentifier == getpid() && NSApp.isActive }
    public var isHidden: Bool { false }
    public var isTerminated: Bool { kill(processIdentifier, 0) != 0 }
    public var isFinishedLaunching: Bool { true }
    public var ownsMenuBar: Bool { isActive }
    public var activationPolicy: NSApplication.ActivationPolicy { .regular }
    public var launchDate: Date? { nil }
    public var executableArchitecture: Int { 0 }
    init(pid: pid_t, name: String?, id: String?, bundle: URL?, exe: URL?) {
        (processIdentifier, localizedName, bundleIdentifier, bundleURL, executableURL) = (pid, name, id, bundle, exe)
    }
    public class var current: NSRunningApplication {
        NSRunningApplication(pid: getpid(), name: NSApp.appName, id: Bundle.app.bundleIdentifier, bundle: Bundle.app.bundleURL, exe: Bundle.app.executableURL)
    }
    public convenience init?(processIdentifier pid: pid_t) {
        guard let exe = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe") else { return nil }
        self.init(pid: pid, name: (exe as NSString).lastPathComponent, id: nil, bundle: nil, exe: URL(fileURLWithPath: exe))
    }
    public class func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == id }
    }
    @discardableResult public func activate(options: ActivationOptions = []) -> Bool { processIdentifier == getpid() ? { NSApp.activate(ignoringOtherApps: true); return true }() : false }
    @discardableResult public func hide() -> Bool { processIdentifier == getpid() ? { NSApp.hide(nil); return true }() : false }
    @discardableResult public func unhide() -> Bool { activate() }
    @discardableResult public func terminate() -> Bool { kill(processIdentifier, SIGTERM) == 0 }
    @discardableResult public func forceTerminate() -> Bool { kill(processIdentifier, SIGKILL) == 0 }
    public class func terminateAutomaticallyTerminableApplications() {}
}

/// Something to say an app is busy with, so the system does not put it to sleep.
public enum NSHapticFeedbackManager {
    public static var defaultPerformer: NSHapticFeedbackPerformer { NSHapticFeedbackPerformer() }
}
public struct NSHapticFeedbackPerformer {
    public enum FeedbackPattern: Int { case generic, alignment, levelChange }
    public enum PerformanceTime: UInt { case `default`, now, drawCompleted }
    public func perform(_ pattern: FeedbackPattern, performanceTime: PerformanceTime) {}
}
