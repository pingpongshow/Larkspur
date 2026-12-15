import CCurl
import Foundation
import LarkspurLanguage

/// What went wrong with a server, in words for the user.
public struct MailProblem: Error, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case offline, password, unsafe, refused, other }
    public var kind: Kind, message: String
    public init(_ kind: Kind, _ message: String) { (self.kind, self.message) = (kind, message) }
}
/// How to get to a server.
public struct Server: Codable, Equatable, Hashable, Sendable {
    public enum Safety: String, Codable, Sendable { case tls, startTLS, none }
    public var host: String, port: Int, safety: Safety, user: String
    public init(host: String, port: Int, safety: Safety, user: String) { (self.host, self.port, self.safety, self.user) = (host, port, safety, user) }
    var isHere: Bool { ["localhost", "127.0.0.1", "::1"].contains(host.lowercased()) }
    func address(_ kind: String) -> String { "\(kind)\(safety == .tls ? "s" : "")://\(host.contains(":") ? "[\(host)]" : host):\(port)/" }
}

/// A line to a server. libcurl makes it, checks the certificate and signs in.
public protocol Wire: AnyObject {
    func send(_ data: Data) throws
    /// Waits for at most so many seconds. Nil if nothing came; empty if it was woken.
    func receive(within seconds: Double) throws -> Data?
    func close()
}

enum Curl {
    private static let start: Void = { curl_global_init(Int(CURL_GLOBAL_DEFAULT)) }()
    static func open(_ url: String, _ server: Server, _ password: String) throws -> UnsafeMutableRawPointer {
        _ = start
        guard server.safety != .none || server.isHere else { throw MailProblem(.unsafe, tr("The connection to “\(server.host)” would not be protected.")) }
        guard let c = curl_easy_init() else { throw MailProblem(.other, tr("There is not enough memory.")) }
        lk_set_text(c, CURLOPT_URL, url)
        lk_set_text(c, CURLOPT_PROTOCOLS_STR, "imap,imaps,smtp,smtps")
        lk_set_long(c, CURLOPT_NOSIGNAL, 1)
        lk_set_long(c, CURLOPT_CONNECTTIMEOUT, 20)
        lk_set_long(c, CURLOPT_SSLVERSION, Int(CURL_SSLVERSION_TLSv1_2))
        lk_set_long(c, CURLOPT_TCP_KEEPALIVE, 1)
        if server.safety != .none { lk_set_long(c, CURLOPT_USE_SSL, Int(CURLUSESSL_ALL)) }
        if !server.user.isEmpty { lk_set_text(c, CURLOPT_USERNAME, server.user); lk_set_text(c, CURLOPT_PASSWORD, password) }
        return c
    }
    static func problem(_ code: CURLcode, _ host: String, said: String = "") -> MailProblem {
        switch code {
        case CURLE_COULDNT_RESOLVE_HOST, CURLE_COULDNT_RESOLVE_PROXY: MailProblem(.offline, tr("“\(host)” can’t be found."))
        case CURLE_COULDNT_CONNECT, CURLE_OPERATION_TIMEDOUT, CURLE_GOT_NOTHING, CURLE_SEND_ERROR, CURLE_RECV_ERROR: MailProblem(.offline, tr("“\(host)” does not answer."))
        case CURLE_PEER_FAILED_VERIFICATION, CURLE_SSL_CONNECT_ERROR, CURLE_SSL_CERTPROBLEM, CURLE_SSL_ISSUER_ERROR: MailProblem(.unsafe, tr("The connection to “\(host)” is not safe: its certificate is not valid."))
        case CURLE_USE_SSL_FAILED: MailProblem(.unsafe, tr("“\(host)” does not offer a protected connection."))
        case CURLE_LOGIN_DENIED, CURLE_REMOTE_ACCESS_DENIED, CURLE_AUTH_ERROR: MailProblem(.password, tr("“\(host)” does not accept the name or the password."))
        case CURLE_WEIRD_SERVER_REPLY: MailProblem(.other, tr("“\(host)” is no mail server."))
        default: MailProblem(.other, said.isEmpty ? tr("“\(host)” can’t be reached.") : tr("“\(host)” says: \(said)"))
        }
    }
}

public final class CurlWire: Wire {
    private let curl: UnsafeMutableRawPointer, host: String
    private var socket: Int32 = -1, alarm: [Int32] = [-1, -1]
    /// Signs in to a server for receiving mail.
    public init(_ server: Server, password: String) throws {
        curl = try Curl.open(server.address("imap"), server, password)
        host = server.host
        lk_set_long(curl, CURLOPT_CONNECT_ONLY, 1)
        lk_set_long(curl, CURLOPT_SERVER_RESPONSE_TIMEOUT, 60)
        let code = curl_easy_perform(curl)
        var ends: [Int32] = [-1, -1]
        guard code == CURLE_OK, lk_get_socket(curl, &socket) == CURLE_OK, socket >= 0, pipe(&ends) == 0 else {
            curl_easy_cleanup(curl)
            throw code == CURLE_OK ? MailProblem(.other, tr("“\(host)” can’t be reached.")) : Curl.problem(code, host)
        }
        for f in ends { _ = fcntl(f, F_SETFD, FD_CLOEXEC); _ = fcntl(f, F_SETFL, O_NONBLOCK) }
        alarm = ends
    }
    /// Ends the waiting, from any thread.
    public func wake() { var b: UInt8 = 1; _ = Foundation.write(alarm[1], &b, 1) }
    /// Returns whether it was woken; nil if the time is over.
    private func wait(_ events: Int16, _ seconds: Double, hearsAlarm: Bool) throws -> Bool? {
        var p = [pollfd(fd: socket, events: events, revents: 0), pollfd(fd: hearsAlarm ? alarm[0] : -1, events: Int16(POLLIN), revents: 0)]
        let n = poll(&p, 2, Int32(min(seconds, 86400) * 1000))
        if n == 0 { return nil }
        if n < 0 { if errno == EINTR { return false }; throw MailProblem(.offline, tr("The connection to “\(host)” was lost.")) }
        if p[1].revents != 0 { var b = [UInt8](repeating: 0, count: 64); while read(alarm[0], &b, 64) > 0 {}; return true }
        return false
    }
    public func send(_ data: Data) throws {
        var at = 0
        while at < data.count {
            var n = 0
            let code = data.withUnsafeBytes { curl_easy_send(curl, $0.baseAddress! + at, data.count - at, &n) }
            if code == CURLE_AGAIN { if try wait(Int16(POLLOUT), 60, hearsAlarm: false) == nil { throw MailProblem(.offline, tr("“\(host)” does not answer.")) }; continue }
            guard code == CURLE_OK else { throw MailProblem(.offline, tr("The connection to “\(host)” was lost.")) }
            at += n
        }
    }
    private var buffer = [UInt8](repeating: 0, count: 65536)
    public var hearsAlarm = false
    public func receive(within seconds: Double) throws -> Data? {
        while true {
            var n = 0
            let code = curl_easy_recv(curl, &buffer, buffer.count, &n)
            if code == CURLE_OK { guard n > 0 else { throw MailProblem(.offline, tr("“\(host)” ended the connection.")) }; return Data(buffer[..<n]) }
            guard code == CURLE_AGAIN else { throw MailProblem(.offline, tr("The connection to “\(host)” was lost.")) }
            guard let isWoken = try wait(Int16(POLLIN), seconds, hearsAlarm: hearsAlarm) else { return nil }
            if isWoken { return Data() }
        }
    }
    private var isClosed = false
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        curl_easy_cleanup(curl)
        for f in alarm where f >= 0 { _ = Foundation.close(f) }
    }
    deinit { close() }
}

/// Sends messages (RFC 5321).
public enum Smtp {
    private final class Feed { let data: Data; var at = 0; init(_ d: Data) { data = d } }
    /// Only signs in, to see whether everything is right.
    public static func check(_ server: Server, password: String) throws {
        let c = try Curl.open(server.address("smtp") + "localhost", server, password)
        defer { curl_easy_cleanup(c) }
        lk_set_long(c, CURLOPT_CONNECT_ONLY, 1)
        lk_set_long(c, CURLOPT_SERVER_RESPONSE_TIMEOUT, 30)
        let code = curl_easy_perform(c)
        guard code == CURLE_OK else { throw Curl.problem(code, server.host) }
    }
    public static func send(_ message: Data, from: String, to: [String], _ server: Server, password: String) throws {
        // The name says nothing about this computer.
        let c = try Curl.open(server.address("smtp") + "localhost", server, password)
        defer { curl_easy_cleanup(c) }
        func safe(_ a: String) -> Bool { Address(email: a).isValid }
        guard safe(from), !to.isEmpty, to.allSatisfy(safe) else { throw MailProblem(.refused, tr("An address is not written correctly.")) }
        var list: UnsafeMutablePointer<curl_slist>?
        defer { curl_slist_free_all(list) }
        for a in to { list = curl_slist_append(list, "<\(a)>") }
        let feed = Feed(message), said = NSMutableData()
        lk_set_text(c, CURLOPT_MAIL_FROM, "<\(from)>")
        lk_set_list(c, CURLOPT_MAIL_RCPT, list)
        lk_set_long(c, CURLOPT_UPLOAD, 1)
        lk_set_long(c, CURLOPT_INFILESIZE, message.count)
        lk_set_long(c, CURLOPT_SERVER_RESPONSE_TIMEOUT, 120)
        lk_set_long(c, CURLOPT_LOW_SPEED_LIMIT, 10)
        lk_set_long(c, CURLOPT_LOW_SPEED_TIME, 120)
        lk_set_data(c, CURLOPT_READDATA, Unmanaged.passUnretained(feed).toOpaque())
        lk_set_call(c, CURLOPT_READFUNCTION) { to, size, count, me in
            let f = Unmanaged<Feed>.fromOpaque(me!).takeUnretainedValue(), n = min(size * count, f.data.count - f.at)
            if n > 0 { f.data.copyBytes(to: UnsafeMutableRawBufferPointer(start: to, count: n), from: f.at..<f.at + n); f.at += n }
            return n
        }
        lk_set_data(c, CURLOPT_HEADERDATA, Unmanaged.passUnretained(said).toOpaque())
        lk_set_call(c, CURLOPT_HEADERFUNCTION) { from, size, count, me in Unmanaged<NSMutableData>.fromOpaque(me!).takeUnretainedValue().append(from!, length: size * count); return size * count }
        let code = withExtendedLifetime((feed, said)) { curl_easy_perform(c) }
        guard code != CURLE_OK else { return }
        var status = 0
        lk_get_long(c, CURLINFO_RESPONSE_CODE, &status)
        let last = String(decoding: said as Data, as: UTF8.self).split(whereSeparator: \.isNewline).last.map { $0.drop { $0.isNumber || $0 == " " || $0 == "-" || $0 == "." } }.map(String.init) ?? ""
        // 5xx will not change by trying again.
        if code == CURLE_SEND_ERROR || code == CURLE_RECV_ERROR || code == CURLE_LOGIN_DENIED && status / 100 == 5 || code == CURLE_SEND_FAIL_REWIND || code == CURLE_WEIRD_SERVER_REPLY, status >= 500, status != 530, status != 534, status != 535 {
            throw MailProblem(.refused, tr("“\(server.host)” did not take the message: \(last)"))
        }
        throw Curl.problem(code, server.host, said: last)
    }
}

/// Gets something from the net, without saying who asks.
public enum Web {
    private final class Pot { var data = Data(), most: Int; init(_ m: Int) { most = m } }
    public static func get(_ url: String, most: Int = 12_000_000, seconds: Int = 30, post: String? = nil) -> Data? {
        guard let low = Optional(url.lowercased()), low.hasPrefix("https://") || low.hasPrefix("http://") && post == nil, let c = curl_easy_init() else { return nil }
        defer { curl_easy_cleanup(c) }
        let pot = Pot(most)
        lk_set_text(c, CURLOPT_URL, url)
        lk_set_text(c, CURLOPT_PROTOCOLS_STR, "http,https")
        lk_set_text(c, CURLOPT_REDIR_PROTOCOLS_STR, low.hasPrefix("https") ? "https" : "http,https")
        lk_set_long(c, CURLOPT_FOLLOWLOCATION, 1)
        lk_set_long(c, CURLOPT_MAXREDIRS, 5)
        lk_set_long(c, CURLOPT_NOSIGNAL, 1)
        lk_set_long(c, CURLOPT_CONNECTTIMEOUT, 10)
        lk_set_long(c, CURLOPT_TIMEOUT, seconds)
        lk_set_long(c, CURLOPT_FAILONERROR, 1)
        lk_set_text(c, CURLOPT_ACCEPT_ENCODING, "")
        lk_set_text(c, CURLOPT_USERAGENT, "Mozilla/5.0")
        if let post { lk_set_text(c, CURLOPT_COPYPOSTFIELDS, post) }
        lk_set_data(c, CURLOPT_WRITEDATA, Unmanaged.passUnretained(pot).toOpaque())
        lk_set_call(c, CURLOPT_WRITEFUNCTION) { from, size, count, me in
            let p = Unmanaged<Pot>.fromOpaque(me!).takeUnretainedValue()
            guard p.data.count + size * count <= p.most else { return 0 }
            from!.withMemoryRebound(to: UInt8.self, capacity: size * count) { p.data.append($0, count: size * count) }
            return size * count
        }
        return withExtendedLifetime(pot) { curl_easy_perform(c) } == CURLE_OK ? pot.data : nil
    }
    /// The server that takes the mail of a domain.
    static func mailServer(_ domain: String) -> String? {
        var name = [CChar](repeating: 0, count: 1100)
        return lk_mail_server(domain, &name, 1100) == 1 ? String(cString: name).lowercased() : nil
    }
}
