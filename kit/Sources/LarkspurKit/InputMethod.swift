import CWayland

/// Connects the focused text view to input methods, such as Chinese or
/// Japanese, through the window server.
final class InputMethod {
    private let handle: OpaquePointer
    private weak var client: TextInputClient?
    private var surfaceEntered = false
    private var isEnabled = false
    private var commits: UInt32 = 0
    private var lastSent: State?

    private struct State: Equatable { var text: String?, caret: Int, anchor: Int, rect: Rect }
    // Events collect until `done`, and then apply together.
    private var preedit: (text: String, caretByte: Int32)?
    private var commit: String?
    private var deletion: (before: UInt32, after: UInt32)?

    init(manager: OpaquePointer, seat: OpaquePointer) {
        handle = zwp_text_input_manager_v3_get_text_input(manager, seat)
        zwp_text_input_v3_add_listener(handle, Self.listener, Unmanaged.passUnretained(self).toOpaque())
    }

    func setClient(_ new: TextInputClient?) {
        guard client !== new else { return }
        client?.setMarkedText("", caret: nil)
        client = new
        restart()
    }

    /// It is another kind of text now, or there is none any more. Also when a finger
    /// taps the text: the window server hears that it is in use anew.
    func kindChanged(_ view: TextInputClient) { if client === view { restart() } }
    private func restart() {
        guard surfaceEntered else { return }
        if isEnabled {
            zwp_text_input_v3_disable(handle)
            sendCommit()
            isEnabled = false
        }
        guard let client, client.takesText else { return }
        zwp_text_input_v3_enable(handle)
        let (hint, purpose) = client.isSecureEntry
            ? (ZWP_TEXT_INPUT_V3_CONTENT_HINT_HIDDEN_TEXT.rawValue | ZWP_TEXT_INPUT_V3_CONTENT_HINT_SENSITIVE_DATA.rawValue,
               ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PASSWORD.rawValue)
            : (ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE.rawValue, ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NORMAL.rawValue)
        zwp_text_input_v3_set_content_type(handle, hint, purpose)
        isEnabled = true
        lastSent = nil
        update()
    }

    /// Tells the input method about new text or a moved caret.
    func update() {
        guard isEnabled, let client else { return }
        let rect = client.caretRect
        let origin = client.convertToWindow(Point(rect.x, rect.y))
        let around = client.textForInputMethod
        let state = State(text: around?.text, caret: around?.caret ?? 0, anchor: around?.anchor ?? 0,
                          rect: Rect(origin.x, origin.y, rect.width, rect.height))
        guard state != lastSent else { return }
        lastSent = state
        if let around {
            // The protocol wants bytes, and messages are limited to about 4000.
            let excerpt = Self.excerpt(around.text, caret: around.caret, anchor: around.anchor, limit: 3000)
            zwp_text_input_v3_set_surrounding_text(handle, excerpt.text, Int32(excerpt.caret), Int32(excerpt.anchor))
        }
        zwp_text_input_v3_set_cursor_rectangle(handle, Int32(origin.x), Int32(origin.y), Int32(rect.width), Int32(rect.height))
        sendCommit()
    }

    static func excerpt(_ text: String, caret: Int, anchor: Int, limit: Int) -> (text: String, caret: Int, anchor: Int) {
        let at = { String.Index(utf16Offset: $0, in: text) }
        let bytes = { (i: String.Index) in text.utf8.distance(from: text.startIndex, to: i) }
        if text.utf8.count <= limit { return (text, bytes(at(caret)), bytes(at(anchor))) }
        // Too long: send whole characters around the caret.
        var (start, end) = (at(caret), at(caret))
        var size = 0
        while size < limit / 2, start > text.startIndex {
            let previous = text.index(before: start)
            size += text[previous].utf8.count
            start = previous
        }
        size = 0
        while size < limit / 2 - 64, end < text.endIndex {
            size += text[end].utf8.count
            end = text.index(after: end)
        }
        let base = bytes(start)
        return (String(text[start..<end]), bytes(at(caret)) - base, min(max(bytes(at(anchor)), base), bytes(end)) - base)
    }

    private func sendCommit() {
        zwp_text_input_v3_commit(handle)
        commits &+= 1
    }

    private func apply() {
        let (preedit, commit, deletion) = (preedit, commit, deletion)
        (self.preedit, self.commit, self.deletion) = (nil, nil, nil)
        guard isEnabled, let client else { return }
        // The protocol fixes this order: old preedit, deletion, commit, new preedit.
        if let deletion {
            client.setMarkedText("", caret: nil)
            client.deleteSurrounding(bytesBefore: Int(deletion.before), bytesAfter: Int(deletion.after))
        }
        if let commit, !commit.isEmpty { client.insertText(commit) }
        if let preedit, !preedit.text.isEmpty {
            let caret = preedit.caretByte < 0 ? nil
                : String(decoding: preedit.text.utf8.prefix(Int(preedit.caretByte)), as: UTF8.self).utf16.count
            client.setMarkedText(preedit.text, caret: caret)
        } else if commit == nil {
            client.setMarkedText("", caret: nil)
        }
        update()
    }

    private static func from(_ data: UnsafeMutableRawPointer?) -> InputMethod {
        Unmanaged.fromOpaque(data!).takeUnretainedValue()
    }
    private static let listener = Listeners.make({
        var l = zwp_text_input_v3_listener()
        l.enter = { data, _, _ in
            let me = from(data)
            me.surfaceEntered = true
            me.restart()
        }
        l.leave = { data, _, _ in
            let me = from(data)
            me.client?.setMarkedText("", caret: nil)
            if me.isEnabled { zwp_text_input_v3_disable(me.handle); me.sendCommit() }
            me.surfaceEntered = false
            me.isEnabled = false
        }
        l.preedit_string = { data, _, text, begin, _ in
            from(data).preedit = (text.map { String(cString: $0) } ?? "", begin)
        }
        l.commit_string = { data, _, text in from(data).commit = text.map { String(cString: $0) } }
        l.delete_surrounding_text = { data, _, before, after in from(data).deletion = (before, after) }
        l.done = { data, _, _ in from(data).apply() }
        return l
    }())
}
