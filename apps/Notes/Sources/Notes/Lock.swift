import CLock
import Foundation
@_spi(Shell) import LarkspurKit

/// Locked notes: one password for all of them, as on the Mac. What a locked note says is kept sealed
/// with AES-256-GCM, under a key made from the password; the key is held only while they are open.
///
/// Each note keeps the salt its key was made with. After the password is reset, notes locked with
/// the old one still open with it alone, and are sealed with the new one once they are opened.
enum Lock {
    /// The key of the password now, and those of older ones given since, by salt.
    private static var keys: [String: [UInt8]] = [:] { didSet { if keys.isEmpty != oldValue.isEmpty { Library.shared.changed() } } }
    private static let rounds = 310_000
    private static let check = Data("larkspur notes".utf8) // never shown
    /// Locked notes close again after this long without use.
    private static let lasts = 8.0 * 60
    private static var closing: EventLoop.Timer?

    private static var salt: String? { Library.shared.value("lock.salt") }
    static var hasPassword: Bool { salt != nil }
    /// Whether notes locked with the password now can be read.
    static var isOpen: Bool { salt.map { keys[$0] != nil } ?? false }
    static var hint: String { Library.shared.value("lock.hint") ?? "" }

    private static func derive(_ password: String, _ salt: [UInt8]) -> [UInt8]? {
        var key = [UInt8](repeating: 0, count: 32), bytes = Array(password.utf8)
        let ok = bytes.withUnsafeMutableBufferPointer { p in p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: p.count) { nl_derive($0, p.count, salt, salt.count, Int32(rounds), &key) } }
        return ok == 0 ? key : nil
    }
    private static func random(_ n: Int) -> [UInt8] { var b = [UInt8](repeating: 0, count: n); _ = nl_random(&b, n); return b }

    /// Sets the password the first time, or after a reset.
    static func setPassword(_ password: String, hint: String) {
        let new = random(16), name = Data(new).base64EncodedString()
        guard let k = derive(password, new) else { return }
        Library.shared.setValue("lock.salt", name)
        Library.shared.setValue("lock.check", raw(check, k))
        Library.shared.setValue("lock.hint", hint.isEmpty ? nil : hint)
        keys[name] = k
        used()
    }
    /// Opens the locked notes, if the password is right.
    @discardableResult static func open(_ password: String) -> Bool {
        guard let name = salt, let bytes = Data(base64Encoded: name), let k = derive(password, Array(bytes)),
              let sealed = Library.shared.value("lock.check"), unraw(sealed, k) == check else { return false }
        keys[name] = k
        used()
        return true
    }
    /// Opens one note that was locked with an older password.
    static func open(_ password: String, note id: String) -> Bool {
        guard let sealed = Library.shared.sealed(id), let (name, _) = split(sealed), let bytes = Data(base64Encoded: name), let k = derive(password, Array(bytes)),
              unseal(sealed, with: k) != nil else { return false }
        keys[name] = k
        used()
        return true
    }
    /// Whether a locked note was locked with an older password that is not given.
    static func needsOld(_ id: String) -> Bool {
        guard let sealed = Library.shared.sealed(id), let (name, _) = split(sealed) else { return false }
        return name != salt && keys[name] == nil
    }
    /// Whether what a locked note says can be read now.
    static func canRead(_ id: String) -> Bool {
        guard let sealed = Library.shared.sealed(id), let (name, _) = split(sealed) else { return false }
        return keys[name] != nil
    }
    static func close() { keys = [:]; closing?.cancel() }
    /// Keeps them open a while longer.
    static func used() {
        closing?.cancel()
        closing = Application.shared.loop.schedule(after: lasts) { close() }
    }
    /// A new password, which every note locked with the old one is sealed with again.
    static func change(from old: String, to new: String, hint: String) -> Bool {
        guard open(old), let name = salt, let k = keys[name] else { return false }
        var opened: [(Note, NoteBody)] = []
        for n in Library.shared.notes.values where n.isLocked {
            guard let sealed = Library.shared.sealed(n.id), split(sealed)?.0 == name else { continue }
            guard let body = body(n.id, with: k) else { return false }
            opened.append((n, body))
        }
        setPassword(new, hint: hint)
        for (n, body) in opened { save(n, body, touches: false) }
        return true
    }
    /// Forgets the password. Notes locked with it stay locked with it.
    static func forget() {
        for k in ["lock.salt", "lock.check", "lock.hint"] { Library.shared.setValue(k, nil) }
        close()
    }

    // MARK: Sealing

    /// Sealed: the salt of the key, a colon, then nonce, text and tag.
    private static func split(_ sealed: String) -> (String, String)? {
        guard let colon = sealed.firstIndex(of: ":") else { return nil }
        return (String(sealed[..<colon]), String(sealed[sealed.index(after: colon)...]))
    }
    private static func raw(_ data: Data, _ k: [UInt8]) -> String {
        var out = [UInt8](repeating: 0, count: data.count + 28)
        let ok = data.withUnsafeBytes { nl_seal(k, $0.bindMemory(to: UInt8.self).baseAddress, data.count, &out) }
        return ok == 0 ? Data(out).base64EncodedString() : ""
    }
    private static func unraw(_ text: String, _ k: [UInt8]) -> Data? {
        guard let data = Data(base64Encoded: text), data.count >= 28 else { return nil }
        var out = [UInt8](repeating: 0, count: data.count - 28)
        let ok = data.withUnsafeBytes { nl_open(k, $0.bindMemory(to: UInt8.self).baseAddress, data.count, &out) }
        return ok == 0 ? Data(out) : nil
    }
    /// Sealed with the password now if it is open, or else with the older key the note had.
    static func seal(_ data: Data, under old: String? = nil) -> String? {
        if let name = salt, let k = keys[name] { return name + ":" + raw(data, k) }
        if let old, let k = keys[old] { return old + ":" + raw(data, k) }
        return nil
    }
    static func unseal(_ sealed: String, with given: [UInt8]? = nil) -> Data? {
        guard let (name, rest) = split(sealed), let k = given ?? keys[name] else { return nil }
        return unraw(rest, k)
    }

    // MARK: Notes

    /// What a locked note says, while its password is given.
    static func body(_ id: String, with k: [UInt8]? = nil) -> NoteBody? {
        guard let sealed = Library.shared.sealed(id), let data = unseal(sealed, with: k) else { return nil }
        used()
        return try? JSONDecoder().decode(NoteBody.self, from: data)
    }
    /// Keeps a locked note: its pictures and files go into the sealed part, and the list shows only its title.
    static func save(_ n: Note, _ body: NoteBody, touches: Bool = true) {
        var body = body
        for (id, a) in body.attachments where a.kind != .table && a.data == nil {
            body.attachments[id]?.data = Library.shared.data(id)
            try? FileManager.default.removeItem(atPath: Library.file(id))
        }
        let old = Library.shared.sealed(n.id).flatMap(split)?.0
        guard let data = try? JSONEncoder().encode(body), let sealed = seal(data, under: old) else { return }
        var n = n
        n.isLocked = true
        Library.describe(&n, body)
        (n.snippet, n.picture, n.tags) = ("", nil, [])
        if touches { n.modified = Date() }
        Library.shared.save(n, sealed: sealed, touches: touches)
        used()
    }
    /// Locks a note that was open to all.
    static func lock(_ id: String) {
        guard isOpen, let n = Library.shared.notes[id], !n.isLocked, let body = Library.shared.body(id) else { return }
        save(n, body, touches: false)
    }
    /// Takes the lock off a note.
    static func unlock(_ id: String) {
        guard var n = Library.shared.notes[id], n.isLocked, var body = body(id) else { return }
        for (aid, a) in body.attachments { if let data = a.data { _ = FileManager.default.createFile(atPath: Library.file(aid), contents: data, attributes: [.posixPermissions: 0o600]); body.attachments[aid]?.data = nil } }
        n.isLocked = false
        Library.shared.save(n, body: body, touches: false)
    }
    /// The data of a picture or file in a note, locked or not.
    static func data(_ id: String, in body: NoteBody) -> Data? { body.attachments[id]?.data ?? Library.shared.data(id) }
}
