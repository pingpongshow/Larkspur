import Testing
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import AppKit

/// Views, Auto Layout, stacks, tables and nibs, without showing a window.
@Suite(.serialized) struct ViewTests {
    init() { Startup.once() }

    @Test func constraintsPlaceViews() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let a = NSView(), b = NSView()
        for v in [a, b] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            a.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            a.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            a.widthAnchor.constraint(equalToConstant: 100), a.heightAnchor.constraint(equalToConstant: 40),
            b.leadingAnchor.constraint(equalTo: a.trailingAnchor, constant: 8),
            b.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            b.centerYAnchor.constraint(equalTo: a.centerYAnchor), b.heightAnchor.constraint(equalTo: a.heightAnchor, multiplier: 0.5),
        ])
        root.layoutSubtreeIfNeeded()
        // Not flipped: y grows upward, so "top 10" puts a's bottom at 300 - 10 - 40.
        #expect(a.frame == NSRect(x: 20, y: 250, width: 100, height: 40))
        #expect(b.frame.minX == 128)
        #expect(b.frame.width == 252)
        #expect(b.frame.height == 20)
        #expect(b.frame.midY == a.frame.midY)
    }

    @Test func priorityDecidesBetweenConstraints() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(v)
        let wide = v.widthAnchor.constraint(equalToConstant: 500)
        wide.priority = .defaultLow
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.topAnchor.constraint(equalTo: root.topAnchor), v.heightAnchor.constraint(equalToConstant: 10),
            v.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor), wide,
        ])
        root.layoutSubtreeIfNeeded()
        #expect(v.frame.width == 200)
    }

    @Test func autoresizingFollowsTheSuperview() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let v = NSView(frame: NSRect(x: 10, y: 10, width: 180, height: 20))
        v.autoresizingMask = [.width, .minYMargin]
        root.addSubview(v)
        root.setFrameSize(NSSize(width: 300, height: 150))
        #expect(v.frame == NSRect(x: 10, y: 60, width: 280, height: 20))
    }

    @Test func stackViewLaysOutInARow() {
        let a = NSView(), b = NSView()
        for v in [a, b] { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalToConstant: 50).isActive = true; v.heightAnchor.constraint(equalToConstant: 20).isActive = true }
        let stack = NSStackView(views: [a, b])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        stack.frame = root.bounds
        root.addSubview(stack)
        stack.layoutSubtreeIfNeeded()
        #expect(a.frame.minX == 5)
        #expect(b.frame.minX == 65)
        #expect(stack.fittingSize.width == 120)
        b.isHidden = true
        stack.layoutSubtreeIfNeeded()
        #expect(stack.fittingSize.width == 60)
    }

    final class Rows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var items = ["One", "Two", "Three"]
        func numberOfRows(in tableView: NSTableView) -> Int { items.count }
        func tableView(_ tableView: NSTableView, objectValueFor column: NSTableColumn?, row: Int) -> Any? { items[row] }
    }

    @Test func tableReadsItsDataSource() {
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        table.addTableColumn(column)
        let rows = Rows()
        table.dataSource = rows
        table.delegate = rows
        table.reloadData()
        #expect(table.numberOfRows == 3)
        table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(table.selectedRow == 1)
        rows.items.insert("Zero", at: 0)
        table.insertRows(at: [0], withAnimation: [])
        // The selection moves with its row.
        #expect(table.selectedRow == 2)
        #expect(table.rect(ofRow: 1).minY == table.rect(ofRow: 0).maxY + table.intercellSpacing.height || table.rect(ofRow: 1).minY == table.rect(ofRow: 0).maxY)
    }

    @Test func outlineViewExpands() {
        final class Tree: NSObject, NSOutlineViewDataSource {
            let tree: [String: [String]] = ["": ["A", "B"], "A": ["A1", "A2"]]
            func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { tree[item as? String ?? ""]?.count ?? 0 }
            func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { tree[item as? String ?? ""]![index] }
            func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { tree[item as! String] != nil }
            func outlineView(_ o: NSOutlineView, objectValueFor c: NSTableColumn?, byItem item: Any?) -> Any? { item }
        }
        let outline = NSOutlineView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        outline.addTableColumn(c)
        outline.outlineTableColumn = c
        let source = Tree()
        outline.dataSource = source
        outline.reloadData()
        #expect(outline.numberOfRows == 2)
        outline.expandItem("A")
        #expect(outline.numberOfRows == 4)
        #expect(outline.item(atRow: 2) as? String == "A2")
        #expect(outline.level(forRow: 2) == 1)
        #expect(outline.parent(forItem: "A2") as? String == "A")
        outline.collapseItem("A")
        #expect(outline.numberOfRows == 2)
    }

    @Test func controlsKeepTheirValues() {
        let field = NSTextField(string: "42")
        #expect(field.integerValue == 42)
        field.doubleValue = 2.5
        #expect(field.stringValue == "2.5")
        let check = NSButton(checkboxWithTitle: "On", target: nil, action: nil)
        check.state = .on
        #expect(check.state == .on)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Red", "Green", "Blue"])
        popup.selectItem(withTitle: "Green")
        #expect(popup.indexOfSelectedItem == 1)
        #expect(popup.titleOfSelectedItem == "Green")
        let slider = NSSlider(value: 5, minValue: 0, maxValue: 10, target: nil, action: nil)
        slider.doubleValue = 20
        #expect(slider.doubleValue == 10)
    }

    final class Owner: NSObject {
        var field: NSTextField?
        var clicks = 0
        func clicked(_ sender: Any?) { clicks += 1 }
    }

    @Test func nibMakesViewsOutletsActionsAndConstraints() throws {
        ObjCRuntime.registerSetter("field", Owner.self) { $0.field = $1 as? NSTextField }
        ObjCRuntime.register("clicked:", Owner.self) { $0.clicked($1.first ?? nil); return nil }
        let xib = """
        <?xml version="1.0" encoding="UTF-8"?>
        <document type="com.apple.InterfaceBuilder3.Cocoa.XIB" version="3.0">
            <objects>
                <customObject id="-2" userLabel="File's Owner" customClass="Owner">
                    <connections><outlet property="field" destination="F1" id="o1"/></connections>
                </customObject>
                <customObject id="-1" userLabel="First Responder" customClass="FirstResponder"/>
                <customView id="V1">
                    <rect key="frame" x="0.0" y="0.0" width="300" height="80"/>
                    <subviews>
                        <textField translatesAutoresizingMaskIntoConstraints="NO" id="F1">
                            <rect key="frame" x="20" y="40" width="100" height="21"/>
                            <textFieldCell key="cell" title="Hello" id="c1">
                                <font key="font" metaFont="system"/>
                            </textFieldCell>
                        </textField>
                        <button translatesAutoresizingMaskIntoConstraints="NO" id="B1">
                            <rect key="frame" x="200" y="10" width="80" height="32"/>
                            <buttonCell key="cell" type="push" title="Go" bezelStyle="rounded" id="c2"/>
                            <connections><action selector="clicked:" target="-2" id="a1"/></connections>
                        </button>
                    </subviews>
                    <constraints>
                        <constraint firstItem="F1" firstAttribute="leading" secondItem="V1" secondAttribute="leading" constant="20" id="k1"/>
                        <constraint firstItem="F1" firstAttribute="top" secondItem="V1" secondAttribute="top" constant="10" id="k2"/>
                        <constraint firstAttribute="trailing" secondItem="B1" secondAttribute="trailing" constant="20" id="k3"/>
                        <constraint firstAttribute="bottom" secondItem="B1" secondAttribute="bottom" constant="10" id="k4"/>
                    </constraints>
                </customView>
            </objects>
        </document>
        """
        let nib = try #require(NSNib(nibData: Data(xib.utf8), bundle: nil))
        let owner = Owner()
        var top: NSArray?
        #expect(nib.instantiate(withOwner: owner, topLevelObjects: &top))
        let view = try #require(top?.compactMap { $0 as? NSView }.first)
        let field = try #require(owner.field)
        #expect(field.stringValue == "Hello")
        #expect(field.superview === view)
        let button = try #require(view.subviews.compactMap { $0 as? NSButton }.first)
        #expect(button.title == "Go")
        button.performClick(nil)
        #expect(owner.clicks == 1)
        view.layoutSubtreeIfNeeded()
        #expect(field.frame.minX == 20)
        #expect(field.frame.maxY == 70)
        #expect(button.frame.maxX == 280)
        #expect(button.frame.minY == 10)
    }

    @Test func nibMenus() throws {
        let xib = """
        <document><objects>
            <customObject id="-2" customClass="NSObject"/>
            <menu title="File" id="M1">
                <items>
                    <menuItem title="Open…" keyEquivalent="o" id="i1"/>
                    <menuItem isSeparatorItem="YES" id="i2"/>
                    <menuItem title="Export" id="i3">
                        <modifierMask key="keyEquivalentModifierMask" shift="YES" command="YES"/>
                        <menu key="submenu" title="Export" id="M2">
                            <items><menuItem title="PDF" tag="3" id="i4"/></items>
                        </menu>
                    </menuItem>
                </items>
            </menu>
        </objects></document>
        """
        let nib = try #require(NSNib(nibData: Data(xib.utf8), bundle: nil))
        var top: NSArray?
        nib.instantiate(withOwner: nil, topLevelObjects: &top)
        let menu = try #require(top?.compactMap { $0 as? NSMenu }.first)
        #expect(menu.items.count == 3)
        #expect(menu.items[0].keyEquivalent == "o")
        #expect(menu.items[0].keyEquivalentModifierMask == .command)
        #expect(menu.items[1].isSeparatorItem)
        #expect(menu.items[2].submenu?.items.first?.tag == 3)
    }

    @Test func fontManagerConverts() {
        let f = NSFont.systemFont(ofSize: 13)
        let bold = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask)
        #expect(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
        #expect(NSFontManager.shared.convert(bold, toNotHaveTrait: .boldFontMask).weightNumber < 600)
        #expect(NSFontManager.shared.convert(f, toSize: 20).pointSize == 20)
    }

    @Test func systemColorsByNibName() {
        let loader = NibLoader(owner: nil, bundle: .main, outer: nil)
        let e = try! XMLElement(xmlString: #"<color key="textColor" name="labelColor" catalog="System" colorSpace="catalog"/>"#)
        #expect(loader.color(e) === NSColor.labelColor || loader.color(e) == NSColor.labelColor)
        let rgb = try! XMLElement(xmlString: #"<color key="x" red="1" green="0.5" blue="0" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>"#)
        #expect(loader.color(rgb)?.greenComponent == 0.5)
    }
}
