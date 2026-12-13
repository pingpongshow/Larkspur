import Foundation
@_spi(Shell) import LarkspurKit

/// What plays music or a film now, as apps tell it on D-Bus (MPRIS).
public final class MediaPlayers {
    public static let shared = MediaPlayers()
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }

    private static let prefix = "org.mpris.MediaPlayer2."
    public final class Player {
        let name: String
        fileprivate var object: BusObject!
        /// When it last began to play; the latest one is the one that keys are for.
        fileprivate var started = 0.0, wasPlaying = false
        fileprivate init(_ name: String) { self.name = name }

        public var isPlaying: Bool { object["PlaybackStatus"]?.string == "Playing" }
        var isStopped: Bool { object["PlaybackStatus"]?.string.map { $0 == "Stopped" } ?? true }
        private var about: [String: BusValue] { object["Metadata"]?.dictionary ?? [:] }
        public var title: String { about["xesam:title"]?.string ?? "" }
        public var artist: String { (about["xesam:artist"]?.items.compactMap(\.string) ?? []).joined(separator: ", ") }
        /// The address of a picture.
        public var art: String { about["mpris:artUrl"]?.string ?? "" }
        public var canGoNext: Bool { object["CanGoNext"]?.bool ?? false }
        public var canGoBack: Bool { object["CanGoPrevious"]?.bool ?? false }
        public func playPause() { object.call("PlayPause") }
        public func next() { object.call("Next") }
        public func back() { object.call("Previous") }
    }
    private var players: [Player] = []
    private var subscription: Bus.Subscription?

    private init() {
        let bus = ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus")
        subscription = Bus.session.subscribe(bus.0, bus.1, bus.2, "NameOwnerChanged") { [unowned self] message in
            guard message.arguments.count == 3, let name = message.arguments[0].string, name.hasPrefix(Self.prefix) else { return }
            if message.arguments[2].string?.isEmpty != false {
                players.removeAll { $0.name == name }
                observers.tell()
            } else { add(name) }
        }
        Bus.session.call(bus.0, bus.1, bus.2, "ListNames") { [unowned self] result in
            guard case .success(let values) = result else { return }
            for name in values.first?.items.compactMap(\.string) ?? [] where name.hasPrefix(Self.prefix) { add(name) }
        }
    }
    private func add(_ name: String) {
        guard !players.contains(where: { $0.name == name }) else { return }
        let player = Player(name)
        player.object = BusObject(.session, name, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", isWatched: false) { [unowned self, unowned player] in
            if player.isPlaying, !player.wasPlaying { player.started = EventLoop.now }
            player.wasPlaying = player.isPlaying
            observers.tell()
        }
        players.append(player)
    }

    /// The one that plays, or played last.
    public var current: Player? {
        players.filter { !$0.isStopped && !$0.title.isEmpty }.max { ($0.isPlaying ? 1 : 0, $0.started) < ($1.isPlaying ? 1 : 0, $1.started) }
    }
}
