import Foundation
import Testing
@testable import LarkspurMail

private func m(_ lines: String) -> Message { Message(Data(lines.replacingOccurrences(of: "\n", with: "\r\n").utf8)) }
private let sample = """
From: =?utf-8?Q?J=C3=BCrgen_M=C3=BCller?= <juergen@example.org>
To: "Doe, John" <john@example.org>, Team: a@x.org, b@x.org;
Subject: =?ISO-8859-1?Q?Gr=FC=DFe?= =?ISO-8859-1?B?IGF1cyA=?= Wien
 im Winter
Date: Tue, 1 Dec 2026 14:05:09 +0100 (CET)
Message-ID: <abc@example.org>
References: <one@x> <two@x>
Content-Type: multipart/mixed; boundary="a b"

Preamble
--a b
Content-Type: multipart/related; boundary=inner

--inner
Content-Type: multipart/alternative; boundary=alt

--alt
Content-Type: text/plain; charset=iso-8859-1
Content-Transfer-Encoding: quoted-printable

Gr=FC=DFe =
und mehr
--alt
Content-Type: text/html; charset=utf-8

<html><head><title>t</title></head><body><p>Grüße <b>und</b> mehr</p><blockquote>alt<br>neu</blockquote><img src="cid:pic@x"></body></html>
--alt--
--inner
Content-Type: image/png
Content-ID: <pic@x>
Content-Transfer-Encoding: base64

iVBORw0K
--inner--
--a b
Content-Type: application/pdf; name*0*=utf-8''M%C3%BC; name*1=ll.pdf
Content-Disposition: attachment
Content-Transfer-Encoding: base64

JVBE
Rg==
--a b--
"""

@Suite struct Messages {
    @Test func reads() {
        let x = m(sample)
        #expect(x.from == Address(name: "Jürgen Müller", email: "juergen@example.org"))
        #expect(x.to.map(\.email) == ["john@example.org", "a@x.org", "b@x.org"] && x.to[0].name == "Doe, John")
        #expect(x.subject == "Grüße aus Wien im Winter" && x.id == "abc@example.org" && x.references == ["one@x", "two@x"])
        #expect(x.date == Date(timeIntervalSince1970: 1_796_130_309))
        #expect(x.bodies.map(\.type) == ["text/html"] && x.inline["pic@x"]?.data.count == 6)
        #expect(x.files.map(\.fileName) == ["Müll.pdf"] && x.files[0].data == Data("%PDF".utf8))
        #expect(x.text == "Grüße und mehr\n\n> alt\n> neu" && x.preview == "Grüße und mehr")
    }
    @Test func words() {
        #expect(HeadWords.decode("a =?utf-8?B?w7w=?= =?bogus") == "a ü =?bogus" && HeadWords.decode("=?utf-8?Q?=C3?= =?utf-8?Q?=BC?=") == "ü")
        let long = String(repeating: "Wörter und 🌲 ", count: 12).trimmingCharacters(in: .whitespaces)
        #expect(HeadWords.decode(HeadWords.encode(long).replacingOccurrences(of: "\r\n", with: "")) == long)
        #expect(HeadWords.encode(long).components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 76 })
        #expect(HeadWords.encode("a\nBcc: x@y") == "a Bcc: x@y")
        #expect(Subject.base("Re: AW: Re[2]: Fwd: Hello: you") == "Hello: you" && Subject.base("Report: all") == "Report: all")
        #expect(Address.list("jane@x.org (Jane)")[0] == Address(name: "Jane", email: "jane@x.org") && Address.list("").isEmpty)
        #expect(Address(name: "Doe, J", email: "j@x.org").text == "\"Doe, J\" <j@x.org>" && !Address(email: "a b@x.org").isValid && !Address(email: "a@x.org>\r\nRCPT").isValid && Address(email: "a+b@x.org").isValid)
        #expect(MailDate.read("1 Jan 70 00:00:00 GMT") == Date(timeIntervalSince1970: 0) && MailDate.read("17-Jul-1996 02:44:25 -0700") == Date(timeIntervalSince1970: 837_596_665) && MailDate.read("nonsense") == nil)
        let zone = TimeZone(secondsFromGMT: -34200)!
        #expect(MailDate.write(Date(timeIntervalSince1970: 1e9), zone: zone) == "Sat, 8 Sep 2001 16:16:40 -0930" && MailDate.read("Sat, 8 Sep 2001 16:16:40 -0930") == Date(timeIntervalSince1970: 1e9))
        #expect(UTF7.decode("Entw&APw-rfe &- mehr") == "Entwürfe & mehr" && UTF7.encode("Entwürfe & 日本") == "Entw&APw-rfe &- &ZeVnLA-" && UTF7.decode(UTF7.encode("🌲/x")) == "🌲/x")
        #expect(Part.safe("../../.bashrc") == "bashrc" && Part.safe("a\\b\u{202E}gpj.exe") == "bgpj.exe" && Part.safe("") == "Attachment")
    }
    @Test func writes() {
        var d = Draft()
        (d.from, d.to, d.bcc, d.subject, d.id) = (Address(name: "Ägidius", email: "a@x.org"), [Address(name: "B", email: "b@x.org")], [Address(email: "hidden@x.org")], "Grüße 🌲", "1@x")
        d.text = "Hallo,\n.\nFrom here on = \n" + String(repeating: "lang ", count: 60) + "Ende"
        d.files = [.init(name: "Müll \"x\".pdf", type: "application/pdf", data: Data((0..<300).map { UInt8($0 & 255) }))]
        (d.answers, d.references) = ("0@x", ["0@x"])
        let data = d.data(showsHidden: true), x = Message(data)
        #expect(x.from == d.from && x.to == d.to && x.bcc == d.bcc && x.subject == d.subject && x.text == d.text && x.references == ["0@x"])
        #expect(x.files.count == 1 && x.files[0].data == d.files[0].data && x.files[0].fileName == d.files[0].name)
        #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n").allSatisfy { $0.utf8.count < 79 && $0 != "." })
        let out = String(decoding: Engine.withoutHidden(data), as: UTF8.self)
        #expect(!out.contains("hidden@") && out.contains("Subject:") && Message(Data(out.utf8)).text == d.text)
        #expect(Draft(x).text == d.text && Draft(x).answers == "0@x")
        d.subject = "x\r\nBcc: evil@x.org"
        #expect(Message(d.data(showsHidden: false)).bcc.isEmpty)
    }
    @Test func answers() {
        let x = m(sample), a = Draft.answer(x, toAll: true, mine: ["JOHN@example.org"], intro: "On Monday, J wrote:")
        #expect(a.to.map(\.email) == ["juergen@example.org", "a@x.org", "b@x.org"] && a.subject == "Re: Grüße aus Wien im Winter" && a.answers == x.id && a.references == ["one@x", "two@x", x.id])
        #expect(a.text == "\n\nOn Monday, J wrote:\n\n> Grüße und mehr\n>\n>> alt\n>> neu\n")
        #expect(Draft.answer(x, toAll: false, mine: ["juergen@example.org"], intro: "").to.count == 3 && Draft.forward(x, dateText: "today").files.count == 1)
        #expect(PlainText.page("> a\n>> b <i>\nsee www.x.org/a. or (http://y.org) me@x.org") == "<div style=\"white-space:pre-wrap\"><blockquote type=cite><div>a</div><blockquote type=cite><div>b &lt;i&gt;</div></blockquote></blockquote><div>see <a href=\"http://www.x.org/a\">www.x.org/a</a>. or (<a href=\"http://y.org\">http://y.org</a>) <a href=\"mailto:me@x.org\">me@x.org</a></div></div>")
    }
    @Test func survives() {
        var r: UInt64 = 5
        func next(_ n: Int) -> Int { r = r &* 6364136223846793005 &+ 1442695040888963407; return Int(r >> 33) % n }
        let whole = [UInt8](sample.utf8)
        for _ in 0..<600 {
            var d = whole
            for _ in 0..<8 { switch next(3) { case 0: d[next(d.count)] = UInt8(next(256)); case 1: d.remove(at: next(d.count)); default: d.insert(contentsOf: Array("--alt\r\n".utf8), at: next(d.count)) } }
            let x = Message(Data(d.prefix(next(2) == 0 ? next(d.count) : d.count)))
            _ = (x.subject, x.text, x.files.map(\.fileName), x.preview, x.date)
        }
        let deep = String(repeating: "Content-Type: multipart/mixed; boundary=a\n\n--a\n", count: 3000)
        #expect(m(deep).files.isEmpty)
    }
}

/// Says what was written down for it.
private final class Script: Wire {
    var rest: Data, sent = ""
    init(_ s: String) { rest = Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }
    func send(_ d: Data) { sent += String(decoding: d, as: UTF8.self) }
    func receive(within s: Double) throws -> Data? { guard !rest.isEmpty else { throw MailProblem(.offline, "over") }; let n = min(7, rest.count); defer { rest = Data(rest.dropFirst(n)) }; return Data(rest.prefix(n)) }
    func close() {}
}
@Suite struct Servers {
    @Test func speaks() throws {
        let w = Script("""
        * CAPABILITY IMAP4rev1 IDLE MOVE UIDPLUS
        L1 OK done
        * LIST (\\HasNoChildren) "/" INBOX
        * LIST (\\HasNoChildren) "/" {11}
        Sent Items!
        * LIST (\\Noselect) "/" "a \\"b\\""
        L2 OK done
        * 3 EXISTS
        * OK [UIDVALIDITY 7] x
        * OK [UIDNEXT 12] x
        L3 OK [READ-WRITE] done
        * 1 FETCH (UID 5 FLAGS (\\Seen $Forwarded) INTERNALDATE "17-Jul-1996 02:44:25 -0700" RFC822.SIZE 99 BODYSTRUCTURE (("TEXT" "PLAIN" NIL NIL NIL "7BIT" 1 1 NIL NIL NIL)("APPLICATION" "PDF" NIL NIL NIL "BASE64" 9 NIL ("ATTACHMENT" ("FILENAME" "x.pdf")) NIL) "MIXED" ("BOUNDARY" "a")) BODY[HEADER.FIELDS (DATE FROM)] {9}
        From: a

         X-Y (1 2))
        * 4 EXISTS
        L4 OK done
        * OK [COPYUID 1 5,7:8 20:22] x
        L5 OK done
        + go on
        L6 OK [APPENDUID 1 33] done
        L7 NO [OVERQUOTA] Full
        """ + "\n")
        let i = try Imap(w), boxes = try i.boxes()
        #expect(boxes.map(\.path) == ["INBOX", "Sent Items!", "a \"b\""] && boxes[0].role == .inbox && !boxes[2].isSelectable)
        let s = try i.select("INBOX")
        #expect(s.validity == 7 && s.next == 12 && s.messages == 3)
        var got: [Imap.Item] = []
        try i.heads([5, 7, 8, 9]) { got.append($0) }
        #expect(got.count == 1 && got[0].uid == 5 && got[0].flags == [.seen, .forwarded] && got[0].size == 99 && got[0].hasFiles && got[0].data == Data("From: a\r\n".utf8) && i.exists == 4 && w.sent.contains("UID FETCH 5,7:9 ("))
        #expect(try i.move([5, 7, 8], to: "Sent") == [5: 20, 7: 21, 8: 22])
        #expect(try i.append(Data("x\r\ny".utf8), to: "Sent", flags: [.seen]) == 33 && w.sent.contains("(\\Seen) {4}\r\nx\r\ny\r\n"))
        #expect(throws: MailProblem(.refused, "The server says: Full")) { try i.rest() }
        #expect(throws: MailProblem.self) { try i.rest() }
    }
    @Test func finds() {
        let f = Finder.read("<?xml version=\"1.0\"?><clientConfig><emailProvider id=\"x\"><displayShortName>X</displayShortName><incomingServer type=\"pop3\"><hostname>p</hostname></incomingServer><incomingServer type=\"imap\"><hostname>i.x.org</hostname><port>993</port><socketType>SSL</socketType><username>%EMAILLOCALPART%</username></incomingServer><outgoingServer type=\"smtp\"><hostname>s.x.org</hostname><port>587</port><socketType>STARTTLS</socketType><username>%EMAILADDRESS%</username></outgoingServer></emailProvider></clientConfig>", "me@x.org")
        #expect(f?.0 == Server(host: "i.x.org", port: 993, safety: .tls, user: "me") && f?.1 == Server(host: "s.x.org", port: 587, safety: .startTLS, user: "me@x.org") && f?.2 == "X")
        #expect(Finder.read("<incomingServer type=\"imap\"><hostname>i</hostname><port>143</port><socketType>plain</socketType></incomingServer>", "me@x.org") == nil)
        #expect(Finder.service("A@GMAIL.com")?.title == "Google")
    }
}

@Suite struct Keeping {
    private func store() -> Store { Store(NSTemporaryDirectory() + "/mail-\(UUID().uuidString)")! }
    private func letter(_ id: String, _ subject: String, refs: [String] = [], day: Int = 1, from: String = "Jane <jane@x.org>", text: String = "Text") -> Message {
        m("From: \(from)\nTo: me@x.org\nSubject: \(subject)\nMessage-ID: <\(id)>\n" + (refs.isEmpty ? "" : "References: \(refs.map { "<\($0)>" }.joined(separator: " "))\n") + "Date: \(day) Dec 2026 10:00:00 +0000\n\n\(text)")
    }
    private func boxes(_ s: Store) -> [Role: Box] {
        s.setBoxes([ImapBox(path: "INBOX", name: "INBOX", delimiter: "/", role: .inbox, isSelectable: true), ImapBox(path: "Trash", name: "Trash", delimiter: "/", role: .trash, isSelectable: true), ImapBox(path: "Archive", name: "Archive", delimiter: "/", role: .archive, isSelectable: true)], "A")
        return Dictionary(uniqueKeysWithValues: s.boxes("A").map { ($0.role, $0) })
    }
    private func add(_ s: Store, _ m: Message, _ b: Box, _ uid: Int, _ f: Flags = []) -> Int { s.add(m, box: b, uid: uid, flags: f, date: nil, size: 10, hasFiles: false).id }
    @Test func conversations() {
        let s = store(), b = boxes(s), inbox = b[.inbox]!
        // The answer comes before what it answers; a third one joins two.
        let second = add(s, letter("2@x", "Re: Trees", refs: ["1@x"], day: 2, from: "Ben <ben@x.org>"), inbox, 2)
        let first = add(s, letter("1@x", "Trees"), inbox, 1, [.seen])
        let other = add(s, letter("9@x", "Other thing", day: 3), inbox, 3)
        #expect(s.letter(first)!.thread == s.letter(second)!.thread && s.letter(other)!.thread != s.letter(first)!.thread)
        var c = s.conversations([inbox.id])
        #expect(c.map(\.letter.id) == [other, second] && c[1].count == 2 && c[1].unread == 1 && c[1].names == ["Ben", "Jane"])
        _ = add(s, letter("10@x", "Both", refs: ["9@x", "2@x"], day: 4), inbox, 4)
        c = s.conversations([inbox.id])
        #expect(c.count == 1 && c[0].count == 4)
        // Without references, by the subject.
        _ = add(s, letter("20@x", "Dinner plans", day: 5), inbox, 5); _ = add(s, letter("21@x", "AW: Dinner plans", day: 6), inbox, 6)
        #expect(s.conversations([inbox.id]).first!.count == 2)
        #expect(s.add(letter("20@x", "Dinner plans", day: 5), box: inbox, uid: 5, flags: [], date: nil, size: 1, hasFiles: false).isNew == false)
        s.setBody(other, Data("From: J\r\nSubject: Other\r\n\r\nThe größte xylophone".utf8), isWhole: true)
        #expect(s.conversations([inbox.id], words: "xylo GROSSTE").isEmpty && s.conversations([inbox.id], words: "xylo größ").count == 1 && s.conversations([inbox.id], words: "from:ben").count == 1 && s.conversations([inbox.id], words: "\"* (").isEmpty)
        #expect(s.people("b").map(\.email) == ["ben@x.org"] && s.message(other)!.text == "The größte xylophone")
        s.removeAccount("A")
        #expect(s.boxes().isEmpty && s.message(other) == nil)
    }
    @Test func offline() {
        let s = store(), b = boxes(s), inbox = b[.inbox]!, trash = b[.trash]!, archive = b[.archive]!
        let id = add(s, letter("1@x", "Trees"), inbox, 7)
        func now() -> Letter { s.letter(id)! }
        s.mark(now(), .seen, true, "A")
        s.move([now()], to: trash)
        #expect(now().box == trash.id && now().uid < 0 && s.jobs("A").map(\.kind) == [.flag, .move])
        s.move([now()], to: archive)
        #expect(s.jobs("A").map(\.value).last == "7\u{1}INBOX\u{1}0\u{1}Archive" && s.jobs("A").count == 2)
        // Back again: nothing has to be moved.
        s.move([now()], to: inbox)
        #expect(now().uid == 7 && now().box == inbox.id && s.jobs("A").map(\.kind) == [.flag])
        // The server has it by itself before its number was told.
        s.move([now()], to: trash)
        let r = s.add(letter("1@x", "Trees"), box: trash, uid: 3, flags: [.seen], date: nil, size: 1, hasFiles: false)
        #expect(r.id == id && !r.isNew && now().uid == 3)
        s.erase([now()])
        #expect(s.letter(id) == nil && s.jobs("A").last?.kind == .erase && s.jobs("A").last?.value.hasPrefix("3\u{1}Trash") == true)
        let two = add(s, letter("2@x", "B"), inbox, 8)
        s.move([s.letter(two)!], to: trash)
        s.erase([s.letter(two)!])
        #expect(s.jobs("A").last?.value == "8\u{1}INBOX\u{1}0\u{1}" && s.jobs("A").last?.kind == .erase)
        let mine = s.keep(letter("3@x", "Draft").root.bytes.withUnsafeBufferPointer { Data($0) }, in: archive, flags: [.draft, .seen], tells: true)!
        #expect(s.letter(mine)!.body == 2 && s.jobs("A").last?.kind == .append)
        s.tidy(archive.id)
        #expect(s.letter(mine) != nil)
    }
    @Test func sorts() {
        func of(_ from: String, _ subject: String, _ heads: [String: String] = [:]) -> Category { Category.of(from: Address.list(from)[0], subject: subject, heads: { heads[$0] }) }
        #expect(of("Jane <jane@x.org>", "Lunch on Friday?") == .primary)
        #expect(of("Jane <jane@x.org>", "Re: the delivery of the sofa") == .primary)
        #expect(of("Shop <orders@shop.example>", "Your order #1234 has shipped") == .transactions)
        #expect(of("Bahn <noreply@bahn.example>", "Ihre Buchungsbestätigung") == .transactions)
        #expect(of("Shop <news@shop.example>", "40% off everything this weekend", ["list-unsubscribe": "<https://shop.example/u>"]) == .promotions)
        #expect(of("Club <club@lists.example>", "Minutes of the last meeting", ["list-id": "<club.lists.example>"]) == .updates)
        #expect(of("Git <notifications@git.example>", "New comment on your change") == .updates)
        #expect(of("Bank <noreply@bank.example>", "Your verification code is 123456") == .primary)
        let s = store(), inbox = boxes(s)[.inbox]!
        let friend = add(s, letter("c1@x", "Hello"), inbox, 1)
        let shop = add(s, m("From: Shop <deals@shop.example>\nList-Unsubscribe: <https://shop.example/u>\nSubject: Big sale now\nMessage-ID: <c2@x>\nDate: 2 Dec 2026 10:00:00 +0000\n\nBuy"), inbox, 2)
        #expect(s.conversations([inbox.id], category: .primary).map(\.letter.id) == [friend] && s.conversations([inbox.id], category: .promotions).map(\.letter.id) == [shop])
        #expect(s.unread(byCategory: [inbox.id]) == [.primary: 1, .promotions: 1])
        // The user knows better.
        s.setSender("DEALS@shop.example") { $0.category = .primary; $0.isVIP = true }
        #expect(s.conversations([inbox.id], category: .primary).count == 2 && s.conversations([inbox.id], onlyVIPs: true).map(\.letter.id) == [shop] && s.senders(vip: true) == ["deals@shop.example"])
        s.setSender("deals@shop.example") { $0 = Store.Sender() }
        #expect(s.senders(vip: true).isEmpty && s.category(of: s.letter(shop)!) == .promotions)
        s.remind("c1@x", "A", at: Date(timeIntervalSince1970: 5))
        #expect(s.reminders() == [Store.Reminder(messageID: "c1@x", account: "A", at: Date(timeIntervalSince1970: 5))])
        s.remind("c1@x", "A", at: nil)
        s.mute(s.letter(friend)!.thread, true)
        #expect(s.reminders().isEmpty && s.isMuted(s.letter(friend)!.thread))
    }
}
