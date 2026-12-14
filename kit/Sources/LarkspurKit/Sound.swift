import Foundation

/// What the user chose for sounds.
@_spi(Shell) public struct SoundSettings: Codable, Equatable, Sendable {
    /// One of the theme's alerts.
    public var alert = "Petal"
    /// Of alerts, from 0 to 1, on top of the computer's own volume.
    public var alertVolume = 0.75
    /// Sounds for what happens, such as emptying the trash.
    public var effects = true
    public var startup = true

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.alert, &alert); read(.alertVolume, &alertVolume); read(.effects, &effects); read(.startup, &startup)
        alertVolume = alertVolume.isFinite ? min(max(alertVolume, 0), 1) : 0.75
    }

    /// The names of all alerts, with their files.
    public static var alerts: [(name: String, file: String)] {
        let shared = ProcessInfo.processInfo.environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        for folder in shared.split(separator: ":").map({ "\($0)/sounds/Larkspur/alerts" }) {
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".oga") }.sorted()
            if !files.isEmpty { return files.map { (String($0.dropLast(4)), "\(folder)/\($0)") } }
        }
        return []
    }
}

/// Short sounds for what happens. None of this ever waits.
public struct Sound: Sendable {
    let event: String
    /// `event` is a name of the freedesktop sound naming specification, of which
    /// the desktop's sound theme has most.
    public init(_ event: String) { self.event = event }

    public static let complete = Sound("complete"), message = Sound("message"), messageSent = Sound("message-sent-email")
    public static let moveToTrash = Sound("file-trash"), emptyTrash = Sound("trash-empty"), remove = Sound("item-deleted")
    public static let screenshot = Sound("screen-capture"), volume = Sound("audio-volume-change"), startup = Sound("desktop-login")

    /// Plays it, unless the user wants no such sounds.
    public func play() { SoundPlayer.shared.play { $0.effects ? (["event.id": self.event], 1) : nil } }

    /// The sound that the user chose for “this cannot be done” and “look here”.
    public static func alert() {
        SoundPlayer.shared.play(isAlert: true) { settings in
            guard settings.alertVolume > 0 else { return nil }
            let file = SoundSettings.alerts.first { $0.name == settings.alert }?.file
            // With both, the name would win, and that is always the theme's own.
            return (file.map { ["media.filename": $0] } ?? ["event.id": "bell"], settings.alertVolume)
        }
    }
    /// For choosing an alert.
    @_spi(Shell) public static func preview(_ file: String, volume: Double) {
        SoundPlayer.shared.play(isAlert: true, isPreview: true) { _ in (["media.filename": file], volume) }
    }
    /// For alarms: plays until `stopRinging`, whatever the user chose for effects.
    /// `alert` is the name of one of the alerts, else it is the theme's alarm.
    @_spi(Shell) public static func ring(_ alert: String = "") {
        SoundPlayer.shared.play(isRinging: true) { _ in
            let file = SoundSettings.alerts.first { $0.name == alert }?.file
            return (file.map { ["media.filename": $0] } ?? ["event.id": "alarm-clock-elapsed"], 1)
        }
    }
    @_spi(Shell) public static func stopRinging() { SoundPlayer.shared.stopRinging() }
    /// Plays it whatever the user chose for effects.
    @_spi(Shell) public func playAlways() { SoundPlayer.shared.play { _ in (["event.id": self.event], 1) } }
}

/// Plays with libcanberra, as all Linux desktops do. It is loaded when there is
/// something to play; without it, all is silent.
private final class SoundPlayer: @unchecked Sendable { // Only its queue touches what changes.
    static let shared = SoundPlayer()
    private let queue = DispatchQueue(label: "sound", qos: .userInitiated)
    private var library: Library??
    private var settings = SoundSettings(), read: Date?
    private var lastAlert: DispatchTime?
    private static let alertID: UInt32 = 1, ringID: UInt32 = 2
    /// Wrong values, no such sound, and sounds that are off: trying again changes nothing.
    private static let final: Set<Int32> = [-2, -9, -16]

    private struct Library {
        typealias Play = @convention(c) (OpaquePointer, UInt32, OpaquePointer, UnsafeRawPointer?, UnsafeRawPointer?) -> Int32
        let context: OpaquePointer, play: Play
        let end: @convention(c) (OpaquePointer) -> Int32
        let cancel: @convention(c) (OpaquePointer, UInt32) -> Int32
        let create: @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32
        let destroy: @convention(c) (OpaquePointer) -> Int32
        let set: @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32

        init?() {
            guard let handle = dlopen("libcanberra.so.0", RTLD_NOW | RTLD_LOCAL) else { return nil }
            func find<T>(_ name: String, _: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: T.self) } }
            guard let begin = find("ca_context_create", (@convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32).self),
                  let end = find("ca_context_destroy", (@convention(c) (OpaquePointer) -> Int32).self),
                  let change = find("ca_context_change_props_full", (@convention(c) (OpaquePointer, OpaquePointer) -> Int32).self),
                  let play = find("ca_context_play_full", Play.self),
                  let cancel = find("ca_context_cancel", (@convention(c) (OpaquePointer, UInt32) -> Int32).self),
                  let create = find("ca_proplist_create", (@convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32).self),
                  let destroy = find("ca_proplist_destroy", (@convention(c) (OpaquePointer) -> Int32).self),
                  let set = find("ca_proplist_sets", (@convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32).self)
            else { return nil }
            var context: OpaquePointer?
            guard begin(&context) == 0, let context else { return nil }
            (self.context, self.play, self.end, self.cancel, self.create, self.destroy, self.set) = (context, play, end, cancel, create, destroy, set)
            with(["application.name": ProcessInfo.processInfo.processName, "canberra.xdg-theme.name": "Larkspur"]) { _ = change(context, $0) }
        }
        func with(_ values: [String: String], _ body: (OpaquePointer) -> Void) {
            var list: OpaquePointer?
            guard create(&list) == 0, let list else { return }
            for (key, value) in values { _ = set(list, key, value) }
            body(list)
            _ = destroy(list)
        }
    }

    /// The file may have changed since the last sound.
    private func refresh() {
        let config = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.config"
        let file = config + "/larkspur/sound.json"
        let date = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        guard date != read else { return }
        read = date
        settings = FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(SoundSettings.self, from: $0) } ?? SoundSettings()
    }

    func play(isAlert: Bool = false, isPreview: Bool = false, isRinging: Bool = false, _ choose: @escaping @Sendable (SoundSettings) -> (values: [String: String], volume: Double)?) {
        queue.async { [self] in
            refresh()
            guard let (values, volume) = choose(settings) else { return }
            if isAlert, !isPreview {
                // A held key must not turn into a drum roll.
                if let lastAlert, DispatchTime.now() < lastAlert + 0.15 { return }
                lastAlert = .now()
            }
            if library == nil { library = .some(Library()) }
            guard case .some(.some(let library)) = library else { return }
            var all = ["media.role": isRinging ? "alarm" : "event", "canberra.cache-control": "volatile", "canberra.enable": "1"].merging(values) { $1 }
            // In dB, so that it changes evenly as one hears it. Always given, as
            // the sound system would otherwise take the one of the last sound.
            all["canberra.volume"] = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), 40 * log10(min(max(volume, 0.001), 1)))
            if isAlert { _ = library.cancel(library.context, Self.alertID) }
            if isRinging { _ = library.cancel(library.context, Self.ringID) }
            let id = isRinging ? Self.ringID : isAlert ? Self.alertID : 0
            var result: Int32 = 0
            library.with(all) { result = library.play(library.context, id, $0, nil, nil) }
            guard result != 0, !Self.final.contains(result) else { return }
            // After the sound server was gone it never connects again by itself.
            _ = library.end(library.context)
            self.library = .some(Library())
            guard case .some(.some(let next)) = self.library else { self.library = nil; return }
            next.with(all) { _ = next.play(next.context, id, $0, nil, nil) }
        }
    }
    func stopRinging() {
        queue.async { [self] in
            guard case .some(.some(let library)) = library else { return }
            _ = library.cancel(library.context, Self.ringID)
        }
    }
}
