import Foundation
import Testing
@testable @_spi(Shell) import LarkspurKit

// As in an app, where menus belong to one thread.
@Suite(.serialized) struct MenuTests {
    @Test func keysHaveNames() {
        for key in [Key.left, .pageDown, .returnKey, .deleteForward, .character("s"), .character("+")] {
            #expect(key.name.flatMap(Key.init(name:)) == key)
        }
        #expect(Key(name: "nonsense") == nil)
        #expect(Key(name: "S") == .character("s"))
    }

    @Test func menusSurviveTheJourney() throws {
        let on = MenuItem("Bold", shortcut: Shortcut("b", [.command, .shift]), state: .on) {}
        let off = MenuItem("Off", isEnabled: false) {}
        let menus = [MenuItem("Format", submenu: Menu([.heading("Style"), on, .separator, off, MenuItem("More", submenu: Menu([]))]))]
        var number: UInt32 = 0
        let description = MenuDescription(menus) { _ in number += 1; return number }
        let data = try JSONEncoder().encode(description)
        let read = try JSONDecoder().decode(MenuDescription.self, from: data)
        #expect(read == description)
        var chosen: UInt32?
        let items = read.makeItems(choose: { chosen = $0 }, command: { _ in })[0].submenu!.items
        #expect(items.map(\.title) == ["Style", "Bold", "", "Off", "More"])
        #expect(items[1].shortcut == Shortcut("b", [.command, .shift]) && items[1].state == .on)
        #expect(!items[0].canBeChosen && !items[2].canBeChosen && !items[3].canBeChosen)
        #expect(items[4].submenu != nil)
        items[1].action()
        #expect(chosen != nil && chosen == read.menus[0].items?[1].id)
    }

    @Test func coloursSurviveTheJourneyToo() throws {
        var chosen: [String] = []
        let row = MenuItem.dots("Tags…", [("Red", 0xFF5B52), ("Blue", 0x3F8DF5)].map { name, hex in MenuItem(name, color: Color(hex: hex), state: name == "Red" ? .on : .off) { chosen.append(name) } })
        let menus = [MenuItem("File", submenu: Menu([row]))]
        var known: [UInt32: MenuItem] = [:]
        let description = MenuDescription(menus) { known[UInt32(known.count + 1)] = $0; return UInt32(known.count) }
        let read = try JSONDecoder().decode(MenuDescription.self, from: try JSONEncoder().encode(description))
        let made = read.makeItems(choose: { known[$0]?.action() }, command: { _ in })[0].submenu!.items[0]
        #expect(made.kind == .dots && made.canBeChosen && made.dots.map(\.title) == ["Red", "Blue"] && made.dots[0].state == .on && made.dots[1].color == Color(hex: 0x3F8DF5))
        made.dots[1].action()
        #expect(chosen == ["Blue"])
    }

    @Test func groupsWithoutDrawingsStartFurtherOut() {
        let menu = Menu([MenuItem("Copy", shortcut: Shortcut("c")) {}, MenuItem("Something of its own") {}, .separator, MenuItem("Plain") {}])
        let columns = MenuPopup.Columns(menu)
        #expect(columns[0].text == columns[1].text && columns[0].text > columns[0].symbol)
        #expect(columns[3].text == columns[3].symbol && columns.keyWidth > 0 && !columns.hasState)
    }

    @Test func wellKnownItemsHaveDrawings() {
        #expect(MenuSymbols.find("Save As…") == MenuSymbols.find("save as") && MenuSymbols.find("Copy") != nil)
        #expect(MenuSymbols.find("Quit Files") == .power && MenuSymbols.find("Zebra") == nil)
        // What is written there is asked for once only.
        #expect(MenuSymbols.find("Open “Report.pdf”") != nil)
    }

    @Test func menusWithoutEndAreCutOff() {
        let endless = Menu([])
        endless.items = [MenuItem("Again", submenu: endless)]
        let description = MenuDescription([MenuItem("Top", submenu: endless)]) { _ in 1 }
        var depth = 0, item = description.menus.first
        while let next = item { depth += 1; item = next.items?.first }
        #expect(depth <= MenuDescription.depth + 1)
    }

    @Test func anOpenMenuTakesOverOnlyTheSameItems() {
        let old = Menu([MenuItem("A") {}, .separator, MenuItem("B") {}])
        let same = Menu([MenuItem("A2", isEnabled: false) {}, .separator, MenuItem("B") {}])
        #expect(old.update(from: same))
        #expect(old.items[0].title == "A2" && !old.items[0].isEnabled)
        #expect(!old.update(from: Menu([MenuItem("A") {}, MenuItem("B") {}, .separator])))
        #expect(!old.update(from: Menu([MenuItem("A") {}])))
        #expect(old.items.count == 3)
    }
}
