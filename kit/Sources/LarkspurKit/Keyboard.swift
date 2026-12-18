import CWayland
import CXkb
import Foundation

/// Turns hardware keys into text using the layout the window server provides.
final class Keyboard {
    private let context = xkb_context_new(XKB_CONTEXT_NO_FLAGS)!
    private var keymap: OpaquePointer?
    private var state: OpaquePointer?
    private var compose: OpaquePointer?
    private(set) var modifiers: Modifiers = []
    private(set) var isCapsLocked = false
    var repeatRate = 30.0, repeatDelay = 0.4
    private var repeatTimer: EventLoop.Timer?
    private var repeatingKey: UInt32?

    init() {
        let locale = ["LC_ALL", "LC_CTYPE", "LANG"].lazy
            .compactMap { ProcessInfo.processInfo.environment[$0] }.first { !$0.isEmpty } ?? "C.UTF-8"
        // Dead keys and the Compose key follow the user's language.
        if let table = xkb_compose_table_new_from_locale(context, locale, XKB_COMPOSE_COMPILE_NO_FLAGS)
            ?? xkb_compose_table_new_from_locale(context, "en_US.UTF-8", XKB_COMPOSE_COMPILE_NO_FLAGS) {
            compose = xkb_compose_state_new(table, XKB_COMPOSE_STATE_NO_FLAGS)
            xkb_compose_table_unref(table)
        }
    }

    deinit {
        xkb_compose_state_unref(compose)
        xkb_state_unref(state)
        xkb_keymap_unref(keymap)
        xkb_context_unref(context)
    }

    func setKeymap(fd: Int32, size: Int) {
        defer { close(fd) }
        guard size > 0, let map = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), map != MAP_FAILED else { return }
        defer { munmap(map, size) }
        // The text ends in a NUL, but do not rely on the sender for that.
        let length = strnlen(map.assumingMemoryBound(to: CChar.self), size)
        guard let new = xkb_keymap_new_from_buffer(context, map.assumingMemoryBound(to: CChar.self), length,
                                                   XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS) else { return }
        xkb_state_unref(state)
        xkb_keymap_unref(keymap)
        keymap = new
        state = xkb_state_new(new)
    }

    /// What a key types in one of the layouts, plain or with Shift. The key is numbered
    /// as the kernel numbers keys. Nil for keys that type nothing.
    func label(of code: UInt32, layout: Int, shifted: Bool) -> String? {
        guard let keymap else { return nil }
        let key = code + 8
        let layouts = xkb_keymap_num_layouts_for_key(keymap, key)
        guard layouts > 0 else { return nil }
        let index = UInt32(max(0, layout)) < layouts ? UInt32(layout) : 0
        let level: UInt32 = shifted && xkb_keymap_num_levels_for_key(keymap, key, index) > 1 ? 1 : 0
        var symbols: UnsafePointer<xkb_keysym_t>?
        guard xkb_keymap_key_get_syms_by_level(keymap, key, index, level, &symbols) > 0, let symbol = symbols?.pointee else { return nil }
        // Accents that wait for the next letter show as themselves.
        let dead: [UInt32: String] = [0xfe50: "`", 0xfe51: "´", 0xfe52: "^", 0xfe53: "~", 0xfe57: "¨", 0xfe58: "°", 0xfe5b: "¸"]
        if let accent = dead[symbol] { return accent }
        var buffer = [CChar](repeating: 0, count: 16)
        guard xkb_keysym_to_utf8(symbol, &buffer, 16) > 1, buffer[0] >= 32 || buffer[0] < 0 else { return nil }
        return String(cString: buffer)
    }

    func updateModifiers(depressed: UInt32, latched: UInt32, locked: UInt32, group: UInt32) {
        guard let state else { return }
        xkb_state_update_mask(state, depressed, latched, locked, 0, 0, group)
        let active = { xkb_state_mod_name_is_active(state, $0, XKB_STATE_MODS_EFFECTIVE) > 0 }
        modifiers = []
        if active("Shift") { modifiers.insert(.shift) }
        if active("Control") { modifiers.insert(.control) }
        if active("Mod1") { modifiers.insert(.option) }
        if active("Mod4") { modifiers.insert(.command) }
        isCapsLocked = active("Lock")
    }

    /// `code` is the kernel's key number.
    func key(_ code: UInt32, pressed: Bool, loop: EventLoop, released: (KeyEvent) -> Void, deliver: @escaping (KeyEvent) -> Void) {
        let key = code + 8
        guard pressed else {
            if repeatingKey == key { stopRepeating() }
            if let event = event(for: key, isRepeat: true) { released(event) }
            return
        }
        guard let keymap, let event = event(for: key, isRepeat: false) else { return }
        stopRepeating()
        if xkb_keymap_key_repeats(keymap, key) != 0, repeatRate > 0 {
            repeatingKey = key
            repeatTimer = loop.schedule(after: repeatDelay, every: 1 / repeatRate) { [weak self] in
                if let event = self?.event(for: key, isRepeat: true) { deliver(event) }
            }
        }
        deliver(event)
    }

    /// A key typed while no window of the app has the keyboard.
    func event(for code: UInt32, modifiers: UInt32, layout: UInt32) -> KeyEvent? {
        updateModifiers(depressed: modifiers, latched: 0, locked: 0, group: layout)
        defer { updateModifiers(depressed: 0, latched: 0, locked: 0, group: layout) }
        return event(for: code + 8, isRepeat: false)
    }

    func stopRepeating() {
        repeatTimer?.cancel()
        repeatTimer = nil
        repeatingKey = nil
    }

    func focusLost() {
        stopRepeating()
        modifiers = []
        if let compose { xkb_compose_state_reset(compose) }
    }

    private func event(for key: UInt32, isRepeat: Bool) -> KeyEvent? {
        guard let state else { return nil }
        let symbol = xkb_state_key_get_one_sym(state, key)
        var characters = string { xkb_state_key_get_utf8(state, key, $0, $1) }
        if let compose, !isRepeat, xkb_compose_state_feed(compose, symbol) == XKB_COMPOSE_FEED_ACCEPTED {
            switch xkb_compose_state_get_status(compose) {
            case XKB_COMPOSE_COMPOSING: characters = ""
            case XKB_COMPOSE_COMPOSED:
                characters = string { xkb_compose_state_get_utf8(compose, $0, $1) }
                xkb_compose_state_reset(compose)
            case XKB_COMPOSE_CANCELLED:
                characters = ""
                xkb_compose_state_reset(compose)
            default: break
            }
        }
        // Control keys produce ASCII control codes, which are never text.
        if characters.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) { characters = "" }
        return KeyEvent(key: name(symbol, key), modifiers: modifiers, characters: characters, isRepeat: isRepeat, code: key, symbol: symbol)
    }

    private func string(_ read: (UnsafeMutablePointer<CChar>?, Int) -> Int32) -> String {
        let length = Int(read(nil, 0))
        guard length > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: length + 1)
        _ = read(&buffer, buffer.count)
        return String(cString: buffer)
    }

    private func name(_ symbol: UInt32, _ key: UInt32) -> Key {
        switch Int32(bitPattern: symbol) {
        case XKB_KEY_Left, XKB_KEY_KP_Left: return .left
        case XKB_KEY_Right, XKB_KEY_KP_Right: return .right
        case XKB_KEY_Up, XKB_KEY_KP_Up: return .up
        case XKB_KEY_Down, XKB_KEY_KP_Down: return .down
        case XKB_KEY_Home, XKB_KEY_KP_Home: return .home
        case XKB_KEY_End, XKB_KEY_KP_End: return .end
        case XKB_KEY_Page_Up, XKB_KEY_KP_Page_Up: return .pageUp
        case XKB_KEY_Page_Down, XKB_KEY_KP_Page_Down: return .pageDown
        case XKB_KEY_Return, XKB_KEY_KP_Enter: return .returnKey
        case XKB_KEY_Tab, XKB_KEY_ISO_Left_Tab: return .tab
        case XKB_KEY_Escape: return .escape
        case XKB_KEY_space: return .space
        case XKB_KEY_BackSpace: return .deleteBackward
        case XKB_KEY_Delete, XKB_KEY_KP_Delete: return .deleteForward
        case XKB_KEY_F1...XKB_KEY_F12: return .function(Int(symbol) - Int(XKB_KEY_F1) + 1)
        default: break
        }
        guard let keymap, let state else { return .other }
        // Prefer the active layout; for Cyrillic, Greek and others use the
        // first layout that has a Latin letter on this key.
        let active = xkb_state_key_get_layout(state, key)
        let layouts = [active] + (0..<xkb_keymap_num_layouts_for_key(keymap, key)).filter { $0 != active }
        for layout in layouts {
            var symbols: UnsafePointer<xkb_keysym_t>?
            guard xkb_keymap_key_get_syms_by_level(keymap, key, layout, 0, &symbols) == 1, let symbols else { continue }
            let value = xkb_keysym_to_utf32(symbols[0])
            if value > 32, value < 127, let scalar = Unicode.Scalar(value) {
                return .character(Character(scalar))
            }
        }
        // No Latin letters in any layout, as with Russian alone: go by the
        // key's place on a US keyboard, so that Cmd-C still works.
        for (first, row) in [(16, "qwertyuiop[]"), (30, "asdfghjkl;'`"), (43, "\\zxcvbnm,./")] {
            let i = Int(key) - 8 - first
            if i >= 0, i < row.count { return .character(Array(row)[i]) }
        }
        return .other
    }
}
