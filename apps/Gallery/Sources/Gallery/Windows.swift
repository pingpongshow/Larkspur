import Foundation
import LarkspurKit

/// Views below one another, all of the same width.
final class Column: View {
    let rows: [(View, Double)]
    init(_ rows: [(View, Double)]) {
        self.rows = rows
        super.init()
        for (view, _) in rows { addSubview(view) }
    }
    override func layout() {
        guard let parent = superview else { return }
        frame = parent.bounds
        var y = 20.0
        for (view, height) in rows {
            view.frame = Rect(20, y, bounds.width - 40, height)
            y += height + 10
        }
    }
}

var openPanels: [Window] = []

func showWindows() {
    let window = Window(title: "Document", size: Size(420, 330), minimumSize: Size(300, 330))
    let field = TextField(placeholder: "Text")
    field.onChange = { print("document text: \($0)") }
    var count = 0
    window.content.addSubview(Column([
        (Label("Sheets, panels and modal windows"), 20),
        (field, 28),
        (Button("Show Sheet") { count += 1; showSheet(on: window, number: count) }, 30),
        (Button("Show Two Sheets") { for _ in 0..<2 { count += 1; showSheet(on: window, number: count) } }, 30),
        (Button("Show Panel") { showPanel() }, 30),
        (Button("Show Modal Window") { showModal() }, 30),
        (Button("Freeze for 6 Seconds") { print("frozen"); Thread.sleep(forTimeInterval: 6); print("thawed") }, 30),
    ]))
    window.onClose = { print("document closed") }
    let second = Window(title: "Second", size: Size(300, 160))
    second.content.addSubview(Column([(Label("Another document"), 20), (TextField(placeholder: "More text"), 28)]))
}

func showSheet(on window: Window, number: Int) {
    let sheet = Window(title: "Sheet \(number)", size: Size(320, 136), minimumSize: Size(320, 136), kind: .sheet(on: window))
    let name = TextField(placeholder: "Name")
    name.onChange = { print("sheet text: \($0)") }
    let done = Button("Done", style: .prominent) { [unowned sheet] in sheet.close() }
    done.isDefault = true
    sheet.content.addSubview(Column([(Label("Sheet \(number)", font: Font(size: 13, weight: 600)), 18), (name, 28), (done, 30)]))
    sheet.onClose = { print("sheet \(number) closed") }
    sheet.focus(name)
}

func showPanel() {
    let panel = Window(title: "Panel \(openPanels.count + 1)", size: Size(200, 110), minimumSize: Size(160, 110), kind: .panel)
    let field = TextField(placeholder: "Panel text")
    field.onChange = { print("panel text: \($0)") }
    panel.content.addSubview(Column([(field, 28), (Button("Press") { print("panel pressed") }, 30)]))
    openPanels.append(panel)
}

func showModal() {
    let modal = Window(title: "Modal", size: Size(300, 100), minimumSize: Size(300, 100), kind: .modal)
    let done = Button("Close", style: .prominent) { [unowned modal] in modal.close() }
    done.isDefault = true
    modal.content.addSubview(Column([(Label("Answer this first"), 20), (done, 30)]))
}
