import CMedia
import Foundation
import LarkspurKit

private func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }

public struct MediaError: Error {
    public var message: String
    public init(message: String) { self.message = message }
}

/// A film or a piece of music: what is in its file. Reading it waits for the
/// disk, so do that in the background.
public final class MediaFile: @unchecked Sendable {
    public struct Track: Equatable, Sendable {
        public enum Kind: Sendable { case sound, text }
        public var kind: Kind, index: Int, language: String, title: String, isDefault: Bool, isForced: Bool
    }
    public struct Chapter: Equatable, Sendable { public var start: Double, end: Double, title: String }

    public let path: String
    /// In seconds; 0 if nobody knows, as with a broadcast.
    public let duration: Double
    public let hasPictures: Bool, hasSound: Bool
    /// As it is to be seen.
    public let width: Int, height: Int, frameRate: Double
    public let bitRate: Int, size: Int, sampleRate: Int, channels: Int
    public let container: String, pictureCodec: String, soundCodec: String
    /// A player takes it, and then nobody else may.
    private(set) var source: OpaquePointer?
    /// Names are in lower case, such as "title", "album" and "album_artist".
    public let tags: [String: String]
    public let chapters: [Chapter]

    public init(_ path: String, isRemote: Bool = false) throws {
        var problem = [CChar](repeating: 0, count: 256)
        guard let source = cm_source_open(path, isRemote, &problem, problem.count) else { throw MediaError(message: String(cString: problem)) }
        self.source = source
        self.path = path
        let a = cm_source_about(source)
        (duration, hasPictures, hasSound) = (a.duration, a.has_video, a.has_audio)
        (width, height, frameRate) = (Int(a.width), Int(a.height), a.frame_rate)
        (bitRate, size, sampleRate, channels) = (Int(a.bit_rate), Int(a.size), Int(a.sample_rate), Int(a.channels))
        (container, pictureCodec, soundCodec) = (text(a.container), text(a.video_codec), text(a.audio_codec))
        final class Box { var tags: [String: String] = [:] }
        let box = Box()
        cm_source_tags(source, Unmanaged.passUnretained(box).toOpaque()) { with, key, value in
            let box = Unmanaged<Box>.fromOpaque(with!).takeUnretainedValue()
            box.tags[String(cString: key!).lowercased()] = String(cString: value!).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        tags = box.tags
        var list = [cm_chapter](repeating: cm_chapter(), count: 512)
        let count = Int(cm_source_chapters(source, &list, 512))
        chapters = list.prefix(count).map { Chapter(start: $0.start, end: $0.end, title: text($0.title)) }
    }
    deinit { if let source { cm_source_close(source) } }
    func take() -> OpaquePointer? { defer { source = nil }; return source }

    /// The picture that a song or a film brings along, as the file it was.
    public var cover: Data? {
        guard let source else { return nil }
        var size = 0
        return cm_source_cover(source, &size).map { Data(bytes: $0, count: size) }
    }
    /// Texts of a film from a file of their own.
    public func addTexts(_ path: String, language: String = "") -> Bool { source.map { cm_source_add_texts($0, path, language) } ?? false }
    /// How much louder it is to be, in decibels.
    public func setGain(_ decibels: Double) { if let source { cm_source_set_gain(source, decibels) } }
    public var tracks: [Track] { source.map(Self.tracks) ?? [] }
    static func tracks(_ source: OpaquePointer) -> [Track] {
        var list = [cm_track](repeating: cm_track(), count: 128)
        let count = Int(cm_source_tracks(source, &list, 128))
        return list.prefix(count).map {
            Track(kind: $0.kind == 97 ? .sound : .text, index: Int($0.index), language: text($0.language), title: text($0.title), isDefault: $0.is_default, isForced: $0.is_forced)
        }
    }

    /// Files with one of these endings can be played.
    public static let films: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "ogv", "mpg", "mpeg", "ts", "m2ts", "mts", "wmv", "flv", "3gp", "asf", "vob", "divx"]
    public static let sounds: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "ogg", "oga", "opus", "wav", "wma", "aif", "aiff", "ape", "wv", "mka", "ac3", "mpc"]
}

/// Single pictures of a film, for previews. All of it waits, so use one of them
/// on one thread in the background.
public final class FilmStills: @unchecked Sendable {
    private let handle: OpaquePointer
    public init?(_ path: String) {
        guard let handle = cm_stills_open(path) else { return nil }
        self.handle = handle
    }
    deinit { cm_stills_close(handle) }
    /// The picture at a moment, or a near one that is found faster, no larger
    /// than `most` pixels in both directions.
    public func picture(at time: Double, isExact: Bool = false, most: Int) -> Image? {
        var f = cm_frame()
        guard cm_stills_take(handle, time, isExact, Int32(most), &f) else { return nil }
        let (w, h) = (Int(f.width), Int(f.height))
        // Copies it, as it has to live on.
        let image = UnsafeMutablePointer<UInt32>.allocate(capacity: w * h)
        defer { image.deallocate() }
        guard let picture = FilmPicture(f) else { return nil }
        picture.read(into: image)
        let turns = Int(f.turns)
        guard turns != 0 else { return Image(pixels: UnsafeRawBufferPointer(start: image, count: w * h * 4), width: w, height: h) }
        let (tw, th) = turns % 2 == 1 ? (h, w) : (w, h)
        let turned = UnsafeMutablePointer<UInt32>.allocate(capacity: w * h)
        defer { turned.deallocate() }
        for y in 0..<h {
            for x in 0..<w {
                let (nx, ny) = turns == 1 ? (h - 1 - y, x) : turns == 2 ? (w - 1 - x, h - 1 - y) : (y, w - 1 - x)
                turned[ny * tw + nx] = image[y * w + x]
            }
        }
        return Image(pixels: UnsafeRawBufferPointer(start: turned, count: w * h * 4), width: tw, height: th)
    }
}

extension FilmPicture {
    convenience init?(_ f: cm_frame) {
        let owner = f.owner
        let shared = f.is_shared ? [f.shared.0, f.shared.1].map { Shared(file: $0.fd, format: $0.format, offset: $0.offset, pitch: $0.pitch, modifier: $0.modifier) } : []
        self.init(Self.planes(f), shared: shared, load: f.is_shared ? { var here = f; return cm_frame_load(owner, &here) ? Self.planes(here) : nil } : nil) { cm_frame_release(owner) }
    }
    private static func planes(_ f: cm_frame) -> Planes {
        var planes: [(UnsafePointer<UInt8>, stride: Int)] = []
        for (p, s) in [(f.planes.0, f.strides.0), (f.planes.1, f.strides.1), (f.planes.2, f.strides.2)] { if let p { planes.append((p, s)) } }
        var out = Planes(planes, width: Int(f.width), height: Int(f.height), downX: Int(f.down_x), downY: Int(f.down_y), matrix: Int(f.matrix), isFullRange: f.is_full_range, turns: Int(f.turns))
        (out.light, out.peak, out.isDeep) = (Planes.Light(rawValue: f.transfer) ?? .standard, f.peak, f.is_deep)
        return out
    }
}

/// How loud a file is in each of so many parts, from 0 to 1. Waits for the whole file.
public func loudness(of path: String, parts: Int) -> [Float]? {
    var out = [Float](repeating: 0, count: parts), stop = false
    return cm_loudness(path, &out, Int32(parts), &stop) ? out : nil
}
