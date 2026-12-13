import Foundation
@_spi(Shell) import LarkspurKit

/// Small pictures that were made before, in the place where all Linux desktops
/// keep them, so that each is only made once.
enum ThumbnailStore {
    private static let sizes = [(128, "normal"), (256, "large"), (512, "x-large"), (1024, "xx-large")]
    static let folder = (ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.cache") + "/thumbnails"

    /// One that is large enough, or else the way to make it.
    static func picture(of path: String, pixels: Int, make: (Int) -> Image?) -> Image? {
        var info = stat()
        guard let size = sizes.first(where: { $0.0 >= pixels }), !path.hasPrefix(folder + "/"), stat(path, &info) == 0 else { return make(pixels) }
        let address = address(of: path), changed = String(info.st_mtim.tv_sec), place = "\(folder)/\(size.1)"
        let file = "\(place)/\(MD5.text(of: address)).png"
        if let texts = texts(in: file), texts["Thumb::URI"] == address, texts["Thumb::MTime"] == changed, let found = Image(path: file, fitting: size.0, size.0) { return found }
        guard let new = make(size.0) else { return nil }
        // Only for this user, as it shows what is in the file.
        try? FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let part = "\(file).\(getpid())-\(UInt32.random(in: 0 ... .max))"
        let old = umask(0o077)
        let isSaved = new.save(to: part, texts: [("Thumb::URI", address), ("Thumb::MTime", changed), ("Thumb::Size", String(info.st_size)), ("Software", "Larkspur")])
        umask(old)
        if !isSaved || rename(part, file) != 0 { unlink(part) }
        return new
    }

    /// As other desktops write it, or they would not find the same one.
    static func address(of path: String) -> String {
        let plain = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/".utf8)
        return "file://" + path.utf8.map { plain.contains($0) ? String(UnicodeScalar($0)) : "%" + (String($0, radix: 16, uppercase: true).count < 2 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined()
    }

    /// What a PNG file says about itself before the picture.
    static func texts(in file: String) -> [String: String]? {
        guard let handle = FileHandle(forReadingAtPath: file) else { return nil }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 16384), start.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { return nil }
        let bytes = [UInt8](start)
        var out: [String: String] = [:], at = 8
        while at + 8 <= bytes.count {
            let length = bytes[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) }, kind = String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self)
            let end = at + 8 + length
            if kind == "IDAT" || end > bytes.count { break }
            if kind == "tEXt" {
                let parts = bytes[(at + 8)..<end].split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2 { out[String(decoding: parts[0], as: UTF8.self)] = String(decoding: parts[1].prefix { $0 != 0 }, as: UTF8.self) }
            }
            at = end + 4
        }
        return out
    }
}

/// Only to name files as others do, not to keep anything safe.
enum MD5 {
    private static let shifts: [UInt32] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
    private static let table: [UInt32] = (0..<64).map { UInt32(abs(sin(Double($0 + 1))) * 4294967296) }

    static func text(of string: String) -> String {
        var bytes = Array(string.utf8)
        let bits = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        bytes += (0..<8).map { UInt8(truncatingIfNeeded: bits >> (8 * UInt64($0))) }
        var state: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476]
        for block in stride(from: 0, to: bytes.count, by: 64) {
            let words = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[block + i * 4 + $1]) << UInt32(8 * $1) } }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            for i in 0..<64 {
                let (mix, word): (UInt32, Int) = switch i / 16 {
                case 0: (b & c | ~b & d, i)
                case 1: (d & b | ~d & c, (5 * i + 1) % 16)
                case 2: (b ^ c ^ d, (3 * i + 5) % 16)
                default: (c ^ (b | ~d), 7 * i % 16)
                }
                let sum = a &+ mix &+ table[i] &+ words[word], shift = shifts[i / 16 * 4 + i % 4]
                (a, d, c, b) = (d, c, b, b &+ (sum << shift | sum >> (32 - shift)))
            }
            state = [state[0] &+ a, state[1] &+ b, state[2] &+ c, state[3] &+ d]
        }
        return state.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32(8 * $0)) } }.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }
}
