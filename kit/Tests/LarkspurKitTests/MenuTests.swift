import Foundation
import Testing
@testable @_spi(Shell) import LarkspurKit

@Suite struct MenuTests {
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
