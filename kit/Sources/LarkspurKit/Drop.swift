import CWayland
import Foundation

/// Files that the user drags over a window, from this app or another one.
public struct Drop {
    public enum Operation: Sendable {
        case none, copy, move
        var wayland: UInt32 {
            switch self {
            case .none: 0
            case .copy: WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY.rawValue
            case .move: WL_DATA_DEVICE_MANAGER_DND_ACTION_MOVE.rawValue
            }
        }
    }
    /// In the view's coordinates.
    public var location: Point
    public let hasFiles: Bool
}

/// One drag from when it enters a window until it leaves or is dropped.
final class DropSession {
    private static let fileType = "text/uri-list"
    private let offer: OpaquePointer, serial: UInt32
    private weak var host: SurfaceHost?
    private weak var target: View?
    private var location: Point
    private var operation = Drop.Operation.none
    private let hasFiles: Bool
    private(set) var isDropped = false

    init(_ offer: OpaquePointer, types: Set<String>, host: SurfaceHost, at p: Point, serial: UInt32) {
        (self.offer, self.host, self.serial, location) = (offer, host, serial, p)
        hasFiles = types.contains(Self.fileType)
        move(to: p)
    }

    private func drop(in view: View) -> Drop { Drop(location: view.convertFromWindow(location), hasFiles: hasFiles) }

    func move(to p: Point) {
        location = p
        var view = host?.root.deepestView(at: p), wanted = Drop.Operation.none
        while let v = view {
            wanted = v.dropMoved(drop(in: v))
            if wanted != .none { break }
            view = v.superview
        }
        if target !== view { target?.dropExited() }
        target = view
        operation = wanted
        wl_data_offer_accept(offer, serial, wanted == .none ? nil : Self.fileType)
        let both = Drop.Operation.copy.wayland | Drop.Operation.move.wayland
        wl_data_offer_set_actions(offer, wanted == .none ? 0 : both, wanted.wayland)
    }

    func leave() {
        target?.dropExited()
        wl_data_offer_destroy(offer)
    }

    func finish() {
        isDropped = true
        guard let target, operation != .none else { return leave() }
        let drop = drop(in: target), offer = offer
        Clipboard.receive(offer, Self.fileType) { text in
            target.dropExited()
            let files = text.map(Self.paths) ?? []
            if !files.isEmpty { target.dropped(files, drop) }
            wl_data_offer_finish(offer)
            wl_data_offer_destroy(offer)
        }
    }

    /// The local files in a list of addresses.
    static func paths(_ list: String) -> [String] {
        list.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#"), let url = URL(string: line.trimmingCharacters(in: .whitespaces)), url.isFileURL else { return nil }
            return url.path
        }
    }
}
