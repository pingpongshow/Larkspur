import Foundation
import Testing
@testable import Fonts
import LarkspurSystem

struct LibraryTests {
    private let text = """
        Mine\tBold\tMine Bold\t/a/Mine-Bold.ttf\t0\tFalse\t200\t0\t\ten|de
        Mine\tRegular\tMine\t/a/Mine.ttf\t0\tFalse\t80\t0\t\ten|de
        Mine\tItalic\tMine Italic\t/a/Mine-I.ttf\t0\tFalse\t80\t100\t\ten
        Flex\tRegular\tFlex\t/a/Flex.ttf\t0\tTrue\t[0 210]\t0\t100\ten|el
        Flex\tThin\tFlex Thin\t/a/Flex.ttf\t65536\tFalse\t0\t0\t100\ten|el
        Flex\tRegular\tFlex Regular\t/a/Flex.ttf\t262144\tFalse\t80\t0\t100\ten|el
        Old\tRegular\tOld\t/a/old.pfb\t0\tFalse\t80\t0\t\ten
        broken
        """
    @Test func reads() {
        let all = Library.families(Library.read(text), off: ["Mine"])
        #expect(all.map(\.name) == ["Flex", "Mine"] && all[1].isOff && !all[0].isOff)
        #expect(all[0].faces.map(\.style) == ["Thin", "Regular"] && all[0].isFixed && all[0].main.index == 262144)
        #expect(all[1].faces.map(\.style) == ["Regular", "Italic", "Bold"] && all[1].main.style == "Regular" && all[1].languages == ["en", "de"])
        // Without named styles it is there as a whole.
        #expect(Library.read("V\tRegular\tV\t/a/V.ttf\t0\tTrue\t[0 210]\t0\t\ten").count == 1)
    }
    @Test func rules() {
        let names: Set = ["Noto Sans Thai", "A & B <C>"]
        #expect(Library.names(Library.rule(names)) == names && Library.names("") == [])
    }
    @Test func names() {
        // Two entries: one of Windows in English, one of the oldest platform (1).
        func number(_ n: Int) -> [UInt8] { [UInt8(n >> 8), UInt8(n & 255)] }
        let wide = Array("Ann".utf16).flatMap { number(Int($0)) }, old = Array("Bob".utf8)
        let table = number(0) + number(2) + number(30) + [1, 0, 0, 9, old.count, wide.count].flatMap(number) + [3, 1, 0x409, 9, wide.count, 0].flatMap(number) + wide + old
        #expect(FontNames(table)[.designer] == "Ann" && FontNames(table)[.maker] == nil)
        #expect(FontNames([])[.designer] == nil && FontNames([0, 0, 0, 9])[.designer] == nil)
    }
    @Test func characters() {
        #expect(Characters.code(0x41) == "U+0041" && Characters.code(0x1F600) == "U+1F600" && Characters.name(0x41) == "Latin Capital Letter A")
    }
}
