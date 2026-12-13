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
