import CWayland
import Foundation

/// Files that the user drags over a window, from this app or another one.
public struct Drop {
    public enum Operation: Sendable {
        case none, copy, move
        init(wayland: UInt32) {
            self = wayland == WL_DATA_DEVICE_MANAGER_DND_ACTION_MOVE.rawValue ? .move : wayland == WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY.rawValue ? .copy : .none
        }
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
    /// The files, once the other app has told them. `dropMoved` runs again then.
    public let files: [String]?
    /// What will be done: what the view wanted, or what the user chose with
    /// Option or Command. Only certain in `dropped`.
    public let operation: Operation
    /// They come from this app.
    public let isOwn: Bool
}

/// One drag from when it enters a window until it leaves or is dropped.
final class DropSession {
    private static let fileType = FileList.type
    let offer: OpaquePointer
    private let serial: UInt32
    private(set) weak var host: SurfaceHost?
    private weak var target: View?
    private var location: Point
    private var operation = Drop.Operation.none
    private let hasFiles: Bool
    private var files: [String]?
    /// What the server settled on.
    var chosen = Drop.Operation.none
    private(set) var isDropped = false
    private var isOver = false

    init(_ offer: OpaquePointer, types: Set<String>, host: SurfaceHost, at p: Point, serial: UInt32) {
        (self.offer, self.host, self.serial, location) = (offer, host, serial, p)
        hasFiles = types.contains(Self.fileType)
        move(to: p)
        if hasFiles {
            Clipboard.receive(offer, Self.fileType) { [weak self] text in
                guard let self, let text else { return }
                files = FileList.paths(text)
                if !isDropped, !isOver { move(to: location) }
            }
        }
    }

    private func drop(in view: View) -> Drop {
        Drop(location: view.convertFromWindow(location), hasFiles: hasFiles, files: files, operation: chosen, isOwn: FileDrag.isActive)
    }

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
        // Both, if the user may choose with a key; the server knows the keys.
        let both = Drop.Operation.copy.wayland | Drop.Operation.move.wayland
        wl_data_offer_set_actions(offer, wanted == .none ? 0 : view?.dropCanCopyOrMove == true ? both : wanted.wayland, wanted.wayland)
    }

    /// Other views may be under the pointer now.
    func refresh() { if !isOver, !isDropped { move(to: location) } }

    func leave() {
        isOver = true
        target?.dropExited()
        wl_data_offer_destroy(offer)
    }

    func finish() {
        isDropped = true
        guard let target, operation != .none, chosen != .none else { return leave() }
        let drop = drop(in: target), offer = offer
        Clipboard.receive(offer, Self.fileType) { text in
            target.dropExited()
            let files = text.map(FileList.paths) ?? []
            if !files.isEmpty { target.dropped(files, drop) }
            wl_data_offer_finish(offer)
            wl_data_offer_destroy(offer)
        }
    }
}
