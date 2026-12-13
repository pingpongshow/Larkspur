import CAttributes
import Foundation

/// How letters are kept as bytes.
struct TextEncoding: Codable, Equatable, Hashable {
    /// As iconv calls it.
    var name: String
    /// Begins with a mark that tells what it is.
    var hasMark = false
    static let utf8 = TextEncoding(name: "UTF-8")

    static let all: [(title: String, encoding: TextEncoding)] = [
        ("Unicode (UTF-8)", utf8), ("Unicode (UTF-8 with Mark)", .init(name: "UTF-8", hasMark: true)),
        ("Unicode (UTF-16)", .init(name: "UTF-16LE", hasMark: true)), ("Unicode (UTF-16, Big-Endian)", .init(name: "UTF-16BE", hasMark: true)),
        ("Western (Windows)", .init(name: "CP1252")), ("Western (ISO Latin 1)", .init(name: "ISO-8859-1")), ("Western (ISO Latin 9)", .init(name: "ISO-8859-15")), ("Western (Mac Roman)", .init(name: "MACINTOSH")),
        ("Central European (Windows)", .init(name: "CP1250")), ("Central European (ISO Latin 2)", .init(name: "ISO-8859-2")),
        ("Cyrillic (Windows)", .init(name: "CP1251")), ("Cyrillic (KOI8-R)", .init(name: "KOI8-R")), ("Greek (Windows)", .init(name: "CP1253")), ("Turkish (Windows)", .init(name: "CP1254")),
        ("Hebrew (Windows)", .init(name: "CP1255")), ("Arabic (Windows)", .init(name: "CP1256")), ("Thai", .init(name: "CP874")), ("Vietnamese (Windows)", .init(name: "CP1258")),
        ("Japanese (Shift JIS)", .init(name: "CP932")), ("Japanese (EUC)", .init(name: "EUC-JP")), ("Chinese (GB 18030)", .init(name: "GB18030")), ("Chinese (Big 5)", .init(name: "BIG5-HKSCS")), ("Korean (EUC)", .init(name: "CP949")),
    ]
    var title: String { Self.all.first { $0.encoding == self }?.title ?? (hasMark ? name + " with Mark" : name) }
    private var mark: [UInt8] {
        guard hasMark else { return [] }
        return switch name { case "UTF-8": [0xEF, 0xBB, 0xBF]; case "UTF-16LE": [0xFF, 0xFE]; case "UTF-16BE": [0xFE, 0xFF]; default: [] }
    }

    /// Nil if the bytes are not text in this encoding.
    func decode(_ data: Data) -> String? {
        let rest = !mark.isEmpty && data.starts(with: mark) ? data.dropFirst(mark.count) : data
        let bytes = name == "UTF-8" ? Array(rest) : Self.convert(Array(rest), from: name, to: "UTF-8")
        return bytes.flatMap { String(validating: $0, as: UTF8.self) }
    }
    /// Nil if it has no way to write some of the letters.
    func encode(_ text: String) -> Data? {
        let utf8 = Array(text.utf8)
        return (name == "UTF-8" ? utf8 : Self.convert(utf8, from: "UTF-8", to: name)).map { Data(mark + $0) }
    }

    private static func convert(_ input: [UInt8], from: String, to: String) -> [UInt8]? {
        guard !input.isEmpty else { return [] }
        let converter = iconv_open(to, from)
        guard let converter, Int(bitPattern: converter) != -1 else { return nil }
        defer { iconv_close(converter) }
        var input = input.map { CChar(bitPattern: $0) }, out: [UInt8] = [], chunk = [CChar](repeating: 0, count: 65_536)
        return input.withUnsafeMutableBufferPointer { source -> [UInt8]? in
            var from = source.baseAddress, left = source.count, isFlushing = false
            while true {
                let (result, problem, used) = chunk.withUnsafeMutableBufferPointer { room -> (Int, Int32, Int) in
                    var to = room.baseAddress, space = room.count
                    errno = 0
                    // At the end, what the converter still holds back.
                    let result = isFlushing ? iconv(converter, nil, nil, &to, &space) : iconv(converter, &from, &left, &to, &space)
                    return (result, errno, room.count - space)
                }
                out += chunk[..<used].lazy.map { UInt8(bitPattern: $0) }
                if result == -1 {
                    guard problem == E2BIG else { return nil }
                } else if result > 0 { return nil } // Something was written as a lookalike.
                else if isFlushing { return out } else { isFlushing = true }
            }
        }
    }

    /// Finds out what a file was written in. Marks and UTF-8 are certain; for
    /// old encodings it goes by which letters would come out.
    static func guess(_ data: Data) -> TextEncoding {
        for (_, encoding) in all where encoding.hasMark && data.starts(with: encoding.mark) { return encoding }
        let start = Array(data.prefix(200_000))
        // Every other byte of plain letters is empty in UTF-16, and hardly any of the rest.
        let zeros = start.indices.reduce(into: [0, 0]) { if start[$1] == 0 { $0[$1 % 2] += 1 } }, pairs = start.count / 2
        if data.count % 2 == 0, pairs > 0, max(zeros[0], zeros[1]) * 5 > pairs * 2, min(zeros[0], zeros[1]) * 20 < pairs {
            let encoding = TextEncoding(name: zeros[1] > zeros[0] ? "UTF-16LE" : "UTF-16BE")
            if encoding.decode(data) != nil { return encoding }
        }
        if String(validating: data, as: UTF8.self) != nil { return utf8 }
        // Accented letters stand alone between others; letters of other scripts stand together.
        var runs = 0, high = 0, before = false
        for byte in start { if byte >= 0x80 { high += 1; if !before { runs += 1 } }; before = byte >= 0x80 }
        let western = TextEncoding(name: "CP1252")
        let length = Double(high) / Double(max(1, runs)), latin = start.reduce(0) { $0 + (($1 | 0x20) >= 0x61 && ($1 | 0x20) <= 0x7A ? 1 : 0) }
        guard length >= 1.6, length >= 3 || latin < high else { return western }
        var best = (score: 0.5, encoding: western)
        for name in ["CP932", "EUC-JP", "CP949", "GB18030", "BIG5-HKSCS", "CP1251", "KOI8-R"] {
            let encoding = TextEncoding(name: name)
            // The piece may end in the middle of a letter.
            guard let text = (0..<4).lazy.compactMap({ encoding.decode(Data(start.dropLast($0))) }).first else { continue }
            let score = likelihood(text, name)
            if score > best.score { best = (score, encoding) }
        }
        return best.encoding
    }
    /// How much of the letters are what one writes in such a file.
    private static func likelihood(_ text: String, _ name: String) -> Double {
        var kana = 0, han = 0, rare = 0, hangul = 0, lower = 0, upper = 0, other = 0
        for s in text.unicodeScalars where s.value >= 0x80 {
            switch s.value {
            case 0x3041...0x30FF, 0x3001...0x3003, 0x300C...0x300F, 0xFF01...0xFF5E: kana += 1
            case 0x4E00...0x9FA5: han += 1
            case 0xAC00...0xD7A3: hangul += 1
            case 0x430...0x44F, 0x451: lower += 1
            case 0x410...0x42F, 0x401: upper += 1
            case 0xE000...0xF8FF, 0x3400...0x4DBF, 0xFF61...0xFF9F, 0x20000...: rare += 1
            default: other += 1
            }
        }
        let all = Double(max(1, kana + han + rare + hangul + lower + upper + other))
        return switch name {
        // Japanese always has some of its own letters between the Chinese ones.
        case "CP932", "EUC-JP": kana * 8 > han ? 0.05 + Double(kana + han) / all : 0
        case "CP949": Double(hangul) / all
        case "GB18030": Double(han + kana) / all - (kana * 3 > han ? 0.3 : 0)
        case "BIG5-HKSCS": Double(han + kana) / all - 0.02 - (kana * 3 > han ? 0.3 : 0)
        // The wrong one of these two turns small letters into capitals.
        default: Double(lower) / all + Double(upper) / all * (upper > lower ? 0 : 1)
        }
    }
}

enum LineEnding: String, Codable, CaseIterable {
    case unix = "\n", windows = "\r\n", oldMac = "\r"
    var title: String { switch self { case .unix: "Unix (LF)"; case .windows: "Windows (CR LF)"; case .oldMac: "Classic Mac OS (CR)" } }

    /// What most lines end with.
    static func guess(_ text: String) -> LineEnding {
        var lf = 0, crlf = 0, cr = 0, afterCR = false
        for byte in text.utf8 {
            if byte == 10 { if afterCR { crlf += 1 } else { lf += 1 } } else if afterCR { cr += 1 }
            afterCR = byte == 13
        }
        if afterCR { cr += 1 }
        return crlf > lf && crlf >= cr ? .windows : cr > lf ? .oldMac : .unix
    }
}

/// Text as a file holds it, and what must stay the same when it is saved.
struct TextFile: Equatable {
    /// Lines end with LF here, whatever they do in the file.
    var text: String
    var encoding = TextEncoding.utf8, ending = LineEnding.unix

    struct Problem: Error { var title: String, message: String }

    init(text: String, encoding: TextEncoding = .utf8, ending: LineEnding = .unix) { (self.text, self.encoding, self.ending) = (text, encoding, ending) }
    /// Nil if it is not text in the given encoding.
    init?(_ data: Data, as chosen: TextEncoding? = nil) {
        let encoding = chosen ?? .guess(data)
        guard let all = encoding.decode(data) else { return nil }
        (self.encoding, ending) = (encoding, .guess(all))
        text = all.utf8.contains(13) ? all.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : all
    }
    var data: Data? { encoding.encode(ending == .unix ? text : text.replacingOccurrences(of: "\n", with: ending.rawValue)) }

    /// Whether these bytes are something else than text.
    static func looksBinary(_ data: Data) -> Bool {
        guard TextEncoding.guess(data).name.hasPrefix("UTF-16") == false else { return false }
        return data.prefix(100_000).contains(0)
    }

    /// Replaces a file in one step, so that nothing is lost if this goes wrong
    /// halfway. It keeps its rights, its owner, and the links that lead to it.
    static func write(_ data: Data, to path: String) throws {
        // A link stays one; what it leads to changes.
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path, name = (path as NSString).lastPathComponent, folder = (path as NSString).deletingLastPathComponent
        func fail() -> Problem {
            let code = errno
            let why = switch code {
            case EACCES, EPERM: "You don’t have permission to change it."
            case EROFS: "The disk can only be read."
            case ENOSPC, EDQUOT: "The disk is full."
            case ENOENT: "The folder “\((folder as NSString).lastPathComponent)” can’t be found."
            default: String(cString: strerror(code)) + "."
            }
            return Problem(title: "“\(name)” can’t be saved.", message: why)
        }
        func put(_ fd: Int32) -> Bool {
            let done = data.withUnsafeBytes { bytes in
                var at = 0
                while at < bytes.count {
                    let n = Glibc.write(fd, bytes.baseAddress! + at, bytes.count - at)
                    if n < 0 { if errno == EINTR { continue }; return false }
                    at += n
                }
                return true
            }
            return done && fsync(fd) == 0
        }
        var old = stat()
        let exists = stat(path, &old) == 0
        if exists, access(path, W_OK) != 0 { throw fail() }
        let temporary = folder + "/.\(name.prefix(60)).\(UInt32.random(in: 0 ... .max))"
        // Another name for the same file, or another owner, would be lost by replacing it.
        if !exists || old.st_nlink == 1 && old.st_uid == getuid() {
            let fd = Glibc.open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
            if fd >= 0 {
                if exists { fchmod(fd, old.st_mode & 0o7777); _ = fchown(fd, uid_t.max, old.st_gid); copyAttributes(from: path, to: fd) }
                let done = put(fd), problem = errno
                close(fd)
                if done, rename(temporary, path) == 0 { return }
                if done == false { errno = problem }
                let failure = fail()
                unlink(temporary)
                throw failure
            }
            // One may change a file in a folder where one may add none.
            if !exists { throw fail() }
        }
        let fd = Glibc.open(path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        guard fd >= 0 else { throw fail() }
        defer { close(fd) }
        if !put(fd) { throw fail() }
    }
    private static func copyAttributes(from path: String, to fd: Int32) {
        let size = listxattr(path, nil, 0)
        guard size > 0 else { return }
        var names = [CChar](repeating: 0, count: size)
        guard listxattr(path, &names, size) == size else { return }
        for name in names.split(separator: 0) {
            let name = Array(name) + [0], length = getxattr(path, name, nil, 0)
            guard length >= 0 else { continue }
            var value = [UInt8](repeating: 0, count: max(1, length))
            if getxattr(path, name, &value, length) == length { _ = fsetxattr(fd, name, value, length, 0) }
        }
    }
}
