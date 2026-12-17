import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

/// Notes kept with mail accounts, as Apple's Notes does: each note is a message in the account's
/// “Notes” folder, written as a page, and folders in it are folders of notes. A changed note is
/// written anew and the old message removed, since messages cannot change.
final class Sync {
    static let shared = Sync()
    /// The accounts of Mail, which keeps their passwords in the keyring.
    private struct MailAccounts: Codable, Equatable { var accounts: [MailAccount] = [] }
    private let mail = SettingsStore<MailAccounts>("mail", initial: .init())
    var all: [MailAccount] { mail.settings.accounts.filter(\.isOn) }
    /// Those whose notes are shown here.
    var accounts: [MailAccount] { all.filter { NotesSettings.now.synced.contains($0.id) } }
    func account(_ id: String?) -> MailAccount? { all.first { $0.id == id } }
    /// What went wrong last with each account.
    private(set) var problems: [String: String] = [:]
    private var running: Set<String> = [], again: Set<String> = []
    private var timer: EventLoop.Timer?, soon: EventLoop.Timer?
    static let messageType = "com.apple.mail-note" // never shown

    private init() {
        mail.onChange = { [weak self] in self?.start(); NotesWindow.current?.refresh(); SettingsWindow.refresh() }
    }
    func start() {
        timer?.cancel()
        timer = Application.shared.loop.schedule(after: 180) { [weak self] in self?.start() }
        for a in accounts { run(a) }
    }
    /// After a change here, shortly.
    func changed() {
        guard !accounts.isEmpty else { return }
        soon?.cancel()
        soon = Application.shared.loop.schedule(after: 3) { [weak self] in guard let self else { return }; for a in accounts { run(a) } }
    }
    var isBusy: Bool { !running.isEmpty }

    // MARK: Folders of an account

    /// The folder of the account that stands for its “Notes” folder; made here if it is not there yet.
    func root(of account: String) -> Folder {
        let lib = Library.shared
        if let f = lib.folders.first(where: { $0.account == account && $0.parent == nil && !$0.isSmart }) { return f }
        let f = Folder(id: "imap:" + account, name: tr("Notes"), account: account)
        lib.put(f)
        return f
    }

    // MARK: A round

    /// What is known here before a round, for the thread that speaks with the server.
    private struct Plan {
        struct Out { var id: String, path: String, data: Data, old: (path: String, uid: Int)?, modified: Date }
        var account: MailAccount
        var folders: [(id: String, path: String?, name: String, parent: String?)]
        var known: [String: String] = [:]           // "path\nuid" → note
        var outgoing: [Out] = []
        var erase: [(path: String, uid: Int)] = []
        var erased: [String] = []
        var dirty: Set<String> = []
    }
    /// What the server said.
    private struct Result {
        struct In { var id: String, path: String, uid: Int, created: Date, modified: Date, body: NoteBody?, title: String }
        var made: [String: String] = [:]            // folder → path
        var serverFolders: [(path: String, name: String, parent: String?)] = []
        var root = ""
        var incoming: [In] = []
        var present: Set<String> = []               // "path\nuid" seen
        var uploaded: [(id: String, path: String, uid: Int?, modified: Date)] = []
        var erasedDone: [String] = []
        var problem: String?
    }

    private func run(_ a: MailAccount) {
        guard !running.contains(a.id) else { again.insert(a.id); return }
        let plan = makePlan(a)
        running.insert(a.id)
        Library.shared.changed()
        Application.shared.loop.inBackground({ Self.talk(plan) }) { [weak self] result in
            guard let self else { return }
            running.remove(a.id)
            apply(result, plan)
            if again.remove(a.id) != nil { run(a) }
        }
    }

    private func makePlan(_ a: MailAccount) -> Plan {
        let lib = Library.shared
        _ = root(of: a.id)
        let folders = lib.folders(of: a.id).map { (id: $0.folder.id, path: $0.folder.remote, name: $0.folder.name, parent: $0.folder.parent) }
        var plan = Plan(account: a, folders: folders)
        let paths = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.path) })
        for n in lib.notes.values where lib.account(of: n) == a.id {
            let old = n.remote.flatMap(Self.key)
            if let r = n.remote { plan.known[r] = n.id }
            if n.isDirty { plan.dirty.insert(n.id) }
            if n.deleted != nil {
                if let old { plan.erase.append(old) }
                continue
            }
            guard !n.isLocked else { continue }
            let path = paths[n.folder] ?? nil
            // New here, changed here, or moved to another folder.
            if n.remote == nil || n.isDirty || (path != nil && old?.path != path), let body = lib.body(n.id) {
                plan.outgoing.append(Plan.Out(id: n.id, path: path ?? "", data: Self.message(n, body, a), old: old, modified: n.modified))
            }
        }
        for entry in Erased.list where entry.hasPrefix(a.id + " ") {
            plan.erased.append(entry)
        }
        return plan
    }
    /// "path\nuid" for a message.
    static func key(_ remote: String) -> (path: String, uid: Int)? {
        let parts = remote.split(separator: "\n", omittingEmptySubsequences: false)
        guard parts.count >= 2, let uid = Int(parts[1]) else { return nil }
        return (String(parts[0]), uid)
    }

    /// Speaks with the server; on a thread of its own.
    private static func talk(_ plan: Plan) -> Result {
        var r = Result()
        // The keyring is asked here, as it may take a while.
        guard let password = Keyring.password(of: "mail:" + plan.account.id) else {
            r.problem = tr("The password of this account is not known. Add the account in Mail again.")
            return r
        }
        do {
            let wire = try CurlWire(plan.account.imap, password: password)
            let imap = try Imap(wire)
            defer { imap.close() }
            let boxes = try imap.boxes()
            // The folder for notes, at the top.
            var root = boxes.first { $0.name.caseInsensitiveCompare("Notes") == .orderedSame && !$0.path.contains($0.delimiter.isEmpty ? "\u{0}" : $0.delimiter) }  // never shown
            if root == nil {
                try imap.create("Notes")  // never shown
                root = try imap.boxes().first { $0.path == "Notes" }
            }
            guard let top = root else { throw MailProblem(.other, tr("The folder for notes could not be made.")) }
            r.root = top.path
            let d = top.delimiter
            var all = boxes.filter { $0.path == top.path || (!d.isEmpty && $0.path.hasPrefix(top.path + d)) }.filter(\.isSelectable).map(\.path)
            r.serverFolders = boxes.filter { all.contains($0.path) }.map { b in
                let parent = d.isEmpty || b.path == top.path ? nil : b.path.components(separatedBy: d).dropLast().joined(separator: d)
                return (b.path, b.name, parent)
            }
            // Folders made here go there too.
            var paths: [String: String] = [:]
            for f in plan.folders { if let p = f.path { paths[f.id] = p } }
            if let rootID = plan.folders.first(where: { $0.parent == nil })?.id, paths[rootID] == nil { paths[rootID] = top.path; r.made[rootID] = top.path }
            for f in plan.folders where paths[f.id] == nil {
                guard let parent = f.parent, let at = paths[parent] else { continue }
                let path = at + d + UTF7.encode(f.name.replacingOccurrences(of: d, with: "-"))
                if !all.contains(path) { try imap.create(path) }
                paths[f.id] = path
                r.made[f.id] = path
                all.append(path)
                r.serverFolders.append((path, f.name, at))
            }
            // What was removed here goes from the server too.
            var gone: [String: [Int]] = [:]
            for e in plan.erase { gone[e.path, default: []].append(e.uid) }
            for entry in plan.erased {
                let rest = entry.dropFirst(plan.account.id.count + 1)
                if let k = key(String(rest)) { gone[k.path, default: []].append(k.uid) }
            }
            // Those written here replace what was there.
            var replacing: Set<String> = []
            for out in plan.outgoing {
                let path = out.path.isEmpty ? (paths[plan.folders.first { $0.parent == nil }?.id ?? ""] ?? top.path) : out.path
                let uid = try imap.append(out.data, to: path, flags: [.seen])
                r.uploaded.append((out.id, path, uid, out.modified))
                replacing.insert(out.id)
                if let old = out.old { gone[old.path, default: []].append(old.uid) }
            }
            for (path, uids) in gone where !uids.isEmpty {
                guard (try? imap.select(path)) != nil else { continue }
                try imap.erase(uids)
            }
            r.erasedDone = plan.erased
            // What is there now.
            for path in all {
                guard (try? imap.select(path)) != nil else { continue }
                let uids = try imap.ids()
                var new: [Int] = []
                for uid in uids {
                    let k = path + "\n" + String(uid)
                    r.present.insert(k)
                    if plan.known[k] == nil { new.append(uid) }
                }
                // Uploaded just now, with no number given back: read again, and known by their identifier.
                for chunk in stride(from: 0, to: new.count, by: 50) {
                    try imap.messages(Array(new[chunk..<min(new.count, chunk + 50)])) { item in
                        guard let data = item.data else { return }
                        let m = Message(data)
                        guard let id = m.head("x-universally-unique-identifier")?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return }
                        // One of ours that was just replaced is not read back.
                        if replacing.contains(id) || replacing.contains(id.uppercased()) {
                            if !r.uploaded.contains(where: { $0.id == id && $0.uid != nil && $0.path == path }) {
                                if let i = r.uploaded.firstIndex(where: { $0.id == id && $0.uid == nil }) { r.uploaded[i].uid = item.uid; r.uploaded[i].path = path }
                            }
                            return
                        }
                        let created = m.head("x-mail-created-date").flatMap(MailDate.read) ?? m.date ?? Date()
                        r.incoming.append(Result.In(id: id, path: path, uid: item.uid, created: created, modified: m.date ?? created, body: read(m), title: m.subject))
                    }
                }
            }
        } catch let p as MailProblem {
            r.problem = p.message
        } catch {
            r.problem = tr("The server could not be reached.")
        }
        return r
    }

    private func apply(_ r: Result, _ plan: Plan) {
        let lib = Library.shared, a = plan.account
        if problems[a.id] != r.problem { problems[a.id] = r.problem; SettingsWindow.refresh() }
        defer { lib.changed(); NotesWindow.current?.refresh() }
        if r.problem != nil && r.uploaded.isEmpty && r.incoming.isEmpty { return }
        // Folders.
        for (id, path) in r.made { if var f = lib.folder(id) { f.remote = path; lib.put(f) } }
        let rootID = root(of: a.id).id
        if var f = lib.folder(rootID), f.remote == nil, !r.root.isEmpty { f.remote = r.root; lib.put(f) }
        func folder(_ path: String) -> String? { lib.folders.first { $0.account == a.id && $0.remote == path }?.id }
        for s in r.serverFolders.sorted(by: { $0.path.count < $1.path.count }) where folder(s.path) == nil {
            lib.put(Folder(id: UUID().uuidString, name: s.name, account: a.id, parent: s.parent.flatMap(folder) ?? rootID, remote: s.path))
        }
        // Written there.
        for u in r.uploaded {
            guard var n = lib.notes[u.id] else { continue }
            n.remote = u.uid.map { u.path + "\n" + String($0) }
            if n.modified == u.modified { n.isDirty = false }
            if let f = folder(u.path), n.folder != f, n.deleted == nil { n.folder = f }
            lib.save(n, touches: false)
        }
        // Removed there.
        for (k, id) in plan.known where !r.present.contains(k) && r.problem == nil {
            guard var n = lib.notes[id], n.remote == k, !n.isDirty else { continue }
            // Moved to another folder there: it comes again below.
            if r.incoming.contains(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) { continue }
            n.remote = nil
            if n.deleted == nil { n.deleted = Date() }
            lib.save(n, touches: false)
        }
        for (k, id) in plan.known where !r.present.contains(k) { if var n = lib.notes[id], n.deleted != nil, n.remote == k { n.remote = nil; lib.save(n, touches: false) } }
        // Come from there.
        for i in r.incoming {
            let id = lib.notes[i.id] != nil ? i.id : lib.notes.keys.first { $0.caseInsensitiveCompare(i.id) == .orderedSame } ?? i.id
            let target = folder(i.path) ?? rootID
            if var n = lib.notes[id] {
                // What was written here and not sent yet wins, and an older copy changes nothing.
                if n.isDirty { continue }
                if let k = n.remote, k != i.path + "\n" + String(i.uid), r.present.contains(k), i.modified <= n.modified { continue }
                n.remote = i.path + "\n" + String(i.uid)
                n.folder = target
                n.deleted = nil
                n.modified = i.modified
                lib.save(n, body: i.body ?? NoteBody(), touches: false)
            } else {
                var n = Note(id: id, folder: target)
                (n.created, n.modified, n.remote) = (i.created, i.modified, i.path + "\n" + String(i.uid))
                lib.save(n, body: i.body ?? Formats.read(plain: i.title), touches: false)
            }
        }
        Erased.done(r.erasedDone)
        NotesWindow.current?.editor.refreshFromLibrary()
    }

    // MARK: Messages

    /// A note as Apple's Notes writes it to a mail server.
    static func message(_ n: Note, _ body: NoteBody, _ a: MailAccount) -> Data {
        var files: [(cid: String, a: Attachment, data: Data)] = []
        let html = Formats.html(body, title: n.title) { id, att in
            guard att.kind != .table, let data = Lock.data(id, in: body) else { return nil }
            files.append((id, att, data))
            return "cid:" + id
        }
        let boundary = "Larkspur-" + UUID().uuidString
        var heads = [
            "From: " + (a.name.isEmpty ? a.email : HeadWords.encode(a.name) + " <" + a.email + ">"),  // never shown
            "X-Uniform-Type-Identifier: " + messageType,
            "X-Universally-Unique-Identifier: " + n.id,
            "X-Mail-Created-Date: " + MailDate.write(n.created),
            "Date: " + MailDate.write(n.modified),  // never shown
            "Subject: " + HeadWords.encode(n.title.isEmpty ? tr("New Note") : n.title),  // never shown
            "Mime-Version: 1.0 (Larkspur Notes)",  // never shown
        ]
        var out = ""
        if files.isEmpty {
            heads += ["Content-Type: text/html; charset=utf-8", "Content-Transfer-Encoding: base64"]  // never shown
            out = heads.joined(separator: "\r\n") + "\r\n\r\n" + Coding.toBase64(Data(html.utf8))
        } else {
            heads.append("Content-Type: multipart/related; type=\"text/html\"; boundary=\"\(boundary)\"")  // never shown
            out = heads.joined(separator: "\r\n") + "\r\n\r\n--" + boundary + "\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" + Coding.toBase64(Data(html.utf8))  // never shown
            for f in files {
                let name = f.a.name.isEmpty ? "Attachment" : f.a.name, type = f.a.kind == .picture ? (f.a.type.contains("/") ? f.a.type : "image/" + ((name as NSString).pathExtension.isEmpty ? "png" : (name as NSString).pathExtension.lowercased())) : "application/octet-stream"  // never shown
                out += "--" + boundary + "\r\nContent-Type: \(type); name=\"\(HeadWords.encode(name))\"\r\nContent-Disposition: inline; filename=\"\(HeadWords.encode(name))\"\r\nContent-ID: <\(f.cid)>\r\nContent-Transfer-Encoding: base64\r\n\r\n" + Coding.toBase64(f.data)  // never shown
            }
            out += "--" + boundary + "--\r\n"
        }
        return Data(out.utf8)
    }
    /// What a message of a note says.
    static func read(_ m: Message) -> NoteBody? {
        var html: Part?, plain: Part?, byID: [String: Part] = [:]
        func walk(_ p: Part) {
            if !p.children.isEmpty { p.children.forEach(walk); return }
            if let cid = p.contentID { byID[cid] = p }
            if p.type == "text/html", html == nil, p.contentID == nil { html = p } else if p.type == "text/plain", plain == nil { plain = p }
        }
        walk(m.root)
        if let html {
            return Formats.read(html: html.text) { src in
                let cid = src.lowercased().hasPrefix("cid:") ? String(src.dropFirst(4)) : src
                return byID[cid].map { ($0.data, $0.fileName) }
            }
        }
        return plain.map { Formats.read(plain: $0.text) }
    }
}
