import CAccessKit
import Foundation

extension accesskit_text_selection: @retroactive @unchecked Sendable {}

/// Tells assistive software what is in a window, through AccessKit. It costs
/// nothing until such software is running.
final class AccessibilityBridge {
    /// A window and its parts as last reported.
    struct Node: Equatable {
        enum Content: Equatable {
            case window(title: String)
            case view(Accessibility, focusable: Bool)
            case run(ArraySlice<Accessibility.Text.Character>, isRightToLeft: Bool, previous: UInt64?, next: UInt64?)
        }
        var content: Content
        var frame: Rect
        var children: [UInt64] = []
    }

    private unowned let window: BaseHost
    private let adapter: OpaquePointer
    private let id: UInt
    private var isWanted = false
    private var reported: [UInt64: Node] = [:]
    private var reportedFocus: UInt64 = 0

    init(window: BaseHost) {
        self.window = window
        id = AccessibilityMailbox.shared.register()
        // These run on another thread, so they only leave a note for ours.
        let tag = UnsafeMutableRawPointer(bitPattern: id)
        adapter = accesskit_unix_adapter_new(
            { tag in AccessibilityMailbox.shared.post(.activated, for: tag); return nil }, tag,
            { request, tag in
                AccessibilityMailbox.shared.post(.action(AccessibilityBridge.read(request!)), for: tag)
                accesskit_action_request_free(request)
            }, tag,
            { tag in AccessibilityMailbox.shared.post(.deactivated, for: tag) }, tag)
        AccessibilityMailbox.shared.deliver(to: id) { [weak self] in self?.receive($0) }
    }

    deinit {
        AccessibilityMailbox.shared.unregister(id)
        accesskit_unix_adapter_free(adapter)
    }

    func windowActivityChanged() { accesskit_unix_adapter_update_window_focus_state(adapter, window.isKey) }

    // MARK: Reporting

    /// Reports what changed since the last time.
    /// Layers are the window and any menus on it, with where they are.
    func update(_ layers: [(root: View, at: Point)], focus wanted: UInt64?) {
        guard isWanted else { return }
        var nodes: [UInt64: Node] = [:]
        let root = layers[0].root, rootID = root.accessibilityID
        nodes[rootID] = Node(content: .window(title: window.accessibilityTitle), frame: root.bounds,
                             children: layers.flatMap { Self.describe($0.root.subviews, at: $0.at, into: &nodes) })
        var focus = wanted ?? rootID
        if nodes[focus] == nil { focus = rootID }
        let changed = nodes.filter { reported[$0.key] != $0.value }
        // Nodes left out of their parent's children disappear by themselves.
        guard !changed.isEmpty || focus != reportedFocus else { return }
        let isFirst = reported.isEmpty
        reported = nodes
        reportedFocus = focus

        var make: () -> OpaquePointer? = {
            let update = accesskit_tree_update_with_capacity_and_focus(changed.count, focus)
            if isFirst {
                let info = accesskit_tree_info_new(rootID)
                accesskit_tree_info_set_toolkit_name(info, "LarkspurKit")
                accesskit_tree_update_set_tree_info(update, info)
            }
            for (id, node) in changed { accesskit_tree_update_push_node(update, id, Self.build(node, id: id)) }
            return update
        }
        withUnsafeMutablePointer(to: &make) {
            accesskit_unix_adapter_update_if_active(adapter, { data in
                data!.assumingMemoryBound(to: (() -> OpaquePointer?).self).pointee()
            }, $0)
        }
    }

    /// Views that say nothing about themselves are skipped, but not what is in them.
    static func describe(_ views: [View], at origin: Point, into nodes: inout [UInt64: Node]) -> [UInt64] {
        views.flatMap { view -> [UInt64] in
            guard !view.isAccessibilityHidden, !view.isHidden else { return [] }
            let frame = view.frame.offsetBy(origin.x, origin.y)
            var children = describe(view.subviews, at: Point(frame.x, frame.y), into: &nodes)
            guard var element = view.accessibility else { return children }
            if let label = view.accessibilityLabel { element.label = label }
            if let first = children.first, case .view(let part, _)? = nodes[first]?.content { element.setSize = part.position?.count }
            let id = view.accessibilityID
            if let text = element.text { children += runs(of: text, in: frame, owner: id, into: &nodes) }
            nodes[id] = Node(content: .view(element, focusable: view.acceptsFocus), frame: frame, children: children)
            return [id]
        }
    }

    /// AccessKit counts the characters of a piece of text in bytes, so long
    /// text is reported in several pieces on the same line.
    static let runLength = 200
    static func runID(_ owner: UInt64, _ index: Int) -> UInt64 { owner + 1 + UInt64(index) }

    /// The pieces of a text: its lines, with long ones cut up.
    struct Piece: Equatable { var line: Int, range: Range<Int>, start: Int }
    static func pieces(of text: Accessibility.Text) -> [Piece] {
        var out: [Piece] = [], start = 0
        for (i, line) in text.lines.enumerated() {
            // An empty line still has one, for the caret to be in.
            for from in stride(from: 0, to: max(1, line.characters.count), by: runLength) {
                let to = min(from + runLength, line.characters.count)
                out.append(Piece(line: i, range: from..<to, start: start))
                start += to - from
            }
        }
        return out
    }

    private static func runs(of text: Accessibility.Text, in frame: Rect, owner: UInt64, into nodes: inout [UInt64: Node]) -> [UInt64] {
        let pieces = pieces(of: text)
        return pieces.indices.map { i in
            let piece = pieces[i], line = text.lines[piece.line], part = line.characters[piece.range]
            let left = part.map(\.x).min() ?? 0, right = part.map { $0.x + $0.width }.max() ?? 0
            let follows = i > 0 && pieces[i - 1].line == piece.line
            let goesOn = i + 1 < pieces.count && pieces[i + 1].line == piece.line
            nodes[runID(owner, i)] = Node(
                content: .run(part, isRightToLeft: line.isRightToLeft, previous: follows ? runID(owner, i - 1) : nil,
                              next: goesOn ? runID(owner, i + 1) : nil),
                frame: Rect(frame.x + left, frame.y + line.y, right - left, line.height))
            return runID(owner, i)
        }
    }

    /// The piece that holds a position, and where in that piece it is. Between
    /// two pieces of a line it belongs to the first, between lines to the second.
    static func position(_ offset: Int, in pieces: [Piece], owner: UInt64) -> accesskit_text_position {
        var i = pieces.lastIndex { $0.start <= offset } ?? 0
        if i > 0, pieces[i].start == offset, pieces[i - 1].line == pieces[i].line { i -= 1 }
        return accesskit_text_position(node: runID(owner, i), character_index: offset - pieces[i].start)
    }
    private static func offset(_ p: accesskit_text_position, in pieces: [Piece], owner: UInt64) -> Int {
        guard p.node > owner, p.node - owner <= UInt64(pieces.count) else { return 0 }
        return pieces[Int(p.node - owner) - 1].start + Int(p.character_index)
    }

    private static func build(_ node: Node, id: UInt64) -> OpaquePointer? {
        let n: OpaquePointer?
        switch node.content {
        case .window(let title):
            n = accesskit_node_new(UInt8(ACCESSKIT_ROLE_WINDOW.rawValue))
            accesskit_node_set_label(n, title)
        case .view(let element, let focusable):
            n = build(element, focusable: focusable, id: id)
        case .run(let characters, let isRightToLeft, let previous, let next):
            n = accesskit_node_new(UInt8(ACCESSKIT_ROLE_TEXT_RUN.rawValue))
            accesskit_node_set_value(n, characters.map(\.string).joined())
            let count = characters.count
            accesskit_node_set_character_lengths(n, count, characters.map { UInt8(clamping: $0.string.utf8.count) })
            accesskit_node_set_character_positions(n, count, characters.map { c in
                Float(isRightToLeft ? node.frame.width - (c.x + c.width - (characters.map(\.x).min() ?? 0)) : c.x - (characters.map(\.x).min() ?? 0))
            })
            accesskit_node_set_character_widths(n, count, characters.map { Float($0.width) })
            let starts = characters.enumerated().filter { $0.element.startsWord }.map { UInt8($0.offset) }
            accesskit_node_set_word_starts(n, starts.count, starts)
            let direction = isRightToLeft ? ACCESSKIT_TEXT_DIRECTION_RIGHT_TO_LEFT : ACCESSKIT_TEXT_DIRECTION_LEFT_TO_RIGHT
            accesskit_node_set_text_direction(n, UInt8(direction.rawValue))
            if let previous { accesskit_node_set_previous_on_line(n, previous) }
            if let next { accesskit_node_set_next_on_line(n, next) }
        }
        let f = node.frame
        accesskit_node_set_bounds(n, accesskit_rect(x0: f.x, y0: f.y, x1: f.x + f.width, y1: f.y + f.height))
        accesskit_node_set_children(n, node.children.count, node.children)
        return n
    }

    private static func build(_ element: Accessibility, focusable: Bool, id: UInt64) -> OpaquePointer? {
        let role = switch element.role {
            case .group: ACCESSKIT_ROLE_GROUP
            case .label: ACCESSKIT_ROLE_LABEL
            case .heading: ACCESSKIT_ROLE_HEADING
            case .button: ACCESSKIT_ROLE_BUTTON
            case .checkBox: ACCESSKIT_ROLE_CHECK_BOX
            case .radioButton: ACCESSKIT_ROLE_RADIO_BUTTON
            case .radioGroup: ACCESSKIT_ROLE_RADIO_GROUP
            case .popUpButton: ACCESSKIT_ROLE_COMBO_BOX
            case .switchButton: ACCESSKIT_ROLE_SWITCH
            case .slider: ACCESSKIT_ROLE_SLIDER
            case .progress: ACCESSKIT_ROLE_PROGRESS_INDICATOR
            case .tab: ACCESSKIT_ROLE_TAB
            case .tabList: ACCESSKIT_ROLE_TAB_LIST
            case .splitter: ACCESSKIT_ROLE_SPLITTER
            case .toolbar: ACCESSKIT_ROLE_TOOLBAR
            case .alert: ACCESSKIT_ROLE_ALERT_DIALOG
            case .menu: ACCESSKIT_ROLE_MENU
            case .menuBar: ACCESSKIT_ROLE_MENU_BAR
            case .menuItem: element.toggle == nil ? ACCESSKIT_ROLE_MENU_ITEM : ACCESSKIT_ROLE_MENU_ITEM_CHECK_BOX
            case .list: ACCESSKIT_ROLE_LIST_BOX
            case .listItem: ACCESSKIT_ROLE_LIST_BOX_OPTION
            case .columnHeader: ACCESSKIT_ROLE_COLUMN_HEADER
            case .textArea: ACCESSKIT_ROLE_MULTILINE_TEXT_INPUT
            case .terminal: ACCESSKIT_ROLE_TERMINAL
            case .textField: ACCESSKIT_ROLE_TEXT_INPUT
            case .secureField: ACCESSKIT_ROLE_PASSWORD_INPUT
            case .image: ACCESSKIT_ROLE_IMAGE
            case .link: ACCESSKIT_ROLE_LINK
            case .scrollArea: ACCESSKIT_ROLE_SCROLL_VIEW
        }
        let n = accesskit_node_new(UInt8(role.rawValue))
        if let label = element.label { accesskit_node_set_label(n, label) }
        if let value = element.value { accesskit_node_set_value(n, value) }
        if let placeholder = element.placeholder { accesskit_node_set_placeholder(n, placeholder) }
        if let description = element.description { accesskit_node_set_description(n, description) }
        if let toggle = element.toggle {
            let state = toggle == .on ? ACCESSKIT_TOGGLED_TRUE : toggle == .off ? ACCESSKIT_TOGGLED_FALSE : ACCESSKIT_TOGGLED_MIXED
            accesskit_node_set_toggled(n, UInt8(state.rawValue))
        }
        if let isSelected = element.isSelected { accesskit_node_set_selected(n, isSelected) }
        if element.allowsMultipleSelection { accesskit_node_set_multiselectable(n) }
        if element.opensMenu { accesskit_node_set_has_popup(n, UInt8(ACCESSKIT_HAS_POPUP_MENU.rawValue)) }
        if let isExpanded = element.isExpanded { accesskit_node_set_expanded(n, isExpanded) }
        if let number = element.number {
            if let value = number.value { accesskit_node_set_numeric_value(n, value) }
            accesskit_node_set_min_numeric_value(n, number.minimum)
            accesskit_node_set_max_numeric_value(n, number.maximum)
            if number.step > 0 { accesskit_node_set_numeric_value_step(n, number.step) }
        }
        if let position = element.position {
            accesskit_node_set_position_in_set(n, position.index)
        }
        if let size = element.setSize { accesskit_node_set_size_of_set(n, size) }
        if let shortcut = element.shortcut { accesskit_node_set_keyboard_shortcut(n, shortcut) }
        if element.isAnnounced { accesskit_node_set_live(n, UInt8(ACCESSKIT_LIVE_ASSERTIVE.rawValue)) }
        if let sort = element.sort {
            accesskit_node_set_sort_direction(n, UInt8((sort == .ascending ? ACCESSKIT_SORT_DIRECTION_ASCENDING : ACCESSKIT_SORT_DIRECTION_DESCENDING).rawValue))
        }
        func allow<A: RawRepresentable>(_ action: A) where A.RawValue == UInt32 {
            accesskit_node_add_action(n, UInt8(action.rawValue))
        }
        guard element.isEnabled else { accesskit_node_set_disabled(n); return n }
        if focusable { allow(ACCESSKIT_ACTION_FOCUS) }
        if element.actions.contains(.press) { allow(ACCESSKIT_ACTION_CLICK) }
        if element.actions.contains(.adjust) {
            allow(ACCESSKIT_ACTION_INCREMENT)
            allow(ACCESSKIT_ACTION_DECREMENT)
            allow(ACCESSKIT_ACTION_SET_VALUE)
        }
        allow(ACCESSKIT_ACTION_SCROLL_INTO_VIEW)
        if let s = element.scroll {
            // That it clips is not told: AccessKit would leave out what is out of sight, but
            // only notices that something comes into sight if that moves itself, not if
            // the area around it grows.
            accesskit_node_set_scroll_x(n, s.x); accesskit_node_set_scroll_x_min(n, 0); accesskit_node_set_scroll_x_max(n, s.maxX)
            accesskit_node_set_scroll_y(n, s.y); accesskit_node_set_scroll_y_min(n, 0); accesskit_node_set_scroll_y_max(n, s.maxY)
            if s.y > 0 { allow(ACCESSKIT_ACTION_SCROLL_UP) }
            if s.y < s.maxY { allow(ACCESSKIT_ACTION_SCROLL_DOWN) }
            if s.x > 0 { allow(ACCESSKIT_ACTION_SCROLL_LEFT) }
            if s.x < s.maxX { allow(ACCESSKIT_ACTION_SCROLL_RIGHT) }
        }
        if let text = element.text {
            let pieces = pieces(of: text)
            accesskit_node_set_text_selection(n, accesskit_text_selection(
                anchor: position(text.anchor, in: pieces, owner: id), focus: position(text.caret, in: pieces, owner: id)))
            allow(ACCESSKIT_ACTION_SET_TEXT_SELECTION)
            allow(ACCESSKIT_ACTION_REPLACE_SELECTED_TEXT)
            allow(ACCESSKIT_ACTION_SET_VALUE)
        }
        return n
    }

    // MARK: Requests

    struct Request: Sendable {
        enum Kind: Sendable {
            case press, focus, blur, adjust(up: Bool), setNumber(Double), scroll(AccessibilityScroll), show, other
            case edit(AccessibilityTextEdit)
            case select(accesskit_text_selection)
        }
        var target: UInt64
        var kind: Kind
    }

    private static func read(_ request: UnsafeMutablePointer<accesskit_action_request>) -> Request {
        let r = request.pointee
        let data = r.data.has_value ? r.data.value : nil
        let string = data.flatMap { $0.tag == ACCESSKIT_ACTION_DATA_VALUE ? $0.value.map { String(cString: $0) } : nil }
        let kind: Request.Kind
        switch UInt32(r.action) {
        case UInt32(ACCESSKIT_ACTION_CLICK.rawValue): kind = .press
        case UInt32(ACCESSKIT_ACTION_FOCUS.rawValue): kind = .focus
        case UInt32(ACCESSKIT_ACTION_BLUR.rawValue): kind = .blur
        case UInt32(ACCESSKIT_ACTION_INCREMENT.rawValue): kind = .adjust(up: true)
        case UInt32(ACCESSKIT_ACTION_DECREMENT.rawValue): kind = .adjust(up: false)
        case UInt32(ACCESSKIT_ACTION_SCROLL_UP.rawValue): kind = .scroll(.up)
        case UInt32(ACCESSKIT_ACTION_SCROLL_DOWN.rawValue): kind = .scroll(.down)
        case UInt32(ACCESSKIT_ACTION_SCROLL_LEFT.rawValue): kind = .scroll(.left)
        case UInt32(ACCESSKIT_ACTION_SCROLL_RIGHT.rawValue): kind = .scroll(.right)
        case UInt32(ACCESSKIT_ACTION_SCROLL_INTO_VIEW.rawValue): kind = .show
        case UInt32(ACCESSKIT_ACTION_REPLACE_SELECTED_TEXT.rawValue): kind = string.map { .edit(.replaceSelection($0)) } ?? .other
        case UInt32(ACCESSKIT_ACTION_SET_VALUE.rawValue) where data?.tag == ACCESSKIT_ACTION_DATA_NUMERIC_VALUE:
            kind = .setNumber(data!.numeric_value)
        case UInt32(ACCESSKIT_ACTION_SET_VALUE.rawValue): kind = string.map { .edit(.setValue($0)) } ?? .other
        case UInt32(ACCESSKIT_ACTION_SET_TEXT_SELECTION.rawValue):
            if let data, data.tag == ACCESSKIT_ACTION_DATA_SET_TEXT_SELECTION {
                kind = .select(data.set_text_selection)
            } else { kind = .other }
        default: kind = .other
        }
        return Request(target: r.target_node, kind: kind)
    }

    private func receive(_ message: AccessibilityMailbox.Message) {
        switch message {
        case .activated:
            isWanted = true
            reported.removeAll()
            window.accessibilityNeedsUpdate()
            windowActivityChanged()
        case .deactivated:
            isWanted = false
            reported.removeAll()
        case .action(var request):
            guard case .view(let element, _)? = reported[request.target]?.content else { return }
            if case .select(let s) = request.kind, let text = element.text {
                let pieces = Self.pieces(of: text)
                request.kind = .edit(.select(anchor: Self.offset(s.anchor, in: pieces, owner: request.target),
                                             caret: Self.offset(s.focus, in: pieces, owner: request.target)))
            }
            window.perform(request)
        }
    }
}

/// Carries notes from AccessKit's thread to ours.
final class AccessibilityMailbox: @unchecked Sendable {
    enum Message: Sendable { case activated, deactivated, action(AccessibilityBridge.Request) }
    /// Never freed, as a late note may still arrive.
    static let shared = AccessibilityMailbox()

    private let lock = NSLock()
    private var waiting: [(UInt, Message)] = []
    /// A pipe: writing to one end wakes the main loop waiting on the other.
    private let bell: (read: Int32, write: Int32) = {
        var ends: [Int32] = [-1, -1]
        precondition(pipe(&ends) == 0, "could not create a pipe")
        for end in ends {
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
            _ = fcntl(end, F_SETFL, O_NONBLOCK)
        }
        return (ends[0], ends[1])
    }()
    // Used on the main thread only.
    private var last: UInt = 0
    private var receivers: [UInt: (Message) -> Void] = [:]

    func register() -> UInt { last += 1; return last }
    func deliver(to id: UInt, _ receiver: @escaping (Message) -> Void) {
        receivers[id] = receiver
        Application.shared.loop.whenReadable(bell.read) { [unowned self] in empty() }
    }
    func unregister(_ id: UInt) { receivers[id] = nil }

    func post(_ message: Message, for tag: UnsafeMutableRawPointer?) {
        lock.withLock { waiting.append((UInt(bitPattern: tag), message)) }
        var byte: UInt8 = 1
        _ = write(bell.write, &byte, 1) // When it is full, the loop is already due to wake.
    }

    private func empty() {
        var bytes = [UInt8](repeating: 0, count: 256)
        _ = read(bell.read, &bytes, bytes.count)
        let messages = lock.withLock { defer { waiting.removeAll() }; return waiting }
        for (id, message) in messages { receivers[id]?(message) }
    }
}
