import Foundation
import LarkspurSystem
import Testing
@testable import Login

/// Answers like greetd, with the password "right".
private final class PretendedService {
    let path = NSTemporaryDirectory() + "greetd-\(UUID().uuidString.prefix(8)).sock"
    private(set) var heard: [[String: Any]] = []
    private let handle: Int32, refusesStart: Bool
    init(refusesStart: Bool = false) {
        self.refusesStart = refusesStart
        handle = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        listen(handle, 1)
        Thread.detachNewThread { self.serve() }
    }
    private func serve() {
        let line = accept(handle, nil, nil)
        func take(_ count: Int) -> Data? {
            var out = Data(), byte: UInt8 = 0
            while out.count < count { guard recv(line, &byte, 1, 0) == 1 else { return nil }; out.append(byte) }
            return out
        }
        while let head = take(4), let body = take(Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })),
              let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            heard.append(message)
            var answer: [String: Any] = ["type": "success"]
            switch message["type"] as? String {
            case "create_session": answer = ["type": "auth_message", "auth_message_type": "info", "auth_message": "Welcome"]
            case "post_auth_message_response":
                if let text = message["response"] as? String {
                    if text != "right" { answer = ["type": "error", "error_type": "auth_error", "description": "no"] }
                } else { answer = ["type": "auth_message", "auth_message_type": "secret", "auth_message": "Password:"] }
            case "start_session" where refusesStart: answer = ["type": "error", "error_type": "error", "description": "It cannot start."]
            default: break
            }
            let out = try! JSONSerialization.data(withJSONObject: answer)
            // In two parts, as may happen.
            let all = withUnsafeBytes(of: UInt32(out.count)) { Data($0) } + out
            for part in [all.prefix(6), all.dropFirst(6)] { part.withUnsafeBytes { _ = send(line, $0.baseAddress, $0.count, 0) }; usleep(2000) }
        }
        close(line)
    }
    func kinds() -> [String] { usleep(50_000); return heard.compactMap { $0["type"] as? String } }
}

@Test func rightPasswordStartsTheSession() {
    let service = PretendedService()
    #expect(LoginGate(socket: service.path, command: ["/bin/session"]).check("ada", "right") == .right)
    #expect(service.kinds() == ["create_session", "post_auth_message_response", "post_auth_message_response", "start_session"])
    #expect(service.heard[0]["username"] as? String == "ada")
    #expect(service.heard[3]["cmd"] as? [String] == ["/bin/session"])
}
@Test func wrongPasswordLeavesNothingWaiting() {
    let service = PretendedService()
    #expect(LoginGate(socket: service.path, command: []).check("ada", "wrong") == .wrong("Welcome"))
    #expect(service.kinds().last == "cancel_session")
}
@Test func sessionThatCannotStart() {
    let service = PretendedService(refusesStart: true)
    #expect(LoginGate(socket: service.path, command: []).check("ada", "right") == .impossible("It cannot start."))
}
@Test func noService() {
    guard case .impossible = LoginGate(socket: "/nonexistent", command: []).check("ada", "right") else { Issue.record("expected a reason"); return }
}
@Test func lastOneComesFirst() {
    func user(_ login: String, _ uid: Int) -> Person { Person(login: login, name: "", picture: nil, uid: uid) }
    #expect(Person.order([user("ada", 1000), user("bo", 1001), user("_greetd", 110), user("nobody", 65534)], last: "bo").map(\.login) == ["bo", "ada"])
}
