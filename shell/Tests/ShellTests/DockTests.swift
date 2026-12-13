import Foundation
import LarkspurKit
@testable import LarkspurSystem
import Testing
@testable import larkspur_shell

@Suite struct DockTests {
    private let icons = Array(repeating: DockLayout.cell, count: 9)
    private func layout(_ pointer: Double?, zoom: Double = 100) -> DockLayout {
        DockLayout(weights: icons, size: 50, zoom: zoom, pointer: pointer, length: 1200)
    }

    @Test func restIsEvenAndCentred() {
        let l = layout(nil)
        #expect(l.places == l.rest)
        #expect(abs(l.rest.first! + l.rest.last! - 1200) < 1e-9)
        #expect((0..<9).allSatisfy { abs(l.scale($0) - 1) < 1e-9 })
    }

    @Test func theIconInTheMiddleGetsTheWantedSize() {
        let rest = layout(nil).rest
        for zoom in [60.0, 84, 112, 128] {
            let l = layout((rest[4] + rest[5]) / 2, zoom: zoom)
            #expect(abs(l.scale(4) * 50 - zoom) < 0.01)
            #expect(l.scale(4) > l.scale(5) && l.scale(5) > l.scale(6) && l.scale(6) > 1 && abs(l.scale(3) - l.scale(5)) < 1e-9)
            #expect(abs(l.scale(8) - 1) < 1e-9)
        }
    }

    /// A click must meet the icon that was there before the zoom, for every
    /// place of the mouse, and the order must never change.
    @Test func iconsStayUnderThePointer() {
        let rest = layout(nil)
        for p in stride(from: rest.rest[0] + 0.5, to: rest.rest[9], by: 1.7) {
            let l = layout(p)
            #expect(l.index(at: p) == rest.index(at: p))
            #expect(zip(l.places, l.places.dropFirst()).allSatisfy { $0 < $1 })
        }
    }

    /// The wave moves on without jumps, also where it leaves the Dock.
    @Test func theZoomIsSmooth() {
        var last = layout(200).places
        for p in stride(from: 200.0, through: 1000, by: 1) {
            let now = layout(p).places
            #expect(zip(now, last).allSatisfy { abs($0 - $1) < 3 })
            last = now
        }
    }

    @Test func manyIconsShrinkUntilTheyFit() {
        for count in [5, 20, 40, 120] {
            let weight = Double(count) * DockLayout.cell
            let (size, zoom) = DockLayout.fit(weight: weight, size: 64, zoom: 128, length: 1280)
            let m = DockLayout.Metrics(size: size)
            #expect(size >= 4 && size <= 64 && zoom >= size)
            #expect(weight * size + DockLayout.growth(size: size, zoom: zoom) + 2 * m.padding <= 1280)
        }
        #expect(DockLayout.fit(weight: 5 * DockLayout.cell, size: 64, zoom: 128, length: 1280).size == 64)
    }

    @Test func settingsFromAnyFile() throws {
        func read(_ text: String) throws -> DockSettings { try JSONDecoder().decode(DockSettings.self, from: Data(text.utf8)) }
        let usual = try read("{}")
        #expect(usual == DockSettings())
        let odd = try read(#"{"size": 9999, "magnifiedSize": -3, "edge": "nowhere", "minimizeEffect": "scale", "apps": ["a", "", "b", "a"], "new": 1, "stacks": [{"path": "/x"}, {"path": "/x"}, {"path": "relative"}]}"#)
        #expect(odd.size == 128 && odd.magnifiedSize == 16 && odd.edge == .bottom && odd.minimizeEffect == .scale && odd.apps == ["a", "b"] && odd.stacks.map(\.path) == ["/x"])
        #expect(try read(String(decoding: JSONEncoder().encode(odd), as: UTF8.self)) == odd)
    }

    @Test func commands() {
        func entry(_ command: String) -> DesktopEntry {
            DesktopEntry.parse("[Desktop Entry]\nName=An App\nIcon=app\nExec=\(command)", id: "app")!
        }
        #expect(entry("app %U").arguments() == ["app"])
        #expect(entry("app --open %f -x").arguments(files: ["/a b", "/c"]) == ["app", "--open", "/a b", "-x"])
        #expect(entry("app %F").arguments(files: ["/a", "/b"]) == ["app", "/a", "/b"])
        #expect(entry("app %u").arguments(files: ["/a b"]) == ["app", "file:///a%20b"])
        #expect(entry(#"sh -c "echo \\"hi\\" \\$HOME 100%%""#).arguments() == ["sh", "-c", "echo \"hi\" $HOME 100%"])
        #expect(entry("app %i --name=%c %d").arguments()?.prefix(4) == ["app", "--icon", "app", "--name=An App"])
        #expect(entry(#"app "never closed"#).arguments() == nil)
        #expect(entry("").arguments() == nil)
    }

    @Test func actionsOfAnApp() {
        let text = "[Desktop Entry]\nName=A\nExec=a\nActions=new;private;none;\n[Desktop Action new]\nName=New\nName[de]=Neu\nExec=a --new\n[Desktop Action private]\nName=Private"
        #expect(DesktopEntry.parse(text, id: "a", languages: ["de"])?.actions == [.init(id: "new", name: "Neu", command: "a --new")])
        #expect(DesktopEntry.parse("[Desktop Entry]\nName=A\nNoDisplay=true", id: "a")?.isHidden == true)
    }

    @Test func iconsOfTheRightSize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(getpid())").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        for (folder, name) in [("hicolor/48x48/apps", "a.png"), ("hicolor/128x128/apps", "a.png"), ("hicolor/256x256@2/apps", "a.png"),
                               ("hicolor/16x16/apps", "b.png"), ("hicolor/scalable/apps", "b.svg"), ("Adwaita/64x64/apps", "c.png"), ("hicolor/symbolic/apps", "d.svg")] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(folder)", withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: "\(root)/\(folder)/\(name)", contents: nil)
        }
        let theme = IconTheme(roots: [root]); #expect(theme.findOwn(["folder"]) == nil)
        #expect(theme.find("a", pixels: 100)?.hasSuffix("128x128/apps/a.png") == true)
        #expect(theme.find("a", pixels: 200)?.hasSuffix("256x256@2/apps/a.png") == true)
        #expect(theme.find("a.png", pixels: 10)?.hasSuffix("48x48/apps/a.png") == true)
        #expect(theme.find("b", pixels: 16)?.hasSuffix("b.svg") == true)
        #expect(theme.find("c", pixels: 512)?.hasSuffix("c.png") == true)
        #expect(theme.find("d", pixels: 64) == nil && theme.find("../a", pixels: 64) == nil && theme.find("", pixels: 64) == nil)
    }

    @Test func shapesOfIcons() {
        func shape(_ inside: (Int, Int) -> Bool, _ color: UInt32 = 0xFF00_00FF) -> IconShape {
            IconShape((0..<64 * 64).map { inside($0 % 64, $0 / 64) ? color : 0 }, side: 64)
        }
        #expect(shape { x, y in (4..<60).contains(x) && (4..<60).contains(y) }.isTile)
        #expect(!shape { x, y in (x - 32) * (x - 32) + (y - 32) * (y - 32) < 900 }.isTile)
        #expect(!shape { x, y in (4..<60).contains(x) && (20..<40).contains(y) }.isTile)
        #expect(shape { _, _ in false }.frame == nil)
        #expect(shape({ _, _ in true }, 0xFFFF_FFFF).brightness > 0.99)
        #expect(shape { x, y in x >= 10 && x < 20 && y == 5 }.frame == Rect(10, 5, 10, 1))
    }

    @Test func theSwitcherFitsOnTheScreen() {
        for count in [1, 3, 12, 40] {
            let l = SwitcherLayout(count: count, room: 1200)
            #expect(l.size.width <= 1200 && l.cell <= 128 && l.size.width >= 200)
            #expect(abs(l.place(0).x + l.place(count - 1).x + l.cell - l.size.width) < 1e-9)
            #expect((0..<count).allSatisfy { l.index(at: Point(l.place($0).x + 2, l.place($0).y + 2)) == $0 })
        }
        #expect(SwitcherLayout(count: 3, room: 1200).index(at: Point(1, 1)) == nil)
    }

    @Test func badgesAndOrder() {
        #expect(LauncherBadges.id("application://org.example.Mail.desktop") == "org.example.Mail")
        #expect(LauncherBadges.id("http://x") == nil && LauncherBadges.id("application://") == nil)
        func file(_ name: String, _ modified: Double, _ added: Double) -> FolderItem { FolderItem(path: "/" + name, name: name, isFolder: false, modified: modified, added: added) }
        let files = [file("b10.txt", 1, 3), file("b9.pdf", 2, 2), file("a.txt", 3, 1)]
        #expect(FolderContents.sort(files, by: .name).map(\.name) == ["a.txt", "b9.pdf", "b10.txt"])
        #expect(FolderContents.sort(files, by: .added).map(\.name) == ["b10.txt", "b9.pdf", "a.txt"])
        #expect(FolderContents.sort(files, by: .modified).map(\.name) == ["a.txt", "b9.pdf", "b10.txt"])
        #expect(FolderContents.sort(files, by: .kind).map(\.name) == ["b9.pdf", "a.txt", "b10.txt"])
    }
}
