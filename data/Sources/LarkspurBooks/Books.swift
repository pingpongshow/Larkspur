import Foundation
@_exported import LarkspurData
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// All calendars, lists and address books, as they are in their files.
public final class Books {
    public static let shared = Books()
    public private(set) var storage = Storage.standard
    public private(set) var all: [Book] = []
    public private(set) var hasLoaded = false
    private let observers = Observers()
    private var watches: [String: FolderWatch] = [:]
    private var isReading = false, again = false
    /// Counts what was written here, so that older news do not undo it.
    private var edits = 0

    private init() {
        do { try storage.prepare() } catch { FileHandle.standardError.write(Data("cannot prepare the books: \(error)\n".utf8)) }
        read()
    }
    public func observe(_ action: @escaping () -> Void) -> Observation { observers.add(action) }

    private func read() {
        guard !isReading else { again = true; return }
        isReading = true
        let (storage, old, edits) = (storage, all, edits)
        Application.shared.loop.inBackground({ storage.read(old) }) { [self] new in
            isReading = false
            if edits == self.edits {
                let isNew = new != all || !hasLoaded
                (all, hasLoaded) = (new, true)
                watch()
                if isNew { observers.tell() }
            } else { again = true }
            if again { again = false; read() }
        }
    }
    private func watch() {
        let wanted = Set([storage.root] + all.map { storage.folder($0.id) })
        for path in watches.keys where !wanted.contains(path) { watches[path] = nil }
        for path in wanted where watches[path] == nil { watches[path] = FolderWatch(path) { [unowned self] in read() } }
    }

    public func books(_ kind: BookInfo.Kind) -> [Book] { all.filter { $0.info.kinds.contains(kind) && !$0.info.isDeleted } }
    public subscript(_ id: String) -> Book? { all.first { $0.id == id } }

    // MARK: Undo

    private struct Change { var book: String, item: String, before: Item.Content?, after: Item.Content? }
    private struct Step { var title: String, changes: [Change] }
    private var past: [Step] = [], future: [Step] = [], open: [Change]?
    /// All that `body` changes is undone in one step, called this: "Delete Event".
    public func step(_ title: String, _ body: () -> Void) {
        guard open == nil else { return body() }
        open = []
        body()
        let changes = open!.filter { $0.before != $0.after }
        open = nil
        guard !changes.isEmpty else { return }
        past.append(Step(title: title, changes: changes))
        if past.count > 100 { past.removeFirst() }
        future = []
    }
    public var undoTitle: String? { past.last?.title }
    public var redoTitle: String? { future.last?.title }
    public func undo() { if let step = past.popLast() { together { for one in step.changes.reversed() { restore(one.before, one.item, in: one.book) } }; future.append(step) } }
    public func redo() { if let step = future.popLast() { together { for one in step.changes { restore(one.after, one.item, in: one.book) } }; past.append(step) } }
    private func note(_ book: String, _ item: String, _ after: Item.Content?) {
        guard open != nil else { return }
        open!.append(Change(book: book, item: item, before: self[book]?.items[item]?.content, after: after))
    }

    // MARK: Changing

    /// Writes, and shows it at once. A problem is told.
    private func write(_ body: () throws -> Void) {
        edits += 1
        do { try body() } catch {
            if isTogether { hasFailed = true; return }
            Alert("This can’t be saved.", message: "The disk may be full, or the folder of your calendars can’t be written to.", style: .warning).show()
        }
        if isTogether { return }
        observers.tell()
        read()
    }
    private var isTogether = false, hasFailed = false
    /// Many changes are told of once, at their end.
    public func together(_ body: () -> Void) {
        guard !isTogether else { return body() }
        (isTogether, hasFailed, storage.syncsEach) = (true, false, false)
        body()
        (isTogether, storage.syncsEach) = (false, true)
        Application.shared.loop.inBackground({ Storage.sync() }) { _ in }
        write { if hasFailed { throw CocoaError(.fileWriteUnknown) } }
    }
    private func change(_ book: String, _ body: (inout Book) -> Void) { if let i = all.firstIndex(where: { $0.id == book }) { body(&all[i]) } }

    @discardableResult
    public func save(_ entry: Entry, as name: String? = nil, in book: String) -> String {
        let name = name ?? Storage.name(entry.uid, ".ics")
        note(book, name, .entry(entry))
        change(book) { $0.items[name] = Item(name: name, .entry(entry)) }
        write { try storage.save(entry, as: name, in: book) }
        return name
    }
    @discardableResult
    public func save(_ person: Person, as name: String? = nil, in book: String) -> String {
        var person = person
        person.touch()
        let name = name ?? Storage.name(person.uid, ".vcf")
        note(book, name, .person(person))
        change(book) { $0.items[name] = Item(name: name, .person(person)) }
        write { try storage.save(person, as: name, in: book) }
        return name
    }
    public func remove(_ name: String, in book: String) {
        note(book, name, nil)
        change(book) { $0.items[name] = nil }
        write { try storage.remove(name, in: book) }
    }
    /// Puts back what was there before a change, for Undo. Nil for nothing.
    public func restore(_ item: Item.Content?, _ name: String, in book: String) {
        switch item {
        case .entry(let one): save(one, as: name, in: book)
        case .person(let one): save(one, as: name, in: book)
        case nil: if self[book]?.items[name] != nil { remove(name, in: book) }
        }
    }
    /// Moves something into another book; its server may be another one, too.
    public func move(_ name: String, from: String, to: String) {
        guard from != to, let item = self[from]?.items[name] else { return }
        restore(item.content, name, in: to)
        remove(name, in: from)
    }
    public func save(_ info: BookInfo) {
        if let i = all.firstIndex(where: { $0.id == info.id }) { all[i].info = info } else { all.append(Book(info: info)) }
        write { try storage.save(info) }
    }
    public func delete(_ info: BookInfo) {
        all.removeAll { $0.id == info.id }
        write { try storage.delete(info) }
    }

    // MARK: The service

    public static let service = "org.larkspur.Accounts", path = "/org/larkspur/Accounts"
    /// Asks the servers for news now.
    public func refresh() { Bus.session.call(Self.service, Self.path, Self.service, "Refresh", timeout: 15) }
}

/// The accounts on servers. Their passwords are in the keyring of the user.
public struct AccountSettings: Codable, Equatable {
    public var accounts: [Account] = []
    /// What is wrong with each, as far as the service knows.
    public var problems: [String: String] = [:]
    /// When each was the same as here last.
    public var synced: [String: Date] = [:]
    public static let store = SettingsStore<AccountSettings>("accounts", initial: .init())
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = (try? c.decode([Account].self, forKey: .accounts)) ?? []
        problems = (try? c.decode([String: String].self, forKey: .problems)) ?? [:]
        synced = (try? c.decode([String: Date].self, forKey: .synced)) ?? [:]
    }
}

/// The keyring of the user, which opens with the login.
public enum Keyring {
    private static func run(_ words: [String], _ input: String? = nil) -> String? {
        guard let program = Launcher.find("secret-tool") else { return nil }
        let process = Process(), output = Pipe(), feed = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = words
        (process.standardOutput, process.standardError, process.standardInput) = (output, FileHandle.nullDevice, feed)
        guard (try? process.run()) != nil else { return nil }
        if let input { try? feed.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? feed.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
    /// Each of these waits: not for the main thread.
    public static func password(of account: String) -> String? { run(["lookup", "application", "larkspur", "account", account]) }
    public static func keep(_ password: String, of account: String, name: String) -> Bool { run(["store", "--label=\(name)", "application", "larkspur", "account", account], password) != nil }
    public static func forget(_ account: String) { _ = run(["clear", "application", "larkspur", "account", account]) }
}

public enum Accounts {
    /// Looks whether the name and the password are right and what there is, and
    /// keeps the account then.
    public static func add(server: String, user: String, password: String, name: String, calendars wantsCalendars: Bool = true, contacts wantsContacts: Bool = true, isWanted: @escaping () -> Bool = { true }, _ done: @escaping (SyncProblem?) -> Void) {
        Application.shared.loop.inBackground({ () -> Result<Account, SyncProblem> in
            let dav = Dav(CurlTransport(user: user, password: password))
            var account = Account(name: name.isEmpty ? user : name, user: user, server: server), problem: SyncProblem?
            for isContacts in [false, true] where isContacts ? wantsContacts : wantsCalendars {
                do {
                    let home = try dav.find(server, user: user, isContacts: isContacts).home
                    if isContacts { account.contacts = home } else { account.calendars = home }
                } catch let one as SyncProblem { if problem == nil || one.kind != .server { problem = one } } catch {}
            }
            // A server may well have only one of them.
            if account.calendars == nil, account.contacts == nil { return .failure(problem ?? SyncProblem(.server, "There is nothing at this address.")) }
            if problem?.kind == .password { return .failure(problem!) }
            guard Keyring.keep(password, of: account.id, name: "Larkspur: \(account.name)") else { return .failure(SyncProblem(.other, "The password can’t be kept, as the keyring did not open.")) }
            return .success(account)
        }) { result in
            switch result {
            case .success(let account):
                // Somebody changed their mind meanwhile.
                guard isWanted() else { Application.shared.loop.inBackground({ Keyring.forget(account.id) }) {}; return done(nil) }
                AccountSettings.store.change { $0.accounts.append(account) }
                // The file is written a moment later.
                Application.shared.loop.schedule(after: 0.6) { Books.shared.refresh() }
                done(nil)
            case .failure(let problem): done(problem)
            }
        }
    }
    public static func change(_ account: Account, password: String, _ done: @escaping (SyncProblem?) -> Void) {
        Application.shared.loop.inBackground({ () -> SyncProblem? in
            let dav = Dav(CurlTransport(user: account.user, password: password))
            do { _ = try dav.list(account.calendars ?? account.contacts ?? account.server, isContacts: account.calendars == nil) } catch let problem as SyncProblem { return problem } catch {}
            return Keyring.keep(password, of: account.id, name: "Larkspur: \(account.name)") ? nil : SyncProblem(.other, "The password can’t be kept, as the keyring did not open.")
        }) { problem in
            if problem == nil { AccountSettings.store.change { $0.problems[account.id] = nil }; Books.shared.refresh() }
            done(problem)
        }
    }
    /// Whether its calendars, or its contacts, are to be here.
    public static func set(_ account: Account, contacts isContacts: Bool, _ isOn: Bool, _ done: @escaping (SyncProblem?) -> Void) {
        func keep(_ home: String?) {
            AccountSettings.store.change { s in if let i = s.accounts.firstIndex(where: { $0.id == account.id }) { if isContacts { s.accounts[i].contacts = home } else { s.accounts[i].calendars = home } } }
        }
        guard isOn else {
            keep(nil)
            forget { $0.account == account.id && $0.kinds.contains(.people) == isContacts }
            return done(nil)
        }
        Application.shared.loop.inBackground({ () -> Result<String, SyncProblem> in
            guard let password = Keyring.password(of: account.id) else { return .failure(SyncProblem(.password, "The password is missing. Enter it again.")) }
            do { return .success(try Dav(CurlTransport(user: account.user, password: password)).find(account.server, user: account.user, isContacts: isContacts).home) } catch {
                return .failure(error as? SyncProblem ?? SyncProblem(.other, error.localizedDescription))
            }
        }) { result in
            switch result {
            case .success(let home):
                keep(home)
                Application.shared.loop.schedule(after: 0.6) { Books.shared.refresh() }
                done(nil)
            case .failure(let problem): done(problem)
            }
        }
    }
    public static func rename(_ account: Account, _ name: String) { AccountSettings.store.change { s in if let i = s.accounts.firstIndex(where: { $0.id == account.id }) { s.accounts[i].name = name } } }
    private static func forget(_ isGone: (BookInfo) -> Bool) {
        let books = Books.shared
        for book in books.all where isGone(book.info) { try? FileManager.default.removeItem(atPath: books.storage.folder(book.id)) }
    }
    /// What came from it goes away here, and stays on the server.
    public static func remove(_ account: Account) {
        AccountSettings.store.change { s in s.accounts.removeAll { $0.id == account.id }; s.problems[account.id] = nil; s.synced[account.id] = nil }
        forget { $0.account == account.id }
        Application.shared.loop.inBackground({ Keyring.forget(account.id) }) {}
    }
}
