import XCTest
@testable import LarkspurSystem

final class ConnectionTests: XCTestCase {
    /// A message of the kernel about one connection.
    private func message(inode: UInt32, sent: UInt64, received: UInt64, kind: UInt16 = 20) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16 + 72 + 4 + 144)
        let size = out.count
        out.withUnsafeMutableBytes { m in
            m.storeBytes(of: UInt32(size), toByteOffset: 0, as: UInt32.self)
            m.storeBytes(of: kind, toByteOffset: 4, as: UInt16.self)
            m.storeBytes(of: inode, toByteOffset: 16 + 68, as: UInt32.self)
            m.storeBytes(of: UInt16(148), toByteOffset: 88, as: UInt16.self)
            m.storeBytes(of: UInt16(2), toByteOffset: 90, as: UInt16.self)
            m.storeBytes(of: sent, toByteOffset: 92 + 120, as: UInt64.self)
            m.storeBytes(of: received, toByteOffset: 92 + 128, as: UInt64.self)
        }
        return out
    }
    func testReadsTheAnswerOfTheKernel() {
        let bytes = message(inode: 7, sent: 1000, received: 5_000_000_000) + message(inode: 8, sent: 1, received: 2)
        let (found, isLast) = bytes.withUnsafeBytes(ConnectionWatcher.parse)
        XCTAssertEqual(found, [.init(inode: 7, sent: 1000, received: 5_000_000_000), .init(inode: 8, sent: 1, received: 2)])
        XCTAssertFalse(isLast)
        XCTAssertTrue((bytes + message(inode: 1, sent: 0, received: 0, kind: 3)).withUnsafeBytes(ConnectionWatcher.parse).isLast)
        // One that is cut off does no harm.
        XCTAssertEqual(Array(bytes.dropLast(5)).withUnsafeBytes(ConnectionWatcher.parse).0.count, 1)
    }
    func testCountsRealConnections() throws {
        let server = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        defer { close(server) }
        var address = sockaddr_in()
        (address.sin_family, address.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt32(0x7f000001).bigEndian)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        try withUnsafeMutablePointer(to: &address) { try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            try XCTSkipIf(bind(server, $0, size) != 0 || listen(server, 1) != 0 || getsockname(server, $0, &size) != 0)
        } }
        let client = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        defer { close(client) }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, size) } }
        let other = accept(server, nil, nil)
        defer { close(other) }
        var me = RunningProcess(pid: getpid(), parent: getppid())
        me.user = getuid()
        let watcher = ConnectionWatcher(), before = watcher.look([me])[me.key]
        XCTAssertNotNil(before)
        let data = [UInt8](repeating: 1, count: 10000)
        XCTAssertEqual(send(client, data, data.count, 0), data.count)
        usleep(100_000)
        let after = watcher.look([me])[me.key]
        XCTAssertEqual((after?.received ?? 0) - (before?.received ?? 0), 10000)
        XCTAssertGreaterThan(after?.sentRate ?? 0, 0)
    }
}
