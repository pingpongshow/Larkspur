import CWayland
import Foundation

/// The screens and how they are used, for the app with the settings.
@_spi(Shell) public final class Displays {
    public struct Mode: Hashable {
        public var width: Int, height: Int
        /// In thousandths of a hertz.
        public var refresh: Int
        public var isPreferred = false, isCurrent = false
    }
    public struct Display: Equatable {
        /// The same whenever this monitor is plugged in.
        public var identity: String, name: String, title: String, isInternal: Bool
        public var modes: [Mode] = [], scale = 1.0, naturalScale = 1.0
        /// In points, as the screens lie beside each other.
        public var frame = Rect(0, 0, 0, 0), isMain = false
        /// Clockwise: 0, 90, 180 or 270.
        public var rotation = 0
        /// The identity of the one that it shows the same as, or empty.
        public var mirrors = ""
        /// Its colours can be made warmer at night.
        public var canWarm = false
        public var mode: Mode? { modes.first(where: \.isCurrent) }
    }
    /// What the user wants. Nothing means as the screen itself suggests.
    public struct Choice: Codable, Equatable {
        public var mode: [Int]?, scale: Double?, position: [Int]?, main: Bool?
        /// Clockwise, in degrees; nothing for none.
        public var rotation: Int?
        /// The identity of the display that this one shows the same as.
        public var mirror: String?
        public init() {}
    }

    public private(set) var all: [Display] = []
    /// How long until a change that nobody has confirmed is taken back, or 0.
    public private(set) var trial = 0
    /// The colours are warmer now.
    public private(set) var isNightLightOn = false
    public var onChange: () -> Void = {}
    private var object: OpaquePointer?, next: [Display] = [], nextNight = false

    public init() {}
    public func connect() {
        Application.shared.forEachGlobal { [unowned self] registry, name, interface in
            guard interface == "larkspur_displays_v1", object == nil else { return }
            object = OpaquePointer(wl_registry_bind(registry, name, cwl_larkspur_displays_v1(), 2))
            larkspur_displays_v1_add_listener(object, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        }
    }

    /// With `trial`, everything goes back by itself unless `keep` follows.
    public func set(_ choices: [String: Choice], trial: Bool) {
        guard let object, let json = try? JSONEncoder().encode(choices) else { return }
        larkspur_displays_v1_set(object, String(decoding: json, as: UTF8.self), trial ? 1 : 0)
    }
    public func keep() { if let object { larkspur_displays_v1_keep(object) } }
    public func revert() { if let object { larkspur_displays_v1_revert(object) } }

    private static func from(_ data: UnsafeMutableRawPointer?) -> Displays { Unmanaged.fromOpaque(data!).takeUnretainedValue() }
    private static func text(_ p: UnsafePointer<CChar>?) -> String { p.map { String(cString: $0) } ?? "" }
    private static let listener = Listeners.make(larkspur_displays_v1_listener(
        display: { data, _, identity, name, title, isInternal in
            from(data).next.append(Display(identity: text(identity), name: text(name), title: text(title), isInternal: isInternal != 0))
        },
        mode: { data, _, width, height, refresh, preferred, current in
            let me = from(data)
            guard !me.next.isEmpty else { return }
            me.next[me.next.count - 1].modes.append(Mode(width: Int(width), height: Int(height), refresh: Int(refresh), isPreferred: preferred != 0, isCurrent: current != 0))
        },
        scale: { data, _, scale, natural in
            let me = from(data)
            guard !me.next.isEmpty else { return }
            (me.next[me.next.count - 1].scale, me.next[me.next.count - 1].naturalScale) = (wl_fixed_to_double(scale), wl_fixed_to_double(natural))
        },
        place: { data, _, x, y, width, height, main in
            let me = from(data)
            guard !me.next.isEmpty else { return }
            (me.next[me.next.count - 1].frame, me.next[me.next.count - 1].isMain) = (Rect(Double(x), Double(y), Double(width), Double(height)), main != 0)
        },
        done: { data, _ in
            let me = from(data)
            (me.all, me.next, me.isNightLightOn) = (me.next, [], me.nextNight)
            me.onChange()
        },
        trial: { data, _, seconds in
            from(data).trial = Int(seconds)
            from(data).onChange()
        },
        options: { data, _, rotation, mirrors, warms in
            let me = from(data)
            guard !me.next.isEmpty else { return }
            (me.next[me.next.count - 1].rotation, me.next[me.next.count - 1].mirrors, me.next[me.next.count - 1].canWarm) = (Int(rotation), text(mirrors), warms != 0)
        },
        night_light: { data, _, on in from(data).nextNight = on != 0 }))
}
