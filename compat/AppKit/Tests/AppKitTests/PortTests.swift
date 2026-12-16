import Testing
import Foundation
@testable import AppKit

/// What the first ported apps needed: storyboard controllers that hear viewDidLoad and
/// windowDidLoad, Interface Builder's automatic column identifiers, outlets to cells, a plain NSText,
/// and window tabs. None needs a display.
@Suite(.serialized) struct PortTests {
    init() { Startup.once() }

    final class SceneWindowController: NSWindowController {
        var loads = 0
        override func windowDidLoad() { loads += 1; window?.title = "Loaded" }
    }
    final class SceneViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
        var loads = 0
        var cell: NSTextFieldCell?
        var table: NSTableView?
        override func viewDidLoad() { loads += 1; cell?.stringValue = "from code" }
    }

    @Test func storyboardControllersLoad() throws {
        ObjCRuntime.registerClass("SceneWindowController", SceneWindowController.self) { c in (c as? NSCoder).flatMap { SceneWindowController(coder: $0) } ?? SceneWindowController() }
        ObjCRuntime.registerClass("SceneViewController", SceneViewController.self) { c in (c as? NSCoder).flatMap { SceneViewController(coder: $0) } ?? SceneViewController() }
        ObjCRuntime.registerSetter("cell", SceneViewController.self) { $0.cell = $1 as? NSTextFieldCell }
        ObjCRuntime.registerSetter("table", SceneViewController.self) { $0.table = $1 as? NSTableView }
        let storyboard = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.Cocoa.Storyboard.XIB" version="3.0" initialViewController="WC1">
            <scenes>
                <scene sceneID="S1"><objects>
                    <windowController id="WC1" customClass="SceneWindowController" sceneMemberID="viewController">
                        <window key="window" title="Window" visibleAtLaunch="NO" id="W1">
                            <windowStyleMask key="styleMask" titled="YES" closable="YES"/>
                            <rect key="contentRect" x="0" y="0" width="300" height="200"/>
                        </window>
                        <connections>
                            <segue destination="VC1" kind="relationship" relationship="window.shadowedContentViewController" id="g1"/>
                        </connections>
                    </windowController>
                </objects></scene>
                <scene sceneID="S2"><objects>
                    <viewController id="VC1" customClass="SceneViewController" sceneMemberID="viewController">
                        <view key="view" id="V1">
                            <rect key="frame" x="0" y="0" width="300" height="200"/>
                            <subviews>
                                <textField fixedFrame="YES" translatesAutoresizingMaskIntoConstraints="NO" id="F1">
                                    <rect key="frame" x="10" y="160" width="200" height="22"/>
                                    <textFieldCell key="cell" editable="YES" placeholderString="Path" id="C1"/>
                                </textField>
                                <scrollView fixedFrame="YES" id="SV1">
                                    <rect key="frame" x="0" y="0" width="300" height="150"/>
                                    <clipView key="contentView" id="CV1">
                                        <rect key="frame" x="0" y="0" width="300" height="150"/>
                                        <subviews>
                                            <tableView viewBased="YES" id="T1">
                                                <rect key="frame" x="0" y="0" width="300" height="150"/>
                                                <tableColumns>
                                                    <tableColumn width="280" id="TC1">
                                                        <prototypeCellViews>
                                                            <tableCellView id="P1">
                                                                <rect key="frame" x="0" y="0" width="280" height="17"/>
                                                            </tableCellView>
                                                        </prototypeCellViews>
                                                    </tableColumn>
                                                </tableColumns>
                                            </tableView>
                                        </subviews>
                                    </clipView>
                                </scrollView>
                            </subviews>
                        </view>
                        <connections>
                            <outlet property="cell" destination="C1" id="o1"/>
                            <outlet property="table" destination="T1" id="o2"/>
                        </connections>
                    </viewController>
                </objects></scene>
            </scenes>
        </document>
        """
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("porttests-\(getpid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Scene.storyboard")
        try storyboard.write(to: file, atomically: true, encoding: .utf8)
        let board = try #require(NSStoryboard(file: "Scene", bundle: Bundle(path: folder.path) ?? .main))
        let wc = try #require(board.instantiateInitialController() as? SceneWindowController)
        let vc = try #require(wc.contentViewController as? SceneViewController)
        #expect(wc.loads == 1 && wc.window?.title == "Loaded")
        #expect(vc.loads == 1)
        // The outlet is the field's cell; what code puts in it, the field shows.
        let field = try #require(vc.view.subviews.first { $0 is NSTextField } as? NSTextField)
        #expect(vc.cell === field.cell && field.stringValue == "from code")
        // A column without an identifier has Interface Builder's, and its prototype cell answers to it.
        let table = try #require(vc.table)
        #expect(table.tableColumns.first?.identifier.rawValue == "AutomaticTableColumnIdentifier.0")
        #expect(table.makeView(withIdentifier: table.tableColumns[0].identifier, owner: vc) is NSTableCellView)
    }

    @Test func plainTextHoldsText() {
        let text = NSText(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        text.string = "/home/someone/file.txt"
        #expect(text.string == "/home/someone/file.txt")
        #expect(text.subviews.first is NSTextView)
    }

    @Test func windowTabs() {
        func window(_ title: String) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            w.title = title
            return w
        }
        let (a, b, c) = (window("A"), window("B"), window("C"))
        let alone = a.frame.height
        a.addTabbedWindow(b, ordered: .above)
        a.addTabbedWindow(c, ordered: .below)
        #expect(a.tabbedWindows?.map(\.title) == ["C", "A", "B"])
        #expect(b.tabGroup === a.tabGroup && a.tabGroup?.isTabBarVisible == true)
        // The tab bar takes room in the frame, not from the content.
        #expect(a.contentRect(forFrameRect: a.frame).height == 300 && a.frame.height == alone + a.tabBarHeight && a.tabBarHeight > 0)
        #expect(b.frame == a.frame)
        b.close()
        #expect(a.tabbedWindows?.map(\.title) == ["C", "A"])
        c.close()
        #expect(a.tabbedWindows == nil && a.tabGroup == nil)
        #expect(a.frame.height == alone)
    }

    // What EasyTables and its libraries needed.
    @Test func sortDescriptorsKeepKeyAndComparator() {
        let d = NSSortDescriptor(key: "word", ascending: false) { a, b in (a as! String).count < (b as! String).count ? .orderedAscending : .orderedDescending }
        #expect(d.key == "word" && d.sortKey == "word" && !d.ascending)
        #expect(d.keyComparator?("a", "abc") == .orderedAscending)
        #expect(d.reversedByKey.key == "word" && d.reversedByKey.ascending)
        #expect(NSSortDescriptor(key: "x", ascending: true).keyComparator == nil)
    }

    @Test func emptyImagesAndBundleImages() throws {
        #expect(NSImage().size == .zero)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("appkit-bundle-\(UUID().uuidString)")
        let resources = dir.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A 1 by 1 PNG.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: resources.appendingPathComponent("1.png"))
        let bundle = try #require(Bundle(path: dir.path))
        #expect(bundle.image(forResource: "1.png")?.size == NSSize(width: 1, height: 1))
        #expect(bundle.image(forResource: "1")?.size == NSSize(width: 1, height: 1))
        #expect(bundle.image(forResource: "missing") == nil)
    }

    @Test func menusDecodeWithoutFailing() {
        // As in AppKit, subclasses may chain to init(coder:) without a "?".
        final class ClosureItem: NSMenuItem { required init(coder: NSCoder) { super.init(coder: coder) } }
        let item = ClosureItem(coder: NSCoder())
        #expect(item.title == "")
    }
}

