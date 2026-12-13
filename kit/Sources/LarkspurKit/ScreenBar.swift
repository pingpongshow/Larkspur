import CWayland

/// A monitor.
public final class Screen {
    let output: OpaquePointer
    let global: UInt32
    /// The name of its socket, such as HDMI-A-1. Empty until it is known.
    public private(set) var name = ""

    init(_ output: OpaquePointer, global: UInt32) {
        (self.output, self.global) = (output, global)
        wl_output_add_listener(output, Self.listener, Unmanaged.passUnretained(self).toOpaque())
    }
    func release() { wl_output_release(output) }

    private static let listener = Listeners.make(wl_output_listener(
        geometry: { _, _, _, _, _, _, _, _, _, _ in }, mode: { _, _, _, _, _, _ in }, done: { _, _ in }, scale: { _, _, _ in },
        name: { data, _, name in
            Unmanaged<Screen>.fromOpaque(data!).takeUnretainedValue().name = String(cString: name!)
        },
        description: { _, _, _ in }))
}

/// A bar along the top of a screen that windows leave free. Only the shell may
/// have one.
@_spi(Shell) public final class ScreenBar: BaseHost {
    /// Holds the views; it fills the bar.
    public let content: View
    public let screen: Screen
    private let title: String
    private var layer: OpaquePointer!

    override var cornerRadius: Double { 0 }
    override var accessibilityTitle: String { title }

    public init?(_ title: String, on screen: Screen, height: Double, content: View) {
        guard let shell = Application.shared.layerShell else { return nil }
        (self.title, self.screen, self.content) = (title, screen, content)
        super.init(size: Size(1, height), isXdg: false)
        layer = zwlr_layer_shell_v1_get_layer_surface(shell, surface, screen.output, ZWLR_LAYER_SHELL_V1_LAYER_TOP.rawValue, title)
        zwlr_layer_surface_v1_add_listener(layer, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        zwlr_layer_surface_v1_set_size(layer, 0, UInt32(height))
        zwlr_layer_surface_v1_set_anchor(layer, ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP.rawValue | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT.rawValue
            | ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT.rawValue)
        zwlr_layer_surface_v1_set_exclusive_zone(layer, Int32(height))
        root.addSubview(content)
        wl_surface_commit(surface)
        startAccessibility()
    }

    public func close() {
        guard !isClosed else { return }
        MenuSession.current?.close(ifOn: self)
        stopAccessibility()
        destroy { zwlr_layer_surface_v1_destroy(layer) }
    }

    /// A menu without a window above it has to be told where it belongs.
    func adopt(_ popup: OpaquePointer) { zwlr_layer_surface_v1_get_popup(layer, popup) }

    override func placeViews() { content.frame = Rect(size: size) }

    private static let listener = Listeners.make(zwlr_layer_surface_v1_listener(
        configure: { data, layer, serial, width, height in
            let bar = Unmanaged<ScreenBar>.fromOpaque(data!).takeUnretainedValue()
            zwlr_layer_surface_v1_ack_configure(layer, serial)
            if width > 0, height > 0 { bar.pendingSize = Size(Double(width), Double(height)) }
            bar.configured()
        },
        closed: { data, _ in Unmanaged<ScreenBar>.fromOpaque(data!).takeUnretainedValue().close() }))
}
