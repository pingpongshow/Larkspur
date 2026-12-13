import CAudio
import Foundation
@_spi(Shell) import LarkspurKit

/// The speakers and microphones of the computer.
public final class Audio {
    public static let shared = Audio()

    public struct Device: Equatable {
        public enum Kind: String { case speaker, headphones, display, usb, microphone }
        public var name: String, title: String, kind: Kind
        /// From 0 to 1. Some can be turned up further, but we do not.
        public var volume: Double, isMuted: Bool, isDefault: Bool
        fileprivate var index: UInt32, isInput: Bool
        /// What is heard.
        public var loudness: Double { isMuted ? 0 : volume }
    }
    public private(set) var outputs: [Device] = [], inputs: [Device] = []
    /// An app listens to a microphone.
    public private(set) var isRecording = false
    public var output: Device? { outputs.first(where: \.isDefault) ?? outputs.first }
    public var input: Device? { inputs.first(where: \.isDefault) ?? inputs.first }
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }

    private init() {
        let fd = ca_start()
        guard fd >= 0 else { return }
        Application.shared.loop.whenReadable(fd) { [unowned self] in
            ca_seen()
            update()
        }
    }

    private func update() {
        let old = (outputs, inputs, isRecording)
        (outputs, inputs, isRecording) = (Self.read(false), Self.read(true), ca_is_recording())
        if old != (outputs, inputs, isRecording) { observers.tell() }
    }
    private static func read(_ isInput: Bool) -> [Device] {
        var list = [ca_device](repeating: ca_device(), count: 32)
        let count = Int(ca_devices(isInput, &list, 32))
        func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        return list.prefix(count).map {
            Device(name: text($0.name), title: text($0.title), kind: .init(rawValue: text($0.kind)) ?? .speaker, volume: min(1, $0.volume),
                   isMuted: $0.muted, isDefault: $0.is_default, index: $0.index, isInput: isInput)
        }
    }

    /// Moving a slider also ends silence.
    public func setVolume(_ volume: Double, of device: Device) {
        let volume = min(1, max(0, volume))
        ca_set_volume(device.isInput, device.index, volume)
        if device.isMuted != (volume == 0) { ca_set_muted(device.isInput, device.index, volume == 0) }
        update()
    }
    public func setMuted(_ muted: Bool, of device: Device) {
        ca_set_muted(device.isInput, device.index, muted)
        update()
    }
    public func use(_ device: Device) { ca_set_default(device.isInput, device.name) }
}
