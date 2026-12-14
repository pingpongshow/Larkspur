import CZlib
import Foundation

/// Reads the files in a ZIP file, which is what an EPUB book is.
final class Zip {
    private struct Entry { var offset, packed, size, method: Int }
    private let data: Data
    private var entries: [String: Entry] = [:]
    /// The same without regard to case, as some books are not exact about it.
    private var loose: [String: String] = [:]
    var names: [String] { Array(entries.keys) }
    /// No file in a book is larger. One that claims to be is there to fill the memory.
    private static let most = 256 << 20

    convenience init?(path: String) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
        self.init(d)
    }
    init?(_ d: Data) {
        data = d
        // The list of its files is at the end, before a comment of any length.
        guard d.count >= 22, let end = stride(from: d.count - 22, through: max(0, d.count - 22 - 65535), by: -1).first(where: { number($0, 4) == 0x06054b50 }) else { return nil }
        var at = number(end + 16, 4)
        for _ in 0..<number(end + 10, 2) {
            guard at + 46 <= d.count, number(at, 4) == 0x02014b50 else { break }
            let nameLength = number(at + 28, 2), next = at + 46 + nameLength + number(at + 30, 2) + number(at + 32, 2)
            guard next <= d.count else { break }
            let name = String(decoding: bytes(at + 46, nameLength), as: UTF8.self)
            // Encrypted ones can't be read.
            if number(at + 8, 2) & 1 == 0, !name.hasSuffix("/") {
                entries[name] = Entry(offset: number(at + 42, 4), packed: number(at + 20, 4), size: number(at + 24, 4), method: number(at + 10, 2))
                loose[name.lowercased()] = name
            }
            at = next
        }
        guard !entries.isEmpty else { return nil }
    }
    private func bytes(_ at: Int, _ n: Int) -> Data { data.subdata(in: data.startIndex + at..<data.startIndex + at + n) }
    private func number(_ at: Int, _ n: Int) -> Int {
        guard at >= 0, at + n <= data.count else { return 0 }
        return (0..<n).reduce(0) { $0 | Int(data[data.startIndex + at + $1]) << (8 * $1) }
    }
    func size(of name: String) -> Int { find(name)?.size ?? 0 }
    private func find(_ name: String) -> Entry? { entries[name] ?? loose[name.lowercased()].flatMap { entries[$0] } }

    func read(_ name: String) -> Data? {
        guard let e = find(name), number(e.offset, 4) == 0x04034b50, e.size <= Self.most else { return nil }
        let start = e.offset + 30 + number(e.offset + 26, 2) + number(e.offset + 28, 2)
        guard start >= 0, e.packed >= 0, start + e.packed <= data.count else { return nil }
        let packed = bytes(start, e.packed)
        switch e.method {
        case 0: return packed
        case 8: return Self.inflate(packed, e.size)
        default: return nil
        }
    }
    private static func inflate(_ packed: Data, _ size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var out = Data(count: size), stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        let done = packed.withUnsafeBytes { from in
            out.withUnsafeMutableBytes { to -> Int32 in
                stream.next_in = UnsafeMutablePointer(mutating: from.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(from.count)
                stream.next_out = to.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(to.count)
                return CZlib.inflate(&stream, Z_FINISH)
            }
        }
        let count = size - Int(stream.avail_out)
        guard done == Z_STREAM_END || count > 0 else { return nil }
        return out.prefix(count)
    }
}
