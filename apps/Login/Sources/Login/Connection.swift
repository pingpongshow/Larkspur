import CWayland
@_spi(Shell) import LarkspurKit

/// What the window server says about the lock. It alone decides what is shown:
/// until it is told that the password was right, nothing but this program is.
final class Connection {
    private var object: OpaquePointer?
    private(set) var isLogin = false, isAwake = true, layout = ""
    /// Ask, or ask once more.
    var onAsk: () -> Void = {}
    var onChange: () -> Void = {}
    var onFinish: () -> Void = {}

    /// Returns whether this program was started by the window server for this.
    func connect() -> Bool {
        Application.shared.forEachGlobal { [unowned self] registry, name, interface in
            guard interface == "larkspur_lock_v1", object == nil else { return }
            object = OpaquePointer(wl_registry_bind(registry, name, cwl_larkspur_lock_v1(), 1))
            larkspur_lock_v1_add_listener(object, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        }
        guard object != nil else { return false }
        wl_display_roundtrip(Application.shared.display)
        return true
    }
    func unlock() {
        larkspur_lock_v1_unlock(object)
        wl_display_flush(Application.shared.display)
    }
    func nextLayout() { larkspur_lock_v1_next_layout(object) }

    private static func this(_ data: UnsafeMutableRawPointer?) -> Connection { Unmanaged<Connection>.fromOpaque(data!).takeUnretainedValue() }
    private static let listener = Listeners.make(larkspur_lock_v1_listener(
        state: { data, _, kind in
            this(data).isLogin = kind == LARKSPUR_LOCK_V1_KIND_LOGIN.rawValue
            this(data).onAsk()
        },
        layout: { data, _, name in
            this(data).layout = String(cString: name!)
            this(data).onChange()
        },
        awake: { data, _, awake in
            this(data).isAwake = awake != 0
            this(data).onChange()
        },
        finished: { data, _ in this(data).onFinish() }))
}
