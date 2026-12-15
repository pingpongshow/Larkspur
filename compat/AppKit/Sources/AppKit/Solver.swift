import Foundation
/// A Cassowary constraint solver, after the Kiwi implementation: linear equalities and
/// inequalities, required or of a weight, solved incrementally with the dual simplex method.
final class LayoutSolver {
    final class Variable: Hashable {
        let name: String
        var value = 0.0
        init(_ name: String) { self.name = name }
        static func == (a: Variable, b: Variable) -> Bool { a === b }
        func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
    }
    /// `terms` plus `constant`, compared with zero.
    struct Expression {
        var terms: [(Variable, Double)] = []
        var constant = 0.0
        init(_ terms: [(Variable, Double)] = [], _ constant: Double = 0) { (self.terms, self.constant) = (terms, constant) }
    }
    enum Relation { case lessOrEqual, equal, greaterOrEqual }
    final class Constraint: Hashable {
        let expression: Expression, relation: Relation, strength: Double
        init(_ e: Expression, _ r: Relation, _ strength: Double) { (expression, relation, self.strength) = (e, r, LayoutSolver.clip(strength)) }
        static func == (a: Constraint, b: Constraint) -> Bool { a === b }
        func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
    }
    static let required = 1_001_001_000.0
    static func strength(priority p: Float) -> Double {
        if p >= 1000 { return required }
        let w = Double(max(1, p))
        // Higher priorities must win clearly over many lower ones.
        return w * w * w / 1000
    }
    static func clip(_ s: Double) -> Double { min(max(s, 0), required) }

    enum SymbolKind { case invalid, external, slack, error, dummy }
    struct Sym: Hashable { let id: Int; let kind: SymbolKind; static let invalid = Sym(id: 0, kind: .invalid) }

    final class Row {
        var constant: Double
        var cells: [Sym: Double] = [:]
        init(_ c: Double = 0) { constant = c }
        init(copy: Row) { constant = copy.constant; cells = copy.cells }
        func add(_ v: Double) -> Double { constant += v; return constant }
        func insert(_ s: Sym, _ coefficient: Double = 1) {
            let c = (cells[s] ?? 0) + coefficient
            if Swift.abs(c) < 1e-8 { cells[s] = nil } else { cells[s] = c }
        }
        func insert(_ row: Row, _ coefficient: Double = 1) {
            constant += row.constant * coefficient
            for (s, c) in row.cells {
                let v = (cells[s] ?? 0) + c * coefficient
                if Swift.abs(v) < 1e-8 { cells[s] = nil } else { cells[s] = v }
            }
        }
        func remove(_ s: Sym) { cells[s] = nil }
        func reverseSign() { constant = -constant; for (s, c) in cells { cells[s] = -c } }
        func solve(for s: Sym) {
            let coeff = -1.0 / cells[s]!
            cells[s] = nil
            constant *= coeff
            for (k, c) in cells { cells[k] = c * coeff }
        }
        func solve(for lhs: Sym, _ rhs: Sym) { insert(lhs, -1); solve(for: rhs) }
        func coefficient(for s: Sym) -> Double { cells[s] ?? 0 }
        func substitute(_ s: Sym, _ row: Row) {
            guard let c = cells.removeValue(forKey: s) else { return }
            insert(row, c)
        }
    }

    private struct Tag { var marker: Sym, other: Sym }

    private var constraints: [Constraint: Tag] = [:]
    private var rows: [Sym: Row] = [:]
    private var vars: [Variable: Sym] = [:]
    private var infeasible: [Sym] = []
    private var objective = Row()
    private var artificial: Row?
    private var nextID = 1

    enum Failure: Error { case duplicate, unsatisfiable, unknown, failedToFindLeaving }

    var count: Int { constraints.count }
    func has(_ c: Constraint) -> Bool { constraints[c] != nil }

    func add(_ c: Constraint) throws {
        guard constraints[c] == nil else { throw Failure.duplicate }
        var tag = Tag(marker: .invalid, other: .invalid)
        let row = createRow(c, &tag)
        var subject = chooseSubject(row, tag)
        if subject.kind == .invalid, allDummies(row) {
            if Swift.abs(row.constant) >= 1e-8 { throw Failure.unsatisfiable }
            subject = tag.marker
        }
        if subject.kind == .invalid {
            if !(try addWithArtificialVariable(row)) { throw Failure.unsatisfiable }
        } else {
            row.solve(for: subject)
            substitute(subject, row)
            rows[subject] = row
        }
        constraints[c] = tag
        try optimize(objective)
    }

    func remove(_ c: Constraint) throws {
        guard let tag = constraints.removeValue(forKey: c) else { throw Failure.unknown }
        removeEffects(c, tag)
        if rows.removeValue(forKey: tag.marker) == nil {
            guard let leaving = markerLeavingRow(tag.marker) else { throw Failure.failedToFindLeaving }
            let row = rows.removeValue(forKey: leaving)!
            row.solve(for: leaving, tag.marker)
            substitute(tag.marker, row)
        }
        try optimize(objective)
    }

    /// Writes the solution into the variables.
    func updateVariables() {
        for (v, s) in vars { v.value = rows[s]?.constant ?? 0 }
    }

    // MARK: Internals

    private func symbol(_ kind: SymbolKind) -> Sym { nextID += 1; return Sym(id: nextID, kind: kind) }
    private func symbol(for v: Variable) -> Sym {
        if let s = vars[v] { return s }
        let s = symbol(.external); vars[v] = s; return s
    }

    private func createRow(_ c: Constraint, _ tag: inout Tag) -> Row {
        let e = c.expression
        let row = Row(e.constant)
        for (v, coefficient) in e.terms where Swift.abs(coefficient) >= 1e-8 {
            let s = symbol(for: v)
            if let other = rows[s] { row.insert(other, coefficient) } else { row.insert(s, coefficient) }
        }
        switch c.relation {
        case .lessOrEqual, .greaterOrEqual:
            let coeff = c.relation == .lessOrEqual ? 1.0 : -1.0
            let slack = symbol(.slack)
            tag.marker = slack
            row.insert(slack, coeff)
            if c.strength < Self.required {
                let error = symbol(.error)
                tag.other = error
                row.insert(error, -coeff)
                objective.insert(error, c.strength)
            }
        case .equal:
            if c.strength < Self.required {
                let ep = symbol(.error), em = symbol(.error)
                tag.marker = ep; tag.other = em
                row.insert(ep, -1); row.insert(em, 1)
                objective.insert(ep, c.strength); objective.insert(em, c.strength)
            } else {
                let dummy = symbol(.dummy)
                tag.marker = dummy
                row.insert(dummy)
            }
        }
        if row.constant < 0 { row.reverseSign() }
        return row
    }

    private func chooseSubject(_ row: Row, _ tag: Tag) -> Sym {
        for s in row.cells.keys where s.kind == .external { return s }
        if tag.marker.kind == .slack || tag.marker.kind == .error, row.coefficient(for: tag.marker) < 0 { return tag.marker }
        if tag.other.kind == .slack || tag.other.kind == .error, row.coefficient(for: tag.other) < 0 { return tag.other }
        return .invalid
    }
    private func allDummies(_ row: Row) -> Bool { row.cells.keys.allSatisfy { $0.kind == .dummy } }

    private func addWithArtificialVariable(_ row: Row) throws -> Bool {
        let art = symbol(.slack)
        rows[art] = Row(copy: row)
        artificial = Row(copy: row)
        try optimize(artificial!)
        let success = Swift.abs(artificial!.constant) < 1e-8
        artificial = nil
        if let r = rows.removeValue(forKey: art) {
            if r.cells.isEmpty { return success }
            let entering = anyPivotableSymbol(r)
            if entering.kind == .invalid { return false }
            r.solve(for: art, entering)
            substitute(entering, r)
            rows[entering] = r
        }
        for (_, r) in rows { r.remove(art) }
        objective.remove(art)
        return success
    }

    private func substitute(_ s: Sym, _ row: Row) {
        for (k, r) in rows {
            r.substitute(s, row)
            if k.kind != .external, r.constant < 0 { infeasible.append(k) }
        }
        objective.substitute(s, row)
        artificial?.substitute(s, row)
    }

    private func optimize(_ objective: Row) throws {
        while true {
            let entering = enteringSymbol(objective)
            if entering.kind == .invalid { return }
            guard let leaving = leavingRow(entering) else { throw Failure.failedToFindLeaving }
            let row = rows.removeValue(forKey: leaving)!
            row.solve(for: leaving, entering)
            substitute(entering, row)
            rows[entering] = row
        }
    }

    private func dualOptimize() throws {
        while let leaving = infeasible.popLast() {
            guard let row = rows[leaving], row.constant < 0 else { continue }
            let entering = dualEnteringSymbol(row)
            if entering.kind == .invalid { throw Failure.failedToFindLeaving }
            rows[leaving] = nil
            row.solve(for: leaving, entering)
            substitute(entering, row)
            rows[entering] = row
        }
    }

    private func enteringSymbol(_ objective: Row) -> Sym {
        // The lowest id among improving symbols keeps the choice stable.
        var best = Sym.invalid
        for (s, c) in objective.cells where s.kind != .dummy && c < 0 {
            if best.kind == .invalid || s.id < best.id { best = s }
        }
        return best
    }
    private func dualEnteringSymbol(_ row: Row) -> Sym {
        var entering = Sym.invalid, ratio = Double.greatestFiniteMagnitude
        for (s, c) in row.cells where c > 0 && s.kind != .dummy {
            let r = objective.coefficient(for: s) / c
            if r < ratio || (r == ratio && s.id < entering.id) { ratio = r; entering = s }
        }
        return entering
    }
    private func anyPivotableSymbol(_ row: Row) -> Sym {
        for s in row.cells.keys where s.kind == .slack || s.kind == .error { return s }
        return .invalid
    }
    private func leavingRow(_ entering: Sym) -> Sym? {
        var ratio = Double.greatestFiniteMagnitude, found: Sym?
        for (s, r) in rows where s.kind != .external {
            let c = r.coefficient(for: entering)
            if c < 0 {
                let rr = -r.constant / c
                if rr < ratio || (rr == ratio && s.id < found!.id) { ratio = rr; found = s }
            }
        }
        return found
    }
    private func markerLeavingRow(_ marker: Sym) -> Sym? {
        var r1 = Double.greatestFiniteMagnitude, r2 = Double.greatestFiniteMagnitude
        var first: Sym?, second: Sym?, third: Sym?
        for (s, r) in rows {
            let c = r.coefficient(for: marker)
            if c == 0 { continue }
            if s.kind == .external { third = s }
            else if c < 0 { let ratio = -r.constant / c; if ratio < r1 { r1 = ratio; first = s } }
            else { let ratio = r.constant / c; if ratio < r2 { r2 = ratio; second = s } }
        }
        return first ?? second ?? third
    }
    private func removeEffects(_ c: Constraint, _ tag: Tag) {
        func effect(_ s: Sym) {
            if let r = rows[s] { objective.insert(r, -c.strength) } else { objective.insert(s, -c.strength) }
        }
        if tag.marker.kind == .error { effect(tag.marker) }
        if tag.other.kind == .error { effect(tag.other) }
    }

    // MARK: Edit variables, for values that change often such as the window's size

    private struct Edit { let tag: Tag; let constraint: Constraint; var constant: Double }
    private var edits: [Variable: Edit] = [:]

    func addEdit(_ v: Variable, strength: Double) throws {
        guard edits[v] == nil else { return }
        let c = Constraint(Expression([(v, 1)]), .equal, min(strength, Self.required - 1))
        try add(c)
        edits[v] = Edit(tag: constraints[c]!, constraint: c, constant: 0)
    }
    func hasEdit(_ v: Variable) -> Bool { edits[v] != nil }
    func removeEdit(_ v: Variable) throws {
        guard let e = edits.removeValue(forKey: v) else { return }
        try remove(e.constraint)
    }
    func suggest(_ v: Variable, _ value: Double) throws {
        guard var e = edits[v] else { return }
        let delta = value - e.constant
        e.constant = value
        edits[v] = e
        if let row = rows[e.tag.marker] {
            if row.add(-delta) < 0 { infeasible.append(e.tag.marker) }
        } else if let row = rows[e.tag.other] {
            if row.add(delta) < 0 { infeasible.append(e.tag.other) }
        } else {
            for (s, r) in rows {
                let c = r.coefficient(for: e.tag.marker)
                if c != 0, r.add(delta * c) < 0, s.kind != .external { infeasible.append(s) }
            }
        }
        try dualOptimize()
    }
}
