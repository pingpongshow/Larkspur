import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Tells the rest of the system what plays here, and takes the keys of the
/// keyboard and the buttons in Control Center for it (MPRIS).
public final class NowPlaying {
    public struct Song: Equatable {
        public var title: String, artist: String, album: String, duration: Double
        /// The path of a picture.
        public var cover: String?
        public init(title: String, artist: String = "", album: String = "", duration: Double = 0, cover: String? = nil) {
            (self.title, self.artist, self.album, self.duration, self.cover) = (title, artist, album, duration, cover)
        }
    }
    public enum Status: String { case playing = "Playing", paused = "Paused", stopped = "Stopped" }

    public var onPlay: () -> Void = {}, onPause: () -> Void = {}, onStop: () -> Void = {}, onNext: () -> Void = {}, onBack: () -> Void = {}
    public var onSeek: (Double) -> Void = { _ in }, onVolume: (Double) -> Void = { _ in }, onRaise: () -> Void = {}
    public var position: () -> Double = { 0 }

    private let app: String, desktopFile: String
    private var song: Song?, status = Status.stopped, canGoNext = false, canGoBack = false, rate = 1.0, volume = 1.0, number = 0
    private static let path = "/org/mpris/MediaPlayer2", root = "org.mpris.MediaPlayer2", player = "org.mpris.MediaPlayer2.Player", properties = "org.freedesktop.DBus.Properties"
    private var isOffered = false

    /// `id` is the last part of its name on the bus. An app that can run more
    /// than once needs one for each.
    public init(app: String, id: String, desktopFile: String) {
        (self.app, self.desktopFile, self.id) = (app, desktopFile, id)
    }
    private let id: String

    public func show(_ song: Song?, _ status: Status, canGoNext: Bool = false, canGoBack: Bool = false, rate: Double = 1, volume: Double = 1) {
        let old = playerProperties
        if song != self.song { number += 1 }
        (self.song, self.status, self.canGoNext, self.canGoBack, self.rate, self.volume) = (song, song == nil ? .stopped : status, canGoNext, canGoBack, rate, volume)
        if !isOffered {
            guard song != nil else { return }
            isOffered = true
            Bus.session.serve(Self.root + "." + id, Self.path) { [weak self] in self?.answer($0) }
        }
        let new = playerProperties, changed = new.filter { key, value in old[key] != value }
        guard !changed.isEmpty else { return }
        Bus.session.emit(Self.path, Self.properties, "PropertiesChanged", [.string(Self.player), Self.dictionary(changed), .array("s", [])])
    }
    /// The time has jumped.
    public func jumped(to time: Double) {
        if isOffered { Bus.session.emit(Self.path, Self.player, "Seeked", [.int64(Int64(time * 1e6))]) }
    }

    private static func dictionary(_ values: [String: BusValue]) -> BusValue {
        .array("{sv}", values.sorted { $0.key < $1.key }.map { .entry(.string($0.key), .variant($0.value)) })
    }
    private var rootProperties: [String: BusValue] {
        ["CanQuit": .bool(false), "CanRaise": .bool(true), "HasTrackList": .bool(false), "Identity": .string(app), "DesktopEntry": .string(desktopFile),
         "SupportedUriSchemes": .array("s", [.string("file")]), "SupportedMimeTypes": .array("s", [])]
    }
    private var playerProperties: [String: BusValue] {
        var about: [String: BusValue] = [:]
        if let song {
            about["mpris:trackid"] = .path("/org/larkspur/track/\(number)")
            about["mpris:length"] = .int64(Int64(song.duration * 1e6))
            about["xesam:title"] = .string(song.title)
            if !song.artist.isEmpty { about["xesam:artist"] = .array("s", [.string(song.artist)]) }
            if !song.album.isEmpty { about["xesam:album"] = .string(song.album) }
            if let cover = song.cover { about["mpris:artUrl"] = .string(URL(fileURLWithPath: cover).absoluteString) }
        }
        return ["PlaybackStatus": .string(status.rawValue), "Metadata": Self.dictionary(about), "Rate": .double(rate), "MinimumRate": .double(0.5), "MaximumRate": .double(2),
                "Volume": .double(volume), "CanGoNext": .bool(canGoNext), "CanGoPrevious": .bool(canGoBack), "CanPlay": .bool(song != nil), "CanPause": .bool(song != nil),
                "CanSeek": .bool(song.map { $0.duration > 0 } ?? false), "CanControl": .bool(true)]
    }

    private func answer(_ call: BusMessage) -> [BusValue]? {
        switch (call.interface, call.member) {
        case (Self.properties, "GetAll"):
            return [Self.dictionary(call.arguments.first?.string == Self.root ? rootProperties : playerProperties.merging(["Position": .int64(Int64(position() * 1e6))]) { $1 })]
        case (Self.properties, "Get"):
            guard call.arguments.count == 2, let key = call.arguments[1].string else { return nil }
            if key == "Position" { return [.variant(.int64(Int64(position() * 1e6)))] }
            return (call.arguments[0].string == Self.root ? rootProperties : playerProperties)[key].map { [.variant($0)] }
        case (Self.properties, "Set"):
            guard call.arguments.count == 3 else { return nil }
            if call.arguments[1].string == "Volume", let v = call.arguments[2].number, v.isFinite { onVolume(min(max(v, 0), 1)) }
            return []
        case (Self.root, "Raise"): onRaise()
        case (Self.root, "Quit"): break
        case (Self.player, let member):
            guard song != nil else { return [] }
            switch member {
            case "Play": onPlay()
            case "Pause": onPause()
            case "PlayPause": status == .playing ? onPause() : onPlay()
            case "Stop": onStop()
            case "Next": if canGoNext { onNext() }
            case "Previous": if canGoBack { onBack() }
            case "Seek": if let by = call.arguments.first?.int { onSeek(position() + Double(by) / 1e6) }
            case "SetPosition": if call.arguments.count == 2, call.arguments[0].string == "/org/larkspur/track/\(number)", let to = call.arguments[1].int { onSeek(Double(to) / 1e6) }
            default: return nil
            }
        default: return nil
        }
        return []
    }
}

/// A time in a film or song, such as 1:02:03. `like` another one, so that both have as many parts.
public func clockTime(_ seconds: Double, like longest: Double = 0) -> String {
    let s = Int(max(0, seconds.isFinite ? seconds : 0)), hasHours = max(seconds, longest) >= 3600
    return hasHours ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
