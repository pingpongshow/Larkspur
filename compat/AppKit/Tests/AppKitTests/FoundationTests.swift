import Testing
import Foundation
@testable import AppKit

/// What AppKit adds to Foundation on Linux.
@Suite struct FoundationTests {
    final class Counter { var value = 0 }

    @Test func undoGroupsAndRedo() {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let c = Counter()
        func set(_ v: Int) {
            let old = c.value
            undo.registerUndo(withTarget: c) { _ in set(old) }
            c.value = v
        }
        undo.beginUndoGrouping(); set(1); undo.setActionName("Typing"); undo.endUndoGrouping()
        undo.beginUndoGrouping(); set(2); set(3); undo.endUndoGrouping()
        #expect(undo.canUndo)
        #expect(undo.undoMenuItemTitle == "Undo")
        undo.undo()
        #expect(c.value == 1)
        #expect(undo.undoMenuItemTitle == "Undo Typing")
        #expect(undo.canRedo)
        undo.redo()
        #expect(c.value == 3)
        undo.undo(); undo.undo()
        #expect(c.value == 0)
        #expect(!undo.canUndo)
        // A new change drops what could be redone.
        undo.beginUndoGrouping(); set(9); undo.endUndoGrouping()
        #expect(!undo.canRedo)
    }

    @Test func undoRegistrationCanBeTurnedOff() {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let c = Counter()
        undo.disableUndoRegistration()
        undo.beginUndoGrouping(); undo.registerUndo(withTarget: c) { $0.value = 5 }; undo.endUndoGrouping()
        undo.enableUndoRegistration()
        #expect(!undo.canUndo)
        #expect(undo.isUndoRegistrationEnabled)
    }

    @Test func undoSendsNotifications() {
        let undo = UndoManager()
        undo.groupsByEvent = false
        var closed = 0
        let token = NotificationCenter.default.addObserver(forName: .NSUndoManagerDidCloseUndoGroup, object: undo, queue: nil) { _ in closed += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let c = Counter()
        undo.beginUndoGrouping(); undo.registerUndo(withTarget: c) { $0.value = 1 }; undo.endUndoGrouping()
        #expect(closed == 1)
    }

    @Test func fileWrapperRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = FileWrapper(directoryWithFileWrappers: [:])
        let first = package.addRegularFile(withContents: Data("one".utf8), preferredFilename: "a.txt")
        let second = package.addRegularFile(withContents: Data("two".utf8), preferredFilename: "a.txt")
        #expect(first == "a.txt")
        #expect(second == "a 2.txt")
        try package.write(to: folder, options: .atomic, originalContentsURL: nil)
        let read = try FileWrapper(url: folder)
        #expect(read.isDirectory)
        #expect(read.fileWrappers?["a 2.txt"]?.regularFileContents == Data("two".utf8))
        #expect(read.matchesContents(of: folder))
    }

    @Test func sortDescriptorsByKey() {
        let d = NSSortDescriptor(key: "name", ascending: false)
        #expect(d.sortKey == "name")
        #expect(!d.ascending)
        #expect(d.reversedByKey.ascending)
        #expect(d.reversedByKey.sortKey == "name")
    }

    @Test func typesByEnding() {
        #expect(UTType(filenameExtension: "png") == .png)
        #expect(UTType.png.conforms(to: .image))
        #expect(UTType.png.tags[.filenameExtension]?.contains("png") == true)
        #expect(UTType(filenameExtension: "zzqq")?.isDynamic == true)
    }

    @Test func appBundleFallsBackToMain() {
        // The test runner is no `.app`, so its bundle is Foundation's main bundle.
        #expect(Bundle.app.bundlePath == Bundle.main.bundlePath)
    }
}

/// Calling methods and setting properties by name, as nibs and menus do.
@Suite struct RuntimeTests {
    class Base: NSObject { var calls: [String] = []; var title = "" }
    final class Sub: Base {}

    @Test func mostSpecificMethodWins() {
        ObjCRuntime.register("rt_hello:", Base.self) { o, _ in o.calls.append("base"); return nil }
        ObjCRuntime.register("rt_hello:", Sub.self) { $0.calls.append("sub \($1.first.flatMap { $0 } ?? "nil")"); return nil }
        let b = Base(), s = Sub()
        _ = ObjCRuntime.perform(b, Selector("rt_hello:"), ["x"])
        _ = ObjCRuntime.perform(s, Selector("rt_hello:"), ["x"])
        #expect(b.calls == ["base"])
        #expect(s.calls == ["sub x"])
        #expect(ObjCRuntime.responds(s, to: Selector("rt_hello:")))
        #expect(!ObjCRuntime.responds(s, to: Selector("rt_nothing:")))
    }

    @Test func settersAndGetters() {
        ObjCRuntime.registerSetter("rt_title", Base.self) { $0.title = $1 as? String ?? "" }
        ObjCRuntime.registerGetter("rt_title", Base.self) { $0.title }
        let s = Sub()
        #expect(ObjCRuntime.setValue("Hello", forKey: "rt_title", of: s))
        #expect((ObjCRuntime.value(forKey: "rt_title", of: s) ?? nil) as? String == "Hello")
        #expect(!ObjCRuntime.setValue("x", forKey: "rt_missing", of: s))
    }

    @Test func selectorsCountArguments() {
        #expect(Selector("a:b:").argumentCount == 2)
        #expect(Selector("terminate:").argumentCount == 1)
    }

    @Test func appKitActionsAreRegistered() {
        Startup.once()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        #expect(ObjCRuntime.responds(w, to: Selector("performClose:")))
        #expect(ObjCRuntime.responds(NSTextView(), to: Selector("copy:")))
    }
}
