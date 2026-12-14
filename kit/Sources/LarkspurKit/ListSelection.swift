import Foundation

/// Which rows of a list are selected, and how clicks and keys change that.
struct ListSelection: Equatable {
    private(set) var rows = IndexSet()
    /// Where selecting a range started.
    private(set) var anchor: Int?
    /// The row that was chosen last, from which the arrows go on.
    private(set) var lead: Int?
    var allowsMultiple = false
    var count = 0

    mutating func select(_ row: Int?) {
        guard let row, row >= 0, row < count else { (rows, anchor, lead) = ([], nil, nil); return }
        (rows, anchor, lead) = ([row], row, row)
    }
    mutating func set(_ new: IndexSet) {
        rows = new.filteredIndexSet { $0 >= 0 && $0 < count }
        if !allowsMultiple, rows.count > 1 { rows = [rows.first!] }
        (anchor, lead) = (rows.first, rows.last)
    }
    /// Command-click.
    mutating func toggle(_ row: Int) {
        guard allowsMultiple || !rows.contains(row) else { return select(nil) }
        guard allowsMultiple else { return select(row) }
        if rows.contains(row) { rows.remove(row) } else { rows.insert(row) }
        (anchor, lead) = (row, row)
    }
    /// Shift-click: from the anchor up to here, instead of the last such range.
    mutating func extend(to row: Int) {
        guard allowsMultiple, let anchor, row >= 0, row < count else { return select(row) }
        if let lead { rows.remove(integersIn: min(anchor, lead)...max(anchor, lead)) }
        rows.insert(integersIn: min(anchor, row)...max(anchor, row))
        lead = row
    }
    mutating func move(by distance: Int, extending: Bool) {
        guard count > 0 else { return }
        // With nothing selected, start from the end that the arrow comes from.
        let from = lead ?? (distance > 0 ? -1 : count)
        let to = max(0, min(count - 1, from + distance))
        if extending { extend(to: to) } else { select(to) }
    }
    /// To the first or the last row.
    mutating func jump(toEnd: Bool, extending: Bool) {
        guard count > 0 else { return }
        let to = toEnd ? count - 1 : 0
        if extending { extend(to: to) } else { select(to) }
    }
    mutating func selectAll() {
        guard allowsMultiple, count > 0 else { return }
        (rows, anchor, lead) = (IndexSet(integersIn: 0..<count), 0, count - 1)
    }
    /// The rows have other places now.
    mutating func restore(_ new: IndexSet, lead newLead: Int?, count newCount: Int) {
        count = newCount
        rows = new.filteredIndexSet { $0 >= 0 && $0 < newCount }
        lead = newLead.flatMap { rows.contains($0) ? $0 : nil } ?? rows.last
        if anchor.map({ !rows.contains($0) }) ?? true { anchor = lead }
    }
    /// The list got longer or shorter.
    mutating func resize(_ new: Int) {
        count = new
        rows = rows.filteredIndexSet { $0 < new }
        if let a = anchor, a >= new { anchor = rows.last }
        if let l = lead, l >= new { lead = rows.last }
    }
}
