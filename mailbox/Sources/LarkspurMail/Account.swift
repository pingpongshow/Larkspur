import Foundation
import LarkspurPages

/// An account for mail. The password is kept in the keyring.
public struct MailAccount: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var title: String, name: String, email: String
    public var imap: Server, smtp: Server
    public var signature = "", isOn = true
    /// Some servers keep what is sent by themselves.
    public var keepsSent = true
    /// Other addresses that one gets mail at, and can write from.
    public var others: [String] = []
    public var address: Address { Address(name: name, email: email) }
    public var mine: Set<String> { Set(([email] + others).map { $0.lowercased() }) }
    public init(title: String, name: String, email: String, imap: Server, smtp: Server) { (self.title, self.name, self.email, self.imap, self.smtp) = (title, name, email, imap, smtp) }
    /// A file from another version may lack something.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        (title, name, email) = (try c.decode(String.self, forKey: .title), try c.decode(String.self, forKey: .name), try c.decode(String.self, forKey: .email))
        (imap, smtp) = (try c.decode(Server.self, forKey: .imap), try c.decode(Server.self, forKey: .smtp))
        signature = (try? c.decode(String.self, forKey: .signature)) ?? ""
        isOn = (try? c.decode(Bool.self, forKey: .isOn)) ?? true
        keepsSent = (try? c.decode(Bool.self, forKey: .keepsSent)) ?? true
        others = (try? c.decode([String].self, forKey: .others)) ?? []
    }
}

/// Finds out how to get to the mail of an address.
public enum Finder {
    public struct Service: Sendable {
        public var title: String, imap: String, smtp: String
        /// What has to be known before signing in.
        public var hint = ""
        /// They do not let other programs in with a password.
        public var isClosed = false
        var keepsSent = true, smtpPort = 465
    }
    private static let services: [(domains: [String], mx: String, Service)] = [
        (["gmail.com", "googlemail.com"], "google.com", Service(title: "Google", imap: "imap.gmail.com", smtp: "smtp.gmail.com", hint: "Google needs an app password here. Turn on 2-Step Verification, then make one at myaccount.google.com/apppasswords.", keepsSent: false)),
        (["icloud.com", "me.com", "mac.com"], "icloud.com", Service(title: "iCloud", imap: "imap.mail.me.com", smtp: "smtp.mail.me.com", hint: "Apple needs an app-specific password here, which you can make at account.apple.com. Your own password does not work.", smtpPort: 587)),
        (["outlook.com", "hotmail.com", "live.com", "msn.com"], "outlook.com", Service(title: "Microsoft", imap: "outlook.office365.com", smtp: "smtp-mail.outlook.com", hint: "Microsoft does not let other programs in with a password any more, so this account can’t be used in Mail yet.", isClosed: true, smtpPort: 587)),
        (["yahoo.com", "ymail.com", "yahoo.co.uk", "yahoo.de", "yahoo.fr"], "yahoodns.net", Service(title: "Yahoo", imap: "imap.mail.yahoo.com", smtp: "smtp.mail.yahoo.com", hint: "Yahoo needs an app password here, which you can make in the security settings of your account.")),
        (["aol.com"], "aol.com", Service(title: "AOL", imap: "imap.aol.com", smtp: "smtp.aol.com", hint: "AOL needs an app password here, which you can make in the security settings of your account.")),
        (["fastmail.com", "fastmail.fm"], "messagingengine.com", Service(title: "Fastmail", imap: "imap.fastmail.com", smtp: "smtp.fastmail.com", hint: "Fastmail needs an app password here, which you can make in its settings under Privacy & Security.")),
        (["gmx.de", "gmx.net", "gmx.at", "gmx.ch"], "gmx.net", Service(title: "GMX", imap: "imap.gmx.net", smtp: "mail.gmx.net", hint: "Other programs have to be allowed in the settings of GMX first, under POP3 & IMAP.")),
        (["gmx.com"], "gmx.com", Service(title: "GMX", imap: "imap.gmx.com", smtp: "mail.gmx.com", hint: "Other programs have to be allowed in the settings of GMX first, under POP3 & IMAP.")),
        (["web.de"], "web.de", Service(title: "WEB.DE", imap: "imap.web.de", smtp: "smtp.web.de", hint: "Other programs have to be allowed in the settings of WEB.DE first, under POP3/IMAP.", smtpPort: 587)),
        (["zoho.com"], "zoho.com", Service(title: "Zoho", imap: "imap.zoho.com", smtp: "smtp.zoho.com")),
        (["mailbox.org"], "mailbox.org", Service(title: "mailbox.org", imap: "imap.mailbox.org", smtp: "smtp.mailbox.org")),
        (["posteo.de", "posteo.net"], "posteo.de", Service(title: "Posteo", imap: "posteo.de", smtp: "posteo.de")),
    ]
    static func domain(_ email: String) -> String { email.split(separator: "@").last.map { $0.lowercased() } ?? "" }
    /// Known at once, without asking anybody.
    public static func service(_ email: String) -> Service? { let d = domain(email); return services.first { $0.domains.contains(d) }?.2 }
    /// Asks the domain itself, who takes its mail, and then the list of Thunderbird, which is told the domain only.
    /// Takes a while: not for the main thread.
    public static func find(_ email: String) -> [(imap: Server, smtp: Server, title: String, keepsSent: Bool, hint: String, isClosed: Bool)] {
        let d = domain(email)
        func made(_ s: Service) -> (Server, Server, String, Bool, String, Bool) {
            (Server(host: s.imap, port: 993, safety: .tls, user: email), Server(host: s.smtp, port: s.smtpPort, safety: s.smtpPort == 465 ? .tls : .startTLS, user: email), s.title, s.keepsSent, s.hint, s.isClosed)
        }
        if let s = service(email) { return [made(s)] }
        guard d.contains("."), d.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }) else { return [] }
        func ask(_ url: String) -> (Server, Server, String, Bool, String, Bool)? { Web.get(url, most: 200_000, seconds: 8).flatMap { read(String(decoding: $0, as: UTF8.self), email) } }
        if let f = ask("https://autoconfig.\(d)/mail/config-v1.1.xml") ?? ask("https://\(d)/.well-known/autoconfig/mail/config-v1.1.xml") { return [f] }
        let mx = Web.mailServer(d)
        if let mx, let s = services.first(where: { mx == $0.mx || mx.hasSuffix("." + $0.mx) || $0.mx == "google.com" && mx.hasSuffix(".googlemail.com") || $0.mx == "icloud.com" && mx.hasSuffix(".mail.icloud.com") }) { return [made(s.2)] }
        if let f = ask("https://autoconfig.thunderbird.net/v1.1/\(d)") { return [f] }
        if let mx, let f = ask("https://autoconfig.thunderbird.net/v1.1/" + mx.split(separator: ".").suffix(2).joined(separator: ".")) { return [f] }
        // Names that are usual. Only servers of the same domain with a valid certificate ever see the password.
        return [("imap.", "smtp."), ("mail.", "mail."), ("", "")].map { i, s in (Server(host: i + d, port: 993, safety: .tls, user: email), Server(host: s + d, port: 465, safety: .tls, user: email), d, true, "", false) }
    }
    /// What Thunderbird and others read (config-v1.1).
    static func read(_ xml: String, _ email: String) -> (Server, Server, String, Bool, String, Bool)? {
        let root = HTMLParser.parse(xml, isXML: true)
        func server(_ name: String, _ type: String) -> Server? {
            let all = root.all(name).filter { $0["type"]?.lowercased() == type }.compactMap { e -> Server? in
                func value(_ n: String) -> String { (e.first(n)?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                let safety: Server.Safety = ["SSL": .tls, "STARTTLS": .startTLS][value("sockettype").uppercased()] ?? .none
                guard safety != .none, !value("hostname").isEmpty, let port = Int(value("port")) else { return nil }
                let parts = email.split(separator: "@"), user = value("username").replacingOccurrences(of: "%EMAILADDRESS%", with: email).replacingOccurrences(of: "%EMAILLOCALPART%", with: String(parts.first ?? "")).replacingOccurrences(of: "%EMAILDOMAIN%", with: String(parts.last ?? ""))
                return Server(host: value("hostname"), port: port, safety: safety, user: user.isEmpty ? email : user)
            }
            return all.first { $0.safety == .tls } ?? all.first
        }
        guard let i = server("incomingserver", "imap"), let s = server("outgoingserver", "smtp") else { return nil }
        let title = (root.first("displayshortname")?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (i, s, title.isEmpty ? domain(email) : title, true, "", false)
    }
    /// Signs in to both, and returns what worked.
    public static func check(_ imap: Server, _ smtp: Server, password: String) throws -> (Server, Server) {
        func each(_ s: Server, _ ports: [(Int, Server.Safety)], _ go: (Server) throws -> Void) throws -> Server {
            var first: MailProblem?
            for (p, f) in ports {
                var t = s
                (t.port, t.safety) = (p, f)
                do { try go(t); return t } catch let e as MailProblem { if e.kind == .password { throw e }; if first == nil { first = e } }
            }
            throw first!
        }
        let i = try each(imap, [(imap.port, imap.safety)] + (imap.port == 993 ? [(143, .startTLS)] : [])) { let w = try Imap(CurlWire($0, password: password)); w.close() }
        let s = try each(smtp, [(smtp.port, smtp.safety)] + (smtp.port == 465 ? [(587, .startTLS)] : smtp.port == 587 ? [(465, .tls)] : [])) { try Smtp.check($0, password: password) }
        return (i, s)
    }
}
