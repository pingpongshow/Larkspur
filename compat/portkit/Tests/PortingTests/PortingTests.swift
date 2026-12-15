import Testing
import Foundation
@testable import Porting

@Suite struct PortingTests {
    func port(_ files: [String: String], nibs: [String] = [], configure: (inout AppPort) -> Void = { _ in }) throws -> AppPort.Result {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("portkit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var urls: [URL] = [], nibURLs: [URL] = []
        for (name, text) in files { let u = dir.appendingPathComponent(name); try text.write(to: u, atomically: true, encoding: .utf8); urls.append(u) }
        for (i, text) in nibs.enumerated() { let u = dir.appendingPathComponent("n\(i).xib"); try text.write(to: u, atomically: true, encoding: .utf8); nibURLs.append(u) }
        // A small stand-in for AppKit's sources.
        let appKit = dir.appendingPathComponent("AppKit")
        try FileManager.default.createDirectory(at: appKit, withIntermediateDirectories: true)
        try """
        open class NSObject { public init() {} }
        open class NSResponder: NSObject { public override init() {}; public required init?(coder: NSCoder) {} }
        open class NSView: NSResponder { public init(frame: NSRect) {}; public convenience override init() { self.init(frame: .zero) }; public required init?(coder: NSCoder) {} }
        open class NSViewController: NSResponder { open func copy(_ sender: Any?) {} }
        open class NSApplication: NSResponder { open func terminate(_ sender: Any?) {} }
        """.write(to: appKit.appendingPathComponent("AppKit.swift"), atomically: true, encoding: .utf8)
        var port = AppPort(sources: urls, interfaceFiles: nibURLs, appKit: appKit, module: "Demo")
        configure(&port)
        return try port.run()
    }
    func file(_ r: AppPort.Result, _ name: String) -> String { r.files.first { $0.name == name }?.text ?? "" }

    @Test func selectorNames() {
        #expect(Index.selector("go", []) == "go")
        #expect(Index.selector("go", ["_"]) == "go:")
        #expect(Index.selector("go", ["sender"]) == "goWithSender:")
        #expect(Index.selector("tableView", ["_", "objectValueFor", "row"]) == "tableView:objectValueFor:row:")
    }

    @Test func attributesSelectorsAndRegistry() throws {
        let r = try port(["VC.swift": """
        import Cocoa

        class ViewController: NSViewController {
            @IBOutlet weak var label: NSTextField!
            @IBOutlet private weak var hidden: NSButton?
            @objc dynamic var count = 0

            @IBAction func clicked(_ sender: NSButton) {
                label.stringValue = "Hi"
            }
            @objc private func tick(_ timer: Timer) {}
            func plain() {}
            override func copy(_ sender: Any?) {}
            func setUp() {
                let item = NSMenuItem(title: "Tick", action: #selector(tick(_:)), keyEquivalent: "")
                let other = #selector(clicked)
                let path = Bundle.main.path(forResource: "x", ofType: nil)
            }
        }
        """])
        let vc = file(r, "VC.swift")
        #expect(!vc.contains("@IBOutlet"))
        #expect(!vc.contains("@IBAction"))
        #expect(!vc.contains("@objc"))
        #expect(!vc.contains("dynamic"))
        #expect(vc.contains("    weak var label: NSTextField!"))
        #expect(vc.contains("weak var hidden: NSButton?"))
        #expect(!vc.contains("private"))
        #expect(vc.contains(#"action: Selector("tick:")"#))
        #expect(vc.contains(#"let other = Selector("clicked:")"#))
        #expect(vc.contains("Bundle.app.path"))
        let reg = r.registry
        #expect(reg.contains(#"ObjCRuntime.registerClass("ViewController", ViewController.self) { c in (c as? NSCoder).flatMap { ViewController(coder: $0) } ?? ViewController() }"#))
        #expect(reg.contains(#"ObjCRuntime.registerClass("Demo.ViewController""#))
        #expect(reg.contains(#"ObjCRuntime.register("clicked:", ViewController.self) { o, a in o.clicked((a.count > 0 ? a[0] : nil) as! NSButton) as Any? }"#))
        #expect(reg.contains(#"register("tick:""#))
        #expect(reg.contains(#"register("copy:""#))
        #expect(!reg.contains("plain"))
        #expect(reg.contains(#"registerSetter("label", ViewController.self) { $0.label = $1 as? NSTextField }"#))
        #expect(reg.contains(#"registerSetter("hidden""#))
    }

    @Test func mainAndAppDelegate() throws {
        let r = try port(["AppDelegate.swift": """
        import Cocoa
        @NSApplicationMain
        class AppDelegate: NSObject, NSApplicationDelegate {
            func applicationDidFinishLaunching(_ n: Notification) {}
        }
        """])
        #expect(file(r, "AppDelegate.swift").contains("@main\nclass AppDelegate"))
        #expect(r.registry.contains("extension AppDelegate {\n    static func main() {\n        _portkitRegister()"))
        #expect(r.registry.contains(#"registerClass("AppDelegate", AppDelegate.self) { _ in AppDelegate() }"#))
    }

    @Test func mainFileRegistersFirst() throws {
        let r = try port(["main.swift": "import Cocoa\nlet app = NSApplication.shared\napp.run()\n"])
        #expect(file(r, "main.swift").hasPrefix("_portkitRegister()\nimport Cocoa"))
        #expect(!r.registry.contains("static func main"))
    }

    @Test func nibActionsAreRegistered() throws {
        let r = try port(["W.swift": """
        class Window: NSView {
            func save(sender: Any?) {}
            func other(_ x: Int) {}
        }
        """], nibs: [#"<connections><action selector="saveWithSender:" target="-2" id="a"/></connections>"#])
        #expect(r.registry.contains(#"register("saveWithSender:", Window.self) { o, a in o.save(sender: (a.count > 0 ? a[0] : nil)) as Any? }"#))
        #expect(!r.registry.contains("other"))
    }

    @Test func optionalRequirementsGetDefaults() throws {
        let r = try port(["P.swift": """
        @objc protocol GridDelegate: AnyObject {
            @objc optional func grid(_ g: Grid, didSelect row: Int)
            @objc optional func title(for g: Grid) -> String?
            func required(_ g: Grid)
        }
        class Grid: NSView {
            weak var delegate: GridDelegate?
            func pick() { delegate?.grid?(self, didSelect: 1); let t = delegate?.title?(for: self) }
        }
        """])
        let p = file(r, "P.swift")
        #expect(!p.contains("optional func"))
        #expect(p.contains("delegate?.grid(self, didSelect: 1)"))
        #expect(p.contains("delegate?.title(for: self)"))
        #expect(p.contains("extension GridDelegate {\n    func grid(_ g: Grid, didSelect row: Int) {}\n    func title(for g: Grid) -> String? { nil }\n}"))
    }

    @Test func conditionsAndStrings() throws {
        let r = try port(["C.swift": """
        #if os(macOS)
        let s = NSMutableAttributedString()
        let k = #keyPath(Person.name)
        #endif
        """])
        let c = file(r, "C.swift")
        #expect(c.contains("#if (os(macOS) || os(Linux))"))
        #expect(c.contains(#"NSMutableAttributedString(string: "")"#))
        #expect(c.contains(#"let k = "name""#))
    }

    @Test func lintNotes() throws {
        let r = try port(["K.swift": "import Cocoa\nclass M: NSObject { var o: Any?; func f() { o = self.observe(\\.x) { _, _ in } } }\n"])
        #expect(r.notes.contains { $0.contains("K.swift:2") && $0.contains("key-value observing") })
    }

    @Test func librariesRegisterThemselvesAndAreRegisteredByTheApp() throws {
        // A library the app uses: its registry is public and named for it; nothing starts there.
        let lib = try port(["Button.swift": "import Cocoa\npublic class ClosureButton: NSView {}\n"]) { $0.isLibrary = true; $0.module = "Controls" }
        #expect(lib.registry.contains("public func _portkitRegister_Controls() {"))
        #expect(lib.registry.contains("ObjCRuntime.registerClass(\"Controls.ClosureButton\""))
        #expect(!lib.registry.contains("static func main()"))
        // The app that uses it imports it and registers it first.
        let libDir = FileManager.default.temporaryDirectory.appendingPathComponent("portkit-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: libDir) }
        try "public class ClosureButton: NSView {}\n".write(to: libDir.appendingPathComponent("Button.swift"), atomically: true, encoding: .utf8)
        let app = try port(["App.swift": "import Cocoa\n@main class AppDelegate: NSObject, NSApplicationDelegate {}\n"]) { $0.uses = [("Controls", libDir)] }
        #expect(app.registry.contains("import Controls"))
        #expect(app.registry.contains("func _portkitRegister() {\n    _portkitRegister_Controls()"))
        #expect(app.registry.contains("static func main()"))
    }

    @Test func frameworksSeeAppKitAndOneBundle() throws {
        // A framework whose umbrella header imports Cocoa needs no import in its Swift files.
        let r = try port(["Item.swift": "public class Item: NSView {\n    let b = Bundle(for: Item.self)\n    let m = Bundle.main\n}\n"]) { $0.importsAppKitImplicitly = true }
        let text = file(r, "Item.swift")
        #expect(text.hasPrefix("import AppKit\n"))
        // A port is one program: a class's bundle is the app's.
        #expect(text.contains("let b = Bundle.app"))
        #expect(text.contains("let m = Bundle.app"))
    }
}
