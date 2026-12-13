import CTerminal
import Foundation

/// A program in a terminal, and the grid of characters it writes. Line 0 is the
/// first one of the screen; those in the history are negative.
final class Engine {
    private let handle: OpaquePointer
    private var cells: [lt_cell] = []
    private(set) var state: lt_state

    init(columns: Int, lines: Int, history: Int) {
        handle = lt_create(Int32(columns), Int32(lines), Int32(history))
        state = lt_get_state(handle)
    }
    deinit { lt_destroy(handle) }

    var columns: Int { Int(state.columns) }
    var lines: Int { Int(state.lines) }
    var history: Int { Int(state.history) }
    func has(_ mode: Int) -> Bool { Int(state.modes) & mode != 0 }
    /// A program that fills the screen, such as an editor, without a history.
    var isFullScreen: Bool { has(Int(LT_MODE_ALTERNATE)) }
    var takesMouse: Bool { has(Int(LT_MODE_MOUSE_CLICK | LT_MODE_MOUSE_DRAG | LT_MODE_MOUSE_MOTION)) }
    private func refresh() { state = lt_get_state(handle) }

    // MARK: The program

    /// What went wrong, or nil.
    func start(_ path: String, name: String, arguments: [String] = [], environment: [String: String], folder: String) -> String? {
        let argv = ([name] + arguments).map { strdup($0) }, env = environment.map { strdup("\($0.key)=\($0.value)") }
        defer { for p in argv + env { free(p) } }
        let ok = (argv.map { UnsafePointer($0) } + [nil]).withUnsafeBufferPointer { argv in
            (env.map { UnsafePointer($0) } + [nil]).withUnsafeBufferPointer { env in lt_start(handle, path, name, argv.baseAddress, env.baseAddress, folder) }
        }
        return ok ? nil : String(cString: strerror(errno))
    }
    var process: Int32 { lt_process(handle) }
    var foreground: Int32 { lt_foreground(handle) }
    var file: Int32 { lt_handle(handle) }
    enum Reading { case all, more, ended }
    func read() -> Reading {
        defer { refresh() }
        return switch lt_read(handle) { case 0: .all; case 1: .more; default: .ended }
    }
    func write(_ text: String) { write(Array(text.utf8)) }
    func write(_ bytes: [UInt8]) {
        bytes.withUnsafeBytes { lt_write(handle, $0.bindMemory(to: CChar.self).baseAddress, $0.count) }
    }
    /// Whether some input still waits for the program to take it.
    func flush() -> Bool { lt_flush(handle) }
    /// As from `waitpid`, once it has ended.
    func ending() -> Int32? { let status = lt_wait(handle); return status == -1 ? nil : status }
    /// Seconds until an unfinished picture has to be shown.
    var patience: Double? { let ms = lt_synchronizing(handle); return ms < 0 ? nil : Double(ms) / 1000 }
    /// Shows something that no program wrote.
    func feed(_ text: String) { let bytes = Array(text.utf8CString.dropLast()); lt_feed(handle, bytes, bytes.count); refresh() }

    // MARK: Settings

    func setColors(_ colors: [UInt32]) { precondition(colors.count == Int(LT_PALETTE)); lt_set_palette(handle, colors) }
    func setCursor(_ shape: lt_cursor_shape, blinks: Bool) { lt_set_cursor(handle, shape, blinks); refresh() }
    func setHistory(_ lines: Int) { lt_set_history(handle, Int32(lines)); refresh() }
    func resize(columns: Int, lines: Int, cell: (Int, Int)) {
        lt_resize(handle, Int32(columns), Int32(lines), Int32(cell.0), Int32(cell.1))
        refresh()
    }

    // MARK: Contents

    enum Changes { case none, lines([Int]), all }
    func takeChanges() -> Changes {
        var marks = [UInt8](repeating: 0, count: lines)
        switch lt_take_changes(handle, &marks, Int32(marks.count)) {
        case 0: return .none
        case 1: return .lines(marks.indices.filter { marks[$0] != 0 })
        default: return .all
        }
    }
    func setView(_ lines: ClosedRange<Int>) { lt_set_view(handle, Int32(lines.lowerBound), Int32(lines.upperBound)) }
    /// Valid until the next call.
    func line(_ line: Int) -> ArraySlice<lt_cell> {
        if cells.count < columns { cells = [lt_cell](repeating: lt_cell(), count: columns) }
        return cells[0..<Int(lt_line(handle, Int32(line), &cells, Int32(columns)))]
    }
    func combining(_ line: Int, _ column: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: 16)
        return Array(out[0..<Int(lt_combining(handle, Int32(line), Int32(column), &out, 16))])
    }
    func wraps(_ line: Int) -> Bool { lt_wraps(handle, Int32(line)) }
    /// As plain text, without the spaces at its end.
    func text(_ line: Int) -> String {
        var out = String.UnicodeScalarView(), spaces = 0
        for (i, cell) in self.line(line).enumerated() {
            guard cell.character != 0, let scalar = Unicode.Scalar(cell.character) else {
                if i == 0 || cells[i - 1].flags & UInt32(LT_WIDE) == 0 { spaces += 1 }
                continue
            }
            out.append(contentsOf: repeatElement(" ", count: spaces)); spaces = 0
            out.append(scalar)
            if cell.flags & UInt32(LT_COMBINING) != 0 { out.append(contentsOf: combining(line, i).compactMap(Unicode.Scalar.init)) }
        }
        return String(out)
    }
    func clearHistory() { lt_clear_history(handle); refresh() }

    // MARK: Selection, links and searching

    struct Place: Equatable { var line: Int, column: Int, after: Bool }
    func select(_ kind: lt_select, from p: Place) { lt_select_begin(handle, kind, Int32(p.line), Int32(p.column), p.after) }
    func select(to p: Place) { lt_select_to(handle, Int32(p.line), Int32(p.column), p.after) }
    func selectAll() { lt_select_all(handle) }
    func selectNone() { lt_select_none(handle) }
    var hasSelection: Bool { lt_has_selection(handle) }
    var selectedText: String? { lt_selected_text(handle).map { String(cString: $0) } }
    var allText: String { lt_all_text(handle).map { String(cString: $0) } ?? "" }

    struct Link: Equatable {
        var address: String, first: Place, last: Place
        func contains(line: Int, column: Int) -> Bool {
            (line, column) >= (first.line, first.column) && (line, column) <= (last.line, last.column)
        }
    }
    func link(at p: Place) -> Link? {
        var columns = [Int32](repeating: 0, count: 2), lines = columns
        guard let text = lt_link(handle, Int32(p.line), Int32(p.column), &columns, &lines) else { return nil }
        return Link(address: String(cString: text), first: Place(line: Int(lines[0]), column: Int(columns[0]), after: false),
                    last: Place(line: Int(lines[1]), column: Int(columns[1]), after: true))
    }

    func find(_ text: String) -> Bool { lt_find(handle, text, text.contains { $0.isUppercase }) }
    func findNext(up: Bool) -> Bool { lt_find_next(handle, up) }
    var found: ClosedRange<Int>? {
        var lines = [Int32](repeating: 0, count: 2)
        return lt_found(handle, &lines) ? Int(lines[0])...Int(lines[1]) : nil
    }

    enum Event { case title(String?), bell, copy(String) }
    func nextEvent() -> Event? {
        var text: UnsafePointer<CChar>?
        switch lt_next_event(handle, &text) {
        case LT_EVENT_TITLE: return .title(text.map { String(cString: $0) })
        case LT_EVENT_BELL: return .bell
        case LT_EVENT_COPY: return .copy(text.map { String(cString: $0) } ?? "")
        default: return nil
        }
    }
}
