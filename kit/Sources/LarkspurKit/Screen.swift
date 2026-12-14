import CWayland

/// A monitor.
public final class Screen {
    @_spi(Shell) public let output: OpaquePointer
    let global: UInt32
    /// The name of its socket, such as HDMI-A-1. Empty until it is known.
    public private(set) var name = ""
    /// How many pixels it has across and down.
    public private(set) var pixels = Size(0, 0)
    /// How many pictures it shows in a second.
    public private(set) var rate = 60.0

    init(_ output: OpaquePointer, global: UInt32) {
        (self.output, self.global) = (output, global)
        wl_output_add_listener(output, Self.listener, Unmanaged.passUnretained(self).toOpaque())
    }
    func release() { wl_output_release(output) }

    private static let listener = Listeners.make(wl_output_listener(
        geometry: { _, _, _, _, _, _, _, _, _, _ in },
        mode: { data, _, flags, width, height, rate in
            guard flags & WL_OUTPUT_MODE_CURRENT.rawValue != 0 else { return }
            let screen = Unmanaged<Screen>.fromOpaque(data!).takeUnretainedValue()
            screen.pixels = Size(Double(width), Double(height))
            if rate > 0 { screen.rate = Double(rate) / 1000 }
        }, done: { _, _ in }, scale: { _, _, _ in },
        name: { data, _, name in
            Unmanaged<Screen>.fromOpaque(data!).takeUnretainedValue().name = String(cString: name!)
        },
        description: { _, _, _ in }))
}
