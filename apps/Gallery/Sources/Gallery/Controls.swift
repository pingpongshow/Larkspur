import Foundation
import LarkspurKit

/// A control with its name beside it.
func row(_ name: String, _ view: View) -> Stack {
    let label = Label(name, alignment: .trailing)
    view.accessibilityLabel = name
    return Stack(.horizontal, spacing: 12, [Fixed(label, width: 90), view]).stretching(view)
}
final class Fixed: View {
    private let inside: View, width: Double
    init(_ inside: View, width: Double) { self.inside = inside; self.width = width; super.init(); addSubview(inside) }
    override func naturalSize(forWidth: Double?) -> Size { Size(width, inside.naturalSize(forWidth: width).height) }
    override func layout() { inside.frame = bounds }
}

func showControls() {
    let window = Window(title: "Controls", size: Size(460, 470), minimumSize: Size(380, 470))
    let progress = ProgressBar(0.3)
    let popUp = PopUpButton(["Red", "Green", "Blue", "A longer colour"], selected: 1) { print("colour: \($0)") }
    popUp.accessibilityLabel = "Pop-up"
    let all = Checkbox("Several", state: .mixed) { print("several: \($0)") }
    let off = Checkbox("Not available", state: .on)
    off.isEnabled = false
    let noSlider = Slider(0.6); noSlider.isEnabled = false
    let simple = Stack(.vertical, spacing: 12, [
        row("Check boxes", Stack(.horizontal, spacing: 16, [Checkbox("Agree") { print("agree: \($0)") }, all, off])),
        row("Radio buttons", RadioGroup(["Small", "Medium", "Large"], selected: 1) { print("size: \($0)") }),
        row("Pop-up", Stack(.horizontal, [popUp])),
        row("Switch", Switch { print("switch: \($0)") }),
        row("Slider", Slider(0.3) { print(String(format: "slider: %.2f", $0)); progress.value = $0 }),
        row("Steps", Slider(2, in: 0...5, step: 1, showsTicks: true) { print("steps: \(Int($0))") }),
        row("Not available", noSlider),
        row("Progress", progress),
        row("Working", Stack(.horizontal, spacing: 12, [Spinner()])),
    ])
    let buttons = Stack(.vertical, spacing: 10, alignment: .leading, [
        Label("Alerts and menus", font: Font(size: 13, weight: 600)),
        Button("Alert…") {
            Alert("Save the changes to “Letter”?", message: "Your changes are lost if you don’t save them.")
                .button("Save") { print("alert: save") }.button("Cancel", role: .cancel) { print("alert: cancel") }
                .button("Don’t Save", role: .destructive) { print("alert: lose") }.show(on: window)
        },
        Button("Warning…") {
            Alert("Empty the Trash?", message: "This cannot be undone.", style: .warning)
                .button("Empty", role: .destructive) { print("alert: empty") }.button("Cancel", role: .cancel) { print("alert: cancel") }.show()
        },
        MenuButton(),
        Button("Symbol", symbol: .folder) { print("symbol") },
    ])
    let tabs = TabView([("Controls", simple), ("Buttons", buttons)])
    tabs.onChange = { print("tab: \($0)") }
    window.content.addSubview(Filling(Stack(.vertical, insets: Insets(20), [tabs]).stretching(tabs)))
    Application.shared.mainMenu = Menu([
        MenuItem("File", submenu: Menu([MenuItem("New", shortcut: Shortcut("n")) { print("menu: new") }])),
    ])
}

final class MenuButton: View {
    private let button = Button("Menu") {}
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(button)
        button.action = { [unowned self] in menu().open(below: button) }
    }
    override func naturalSize(forWidth: Double?) -> Size { button.naturalSize() }
    override func layout() { button.frame = bounds }
    private func menu() -> Menu {
        Menu([
            .heading("Sort by"),
            MenuItem("Name", state: .on) { print("menu: name") }, MenuItem("Size") { print("menu: size") },
            .separator,
            MenuItem("Open", shortcut: Shortcut("o")) { print("menu: open") },
            MenuItem("Not available", isEnabled: false) { print("menu: wrong") },
            MenuItem("Open With", submenu: Menu([
                MenuItem("Editor") { print("menu: editor") }, MenuItem("Viewer") { print("menu: viewer") },
                MenuItem("Other", submenu: Menu((1...60).map { i in MenuItem("App \(i)") { print("menu: app \(i)") } })),
            ])),
        ])
    }
}

func showBrowser() {
    var files = (1...5000).map { (name: "File \($0)", size: ($0 * 7919) % 100_000, kind: $0 % 3 == 0 ? "Folder" : "Document") }
    let table = TableView([
        TableColumn("Name", minimumWidth: 140, isFlexible: true, canSort: true, symbol: { files[$0].kind == "Folder" ? .folder : .document }) { files[$0].name },
        TableColumn("Size", width: 90, alignment: .trailing, canSort: true) { "\(files[$0].size) KB" },
        TableColumn("Kind", width: 100, canSort: true) { files[$0].kind },
    ], rowCount: files.count)
    table.allowsMultipleSelection = true
    table.accessibilityLabel = "Files"
    table.onSelect = { rows in print("files: \(rows.count) \(rows.first.map { files[$0].name } ?? "none")") }
    table.onOpen = { print("open: \(files[$0].name)") }
    table.onSort = { column, ascending in
        files.sort { a, b in
            let before = column == 0 ? a.name < b.name : column == 1 ? a.size < b.size : a.kind < b.kind
            let same = column == 0 ? a.name == b.name : column == 1 ? a.size == b.size : a.kind == b.kind
            return !same && before == ascending
        }
        print("sorted: \(column) \(ascending) \(files[0].name)")
        table.reload()
    }
    table.rowMenu = { rows in Menu([MenuItem("Open \(rows.count)") { print("menu: open \(rows.count)") }]) }
    let places = ["Recents", "Documents", "Downloads", "Pictures"]
    let sidebar = TableView(list: places.count, style: .sidebar, symbol: { $0 == 0 ? .document : .folder }) { places[$0] }
    sidebar.accessibilityLabel = "Places"
    sidebar.onSelect = { print("place: \($0.first.map { places[$0] } ?? "none")") }
    var split: SplitView!
    let toolbar = Toolbar(
        leading: [ToolbarButton(.sidebar, "Sidebar") { split.setCollapsed(!split.isCollapsed) }],
        trailing: [ToolbarButton(.grid, "Icons") { print("tool: icons") }, ToolbarButton(.list, "List") { print("tool: list") },
                   ToolbarButton(.share, "Share") { print("tool: share") }, ToolbarButton(.trash, "Delete") { print("tool: delete") }])
    let window = Window(title: "Documents", size: Size(720, 400), minimumSize: Size(320, 200), toolbar: toolbar, isFullHeight: true)
    split = SplitView(side: SidebarBackground(sidebar), main: BelowTitle(table), length: 180, limits: 140...300)
    split.onChange = { print("split: \(split.isCollapsed ? 0 : Int(split.length))") }
    window.content.addSubview(Filling(split))
    sidebar.selectedRows = [1]
    table.focus()
}
final class BelowTitle: View {
    private let inside: View
    init(_ inside: View) { self.inside = inside; super.init(); addSubview(inside) }
    override func layout() {
        let top = window?.titleBarHeight ?? 0
        inside.frame = Rect(0, top, bounds.width, bounds.height - top)
    }
}
