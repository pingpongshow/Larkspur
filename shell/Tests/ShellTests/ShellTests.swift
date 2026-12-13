import Testing
import LarkspurKit
@testable import LarkspurSystem
@testable import larkspur_shell

@Suite struct ShellTests {
    @Test func labelsLoseTheirMarks() {
        #expect(MenuText.plain("_File") == "File")
        #expect(MenuText.plain("Save _As...") == "Save As…")
        #expect(MenuText.plain("snake__case") == "snake_case")
        #expect(MenuText.plain("ファイル(_F)") == "ファイル")
        #expect(MenuText.plain("開く(_O)...") == "開く…")
        #expect(MenuText.plain("Zoom (100%)") == "Zoom (100%)")
    }

    @Test func shortcutsBecomeThoseOfAMac() {
        #expect(MenuText.shortcut(["Control", "S"]) == Shortcut("s"))
        #expect(MenuText.shortcut(["Control", "Shift", "Page_Up"]) == Shortcut(.pageUp, [.command, .shift]))
        #expect(MenuText.shortcut(gtk: "<Primary><Shift>n") == Shortcut("n", [.command, .shift]))
        #expect(MenuText.shortcut(gtk: "<Alt>Up") == Shortcut(.up, .option))
        #expect(MenuText.shortcut(["F5"]) == Shortcut(.function(5), []))
        // These have another meaning here.
        for other in ["<Alt>Left", "<Control>h", "<Control>m"] { #expect(MenuText.shortcut(gtk: other) == nil) }
        #expect(MenuText.shortcut([]) == nil)
    }

    @Test func desktopEntries() {
        let text = """
        # A comment
        [Desktop Entry]
        Name=Text Editor
        Name[de]=Texteditor
        Name[de_AT] = Schreiber
        StartupWMClass=editor
        [Desktop Action new]
        Name=New Window
        """
        #expect(DesktopEntry.parse(text, id: "a", languages: ["C"])?.name == "Text Editor")
        #expect(DesktopEntry.parse(text, id: "a", languages: ["de_DE", "de"])?.name == "Texteditor")
        #expect(DesktopEntry.parse(text, id: "a", languages: ["de_AT", "de"])?.name == "Schreiber")
        #expect(DesktopEntry.parse(text, id: "a")?.windowClass == "editor")
        #expect(DesktopEntry.parse("[Other]\nName=x", id: "a") == nil)
    }

    @Test func busValues() {
        let value = BusValue.array("{sv}", [.entry(.string("on"), .variant(.bool(true))), .entry(.string("n"), .variant(.int32(-3)))])
        #expect(value.type == "a{sv}")
        #expect(value.dictionary["on"]?.bool == true && value.dictionary["n"]?.int == -3)
        #expect(BusValue.structure([.uint32(1), .array("s", [])]).type == "(uas)")
    }
}
