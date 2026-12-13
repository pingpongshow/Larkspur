import Foundation
import Glibc

/// What programs send and receive over TCP, as the kernel counts it for each
/// connection. Not for the main thread, and only for one at a time.
public final class ConnectionWatcher: @unchecked Sendable {
    public struct Traffic: Sendable, Equatable {
        /// In bytes, since the watcher began or the connection was made.
        public var sent: Int64 = 0, received: Int64 = 0
        public var sentRate = 0.0, receivedRate = 0.0
        public var connections = 0
        public init() {}
    }
    /// One connection.
    struct Socket: Equatable { var inode: UInt32, sent: UInt64, received: UInt64 }

    private var known: [UInt32: Socket] = [:], all: [RunningProcess.Key: Traffic] = [:], last: Double?
    public init() {}

    /// Only what one may see: the connections of one's own programs.
    public func look(_ processes: [RunningProcess]) -> [RunningProcess.Key: Traffic] {
        var t = timespec()
        clock_gettime(CLOCK_MONOTONIC, &t)
        let now = Double(t.tv_sec) + Double(t.tv_nsec) / 1e9, span = last.map { max(0.01, now - $0) }
        last = now
        let sockets = Self.sockets(AF_INET) + Self.sockets(AF_INET6)
        let byNumber = Dictionary(sockets.map { ($0.inode, $0) }) { a, _ in a }
        var out: [RunningProcess.Key: Traffic] = [:], counted: Set<UInt32> = []
        let me = getuid()
        for process in processes where process.user == me || me == 0 {
            var traffic = all[process.key] ?? Traffic()
            (traffic.connections, traffic.sentRate, traffic.receivedRate) = (0, 0, 0)
            for number in Self.sockets(of: process.pid) {
                guard let socket = byNumber[number] else { continue }
                traffic.connections += 1
                // Two programs may share one.
                guard counted.insert(number).inserted else { continue }
                let old = known[number], sent = Int64(clamping: socket.sent &- min(socket.sent, old?.sent ?? 0)), received = Int64(clamping: socket.received &- min(socket.received, old?.received ?? 0))
                traffic.sent += sent
                traffic.received += received
                if let span { traffic.sentRate += Double(sent) / span; traffic.receivedRate += Double(received) / span }
            }
            if traffic != Traffic() { out[process.key] = traffic }
        }
        (known, all) = (byNumber, out)
        return out
    }

    /// The numbers of the sockets that a program has open.
    public static func sockets(of pid: Int32) -> [UInt32] {
        let folder = "/proc/\(pid)/fd"
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        var out: [UInt32] = [], buffer = [CChar](repeating: 0, count: 64)
        while let entry = readdir(stream) {
            let count = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { readlinkat(dirfd(stream), $0, &buffer, 63) } }
            guard count > 9 else { continue }
            buffer[count] = 0
            if strncmp(buffer, "socket:[", 8) == 0, let number = UInt32(String(cString: buffer).dropFirst(8).dropLast()) { out.append(number) }
        }
        return out
    }

    /// Asks the kernel for all connections of a kind.
    private static func sockets(_ family: Int32) -> [Socket] {
        let diagnosis: Int32 = 4 // NETLINK_SOCK_DIAG
        let line = socket(AF_NETLINK, Int32(SOCK_RAW.rawValue) | Int32(SOCK_CLOEXEC.rawValue), diagnosis)
        guard line >= 0 else { return [] }
        defer { close(line) }
        var wait = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        // A header of 16 bytes and a question of 56.
        var question = [UInt8](repeating: 0, count: 72)
        question.withUnsafeMutableBytes { q in
            q.storeBytes(of: 72, toByteOffset: 0, as: UInt32.self)
            q.storeBytes(of: 20, toByteOffset: 4, as: UInt16.self) // SOCK_DIAG_BY_FAMILY
            q.storeBytes(of: 0x301, toByteOffset: 6, as: UInt16.self) // NLM_F_REQUEST | NLM_F_DUMP
            q[16] = UInt8(family)
            q[17] = UInt8(IPPROTO_TCP)
            q[18] = 1 << 1 // With INET_DIAG_INFO.
            // Every state but those that wait for the end or for others.
            q.storeBytes(of: 0xfff & ~(1 << 6 | 1 << 10), toByteOffset: 20, as: UInt32.self)
        }
        guard send(line, question, question.count, 0) == question.count else { return [] }
        var out: [Socket] = [], buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(line, &buffer, buffer.count, 0)
            guard count > 0 else { return out }
            let (found, isLast) = buffer.withUnsafeBytes { parse(UnsafeRawBufferPointer(rebasing: $0[0..<count])) }
            out += found
            if isLast { return out }
        }
    }
    static func parse(_ bytes: UnsafeRawBufferPointer) -> ([Socket], isLast: Bool) {
        var out: [Socket] = [], at = 0
        func aligned(_ n: Int) -> Int { (n + 3) & ~3 }
        while at + 16 <= bytes.count {
            let length = Int(bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self)), kind = bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt16.self)
            guard length >= 16, at + length <= bytes.count else { return (out, true) }
            if kind == 2 || kind == 3 { return (out, true) } // An error, or the end.
            let body = at + 16, end = at + length
            if kind == 20, body + 72 <= end {
                var socket = Socket(inode: bytes.loadUnaligned(fromByteOffset: body + 68, as: UInt32.self), sent: 0, received: 0), field = body + 72
                while field + 4 <= end {
                    let size = Int(bytes.loadUnaligned(fromByteOffset: field, as: UInt16.self))
                    guard size >= 4, field + size <= end else { break }
                    // INET_DIAG_INFO: how much was acknowledged and received.
                    if bytes.loadUnaligned(fromByteOffset: field + 2, as: UInt16.self) == 2, size >= 4 + 136 {
                        socket.sent = bytes.loadUnaligned(fromByteOffset: field + 4 + 120, as: UInt64.self)
                        socket.received = bytes.loadUnaligned(fromByteOffset: field + 4 + 128, as: UInt64.self)
                    }
                    field += aligned(size)
                }
                if socket.inode != 0 { out.append(socket) }
            }
            at += aligned(length)
        }
        return (out, false)
    }
}
