import Foundation

/// Finds one of many by typing, in a sheet.
public final class Chooser {
    public typealias Choice = (title: String, words: String)
    private let title: String, list: String, confirm: String, all: [Choice], chosen: Int?
    private var found: [Int], onChoose: (Int) -> Void
    /// `words` are found too, besides the title. `onChoose` gets the place among the choices.
    public init(_ title: String, list: String, choices: [Choice], chosen: Int? = nil, confirm: String, _ onChoose: @escaping (Int) -> Void) {
        (self.title, self.list, self.confirm, self.chosen, self.onChoose, all, found) = (title, list, confirm, chosen, onChoose, choices, Array(choices.indices))
    }
    public func show(on window: Window) {
        let size = Size(400, 420), sheet = Window(title: title, size: size, minimumSize: size, kind: .sheet(on: window))
        // This object lives as long as what the views do with it.
        let table = TableView(list: found.count, style: .plain) { self.all[self.found[$0]].title }, field = SearchField(tr("Search"))
        table.accessibilityLabel = list
        table.emptyMessage = tr("No Results")
        let choose = { [unowned sheet, unowned table] in
            guard let i = table.selectedRows.first, self.found.indices.contains(i) else { return }
            self.onChoose(self.found[i])
            sheet.close()
        }
        let add = Button(confirm, style: .prominent) { choose() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (add.isDefault, cancel.isCancel, add.isEnabled) = (true, true, chosen != nil)
        table.onSelect = { [unowned add] in add.isEnabled = !$0.isEmpty }
        table.onOpen = { _ in choose() }
        func simple(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let texts = all.map { simple($0.title + " " + $0.words) }
        field.onChange = { [unowned table] text in
            let words = simple(text).split(separator: " ")
            self.found = texts.indices.filter { i in words.allSatisfy { texts[i].contains($0) } }
            table.selectedRows = []
            table.rowCount = self.found.count
            table.reload()
            if !words.isEmpty, !self.found.isEmpty { table.selectedRows = [0] }
        }
        field.onClear = { [unowned field] in field.text = ""; field.onChange("") }
        field.onEnter = { choose() }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill, [field, table, Stack(.horizontal, [Spacer(), cancel, add])]).stretching(table)
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        if let chosen {
            table.selectedRows = [chosen]
            Application.shared.loop.schedule(after: 0.05) { [weak table] in table?.scrollToRow(chosen) }
        }
        field.edit()
    }
}
