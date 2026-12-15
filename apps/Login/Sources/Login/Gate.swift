import CPam
import Foundation
import LarkspurKit

/// What became of a password.
enum Answer: Equatable {
    case right
    /// With what the system says about it, if anything.
    case wrong(String?)
    /// Nothing can be checked at the moment, for a reason that is no fault of the password.
    case impossible(String)
}

/// Checks a password. Runs in the background, as it takes a while.
protocol Gate {
    /// The same gate may be asked again.
    func check(_ login: String, _ password: String) -> Answer
}

/// The session is open and only hidden: PAM alone decides.
struct SessionGate: Gate {
    /// Rules of our own, in `/etc/pam.d`.
    static let service = "larkspur-lock"
    func check(_ login: String, _ password: String) -> Answer {
        let environment = ProcessInfo.processInfo.environment
        // For tests, and only where they are allowed.
        if environment["LARKSPUR_DEBUG"] != nil, let test = environment["LARKSPUR_TEST_PASSWORD"] {
            usleep(300_000)
            return password == test ? .right : .wrong(nil)
        }
        var message = [CChar](repeating: 0, count: 256)
        switch cp_check(Self.service, login, password, &message, message.count) {
        case 0: return .right
        case 1: return .wrong(Self.plain(String(cString: message)))
        default: return .impossible(tr("Passwords cannot be checked right now."))
        }
    }
    static func plain(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? nil : line
    }
}

/// Opens a new session, with greetd: a small service that checks passwords with
/// PAM and then starts what it is told as that user.
struct LoginGate: Gate {
    let socket: String, command: [String]

    func check(_ login: String, _ password: String) -> Answer {
        guard let line = Line(socket) else { return .impossible(tr("Nobody can log in right now. Restart the computer.")) }
        do {
            var answer = try line.ask(["type": "create_session", "username": login]), asked = false, remark: String?
            while true {
                switch answer["type"] as? String {
                case "success":
                    // The session starts when this program and the window server have ended.
                    let started = try line.ask(["type": "start_session", "cmd": command, "env": [String]()])
                    if started["type"] as? String == "success" { return .right }
                    throw Line.Trouble.refused(started["description"] as? String)
                case "auth_message":
                    let text = answer["auth_message"] as? String
                    switch answer["auth_message_type"] as? String {
                    case "secret", "visible":
                        if asked { throw Line.Trouble.refused(tr("This account needs more than a password.")) }
                        asked = true
                        answer = try line.ask(["type": "post_auth_message_response", "response": password])
                    default:
                        remark = text.flatMap(SessionGate.plain) ?? remark
                        answer = try line.ask(["type": "post_auth_message_response"])
                    }
                case "error":
                    // Otherwise it would go on waiting for this session.
                    _ = try? line.ask(["type": "cancel_session"])
                    if answer["error_type"] as? String == "auth_error" { return .wrong(remark) }
                    return .impossible(answer["description"] as? String ?? tr("The system refused."))
                default: throw Line.Trouble.silent
                }
            }
        } catch Line.Trouble.refused(let why) {
            _ = try? line.ask(["type": "cancel_session"])
            return .impossible(why ?? tr("The session cannot start."))
        } catch { return .impossible(tr("The login service does not answer.")) }
    }

    /// Messages in JSON, each with its length before it.
    final class Line {
        enum Trouble: Error { case silent, refused(String?) }
        private let handle: Int32

        init?(_ path: String) {
            handle = Foundation.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
            guard handle >= 0 else { return nil }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let room = MemoryLayout.size(ofValue: address.sun_path)
            guard path.utf8.count < room else { close(handle); return nil }
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let done = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(handle, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard done == 0 else { close(handle); return nil }
        }
        deinit { close(handle) }

        func ask(_ message: [String: Any]) throws -> [String: Any] {
            let body = try JSONSerialization.data(withJSONObject: message)
            try write(withUnsafeBytes(of: UInt32(body.count)) { Data($0) } + body)
            let length = try read(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            guard length <= 1 << 20, let answer = try JSONSerialization.jsonObject(with: read(Int(length))) as? [String: Any] else { throw Trouble.silent }
            return answer
        }
        private func write(_ data: Data) throws {
            var rest = data[...]
            while !rest.isEmpty {
                let count = rest.withUnsafeBytes { send(handle, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw Trouble.silent }
                rest = rest.dropFirst(count)
            }
        }
        private func read(_ count: Int) throws -> Data {
            var out = Data(), part = [UInt8](repeating: 0, count: 4096)
            while out.count < count {
                let got = recv(handle, &part, min(part.count, count - out.count), 0)
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { throw Trouble.silent }
                out.append(contentsOf: part[..<got])
            }
            return out
        }
    }
}
