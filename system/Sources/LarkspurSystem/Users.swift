import CFiles
import Foundation
@_spi(Shell) import LarkspurKit

/// Everybody who can use this computer, from the system's accounts service.
public final class Users {
    public static let shared = Users()
    public struct User: Equatable {
        public var path: String, uid: Int, login: String, name: String, isAdministrator: Bool, picture: String?, isMe: Bool
        /// Some accounts open without one.
        public var needsPassword = true
        public var title: String { name.isEmpty ? login : name }
    }
    public private(set) var all: [User] = []
    public private(set) var exists = false
    private static let service = "org.freedesktop.Accounts", object = "/org/freedesktop/Accounts"
    private let observers = Observers()
    private var watches: [Bus.Subscription] = [], reading = 0

    private init() {
        for signal in ["UserAdded", "UserDeleted"] {
            watches.append(Bus.system.subscribe(nil, Self.object, Self.service, signal) { [unowned self] _ in read() })
        }
        watches.append(Bus.system.subscribe(nil, nil, Self.service + ".User", "Changed") { [unowned self] _ in read() })
        read()
    }
    public func observe(_ action: @escaping () -> Void) -> Observation { observers.add(action) }

    public func read() {
        reading += 1
        let turn = reading
        Bus.system.call(Self.service, Self.object, Self.service, "ListCachedUsers", timeout: 10) { [self] in
            guard turn == reading, case .success(let values) = $0 else { return }
            exists = true
            var paths = values.first?.items.compactMap(\.string) ?? [], found: [User] = []
            // Whoever has never signed in may be missing, but not oneself.
            let mine = Self.object + "/User\(getuid())"
            if !paths.contains(mine) { paths.append(mine) }
            var left = paths.count
            for path in paths {
                Bus.system.call(Self.service, path, "org.freedesktop.DBus.Properties", "GetAll", [.string(Self.service + ".User")], timeout: 10) { [self] in
                    guard turn == reading else { return }
                    if case .success(let values) = $0, let v = values.first?.dictionary, v["SystemAccount"]?.bool != true || path == mine, let uid = v["Uid"]?.int {
                        let picture = v["IconFile"]?.string ?? ""
                        found.append(User(path: path, uid: uid, login: v["UserName"]?.string ?? "", name: v["RealName"]?.string ?? "", isAdministrator: v["AccountType"]?.int == 1,
                                          picture: FileManager.default.isReadableFile(atPath: picture) ? picture : nil, isMe: uid == Int(getuid()), needsPassword: v["PasswordMode"]?.int != 2))
                    }
                    left -= 1
                    guard left == 0 else { return }
                    found.sort { ($0.isMe ? 0 : 1, $0.title.lowercased()) < ($1.isMe ? 0 : 1, $1.title.lowercased()) }
                    if found != all { all = found }
                    observers.tell()
                }
            }
        }
    }

    // MARK: Changing them. `done` gets what went wrong, or "" if the user changed their mind.

    private func set(_ user: User, _ member: String, _ arguments: [BusValue], _ done: @escaping (String?) -> Void) {
        Bus.system.call(Self.service, user.path, Self.service + ".User", member, arguments, timeout: 600, canAsk: true) { [self] in
            read()
            done(SystemService.problem($0))
        }
    }
    public func rename(_ user: User, _ name: String, _ done: @escaping (String?) -> Void) { set(user, "SetRealName", [.string(name)], done) }
    public func setAdministrator(_ user: User, _ on: Bool, _ done: @escaping (String?) -> Void) { set(user, "SetAccountType", [.int32(on ? 1 : 0)], done) }
    public func setPicture(_ user: User, _ file: String, _ done: @escaping (String?) -> Void) { set(user, "SetIconFile", [.string(file)], done) }
    /// Only what the password is turned into leaves this program.
    public func setPassword(_ user: User, _ password: String, _ done: @escaping (String?) -> Void) {
        Self.hash(password) { [self] in
            guard let hash = $0 else { return done(tr("The password cannot be stored safely on this computer.")) }
            set(user, "SetPassword", [.string(hash), .string("")], done)
        }
    }
    public func add(name: String, login: String, password: String, isAdministrator: Bool, _ done: @escaping (String?) -> Void) {
        Self.hash(password) { hash in
            guard let hash else { return done(tr("The password cannot be stored safely on this computer.")) }
            Bus.system.call(Self.service, Self.object, Self.service, "CreateUser", [.string(login), .string(name), .int32(isAdministrator ? 1 : 0)], timeout: 600, canAsk: true) { [self] in
                guard case .success(let values) = $0, let path = values.first?.string else { return done(SystemService.problem($0) ?? tr("The system did not answer.")) }
                let new = User(path: path, uid: 0, login: login, name: name, isAdministrator: isAdministrator, picture: nil, isMe: false)
                set(new, "SetPassword", [.string(hash), .string("")], done)
            }
        }
    }
    public func delete(_ user: User, withFiles: Bool, _ done: @escaping (String?) -> Void) {
        Bus.system.call(Self.service, Self.object, Self.service, "DeleteUser", [.int64(Int64(user.uid)), .bool(withFiles)], timeout: 600, canAsk: true) { [self] in
            read()
            done(SystemService.problem($0))
        }
    }

    private static func hash(_ password: String, _ done: @escaping (String?) -> Void) {
        // It takes a while, so that guessing does too.
        Application.shared.loop.inBackground({ () -> String? in
            var out = [CChar](repeating: 0, count: 512)
            return cf_hash_password(password, &out, out.count) == 0 ? String(cString: out) : nil
        }) { done($0) }
    }

    /// A name for the account: "Anna Müller" is "anna", or "anna2" if there is one.
    public static func login(for name: String, taken: [String]) -> String {
        let first = ComputerName.networkName(for: name).split(separator: "-").first.map(String.init) ?? ""
        var base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "" : String(first.drop { $0.isNumber }.prefix(24))
        if base.isEmpty { base = "user" }
        return taken.contains(base) ? (2...).lazy.map { "\(base)\($0)" }.first { !taken.contains($0) }! : base
    }
    /// What is wrong with a name for an account, or nil.
    public static func problem(login: String, taken: [String]) -> String? {
        if taken.contains(login) || getpwnam(login) != nil { return tr("There is already an account with this name.") }
        let isRight = (1...32).contains(login.utf8.count) && login.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 } && login.first!.isLetter
        return isRight ? nil : tr("An account name starts with a small letter and has only small letters, digits, - and _.")
    }
    public static let shortestPassword = 6
}

/// Whoever is logged in without a password when the computer starts. The login
/// service reads a file that only administrators can write.
public enum AutomaticLogin {
    private static let file = "/etc/larkspur/automatic-login", helper = "/usr/lib/larkspur/bin/larkspur-automatic-login"
    public static var exists: Bool { FileManager.default.isExecutableFile(atPath: helper) }
    public static var login: String? {
        let text = (try? String(contentsOfFile: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }
    /// `done` gets what went wrong, or "" if the user changed their mind.
    public static func set(_ login: String?, _ done: @escaping (String?) -> Void) {
        Application.shared.loop.inBackground({ () -> String? in
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pkexec")
            process.arguments = [helper] + (login.map { [$0] } ?? [])
            (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, output)
            do { try process.run() } catch { return tr("This computer has no program for it.") }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            switch process.terminationStatus {
            case 0: return nil
            case 126: return ""
            default: return text.isEmpty ? tr("The system refused.") : text
            }
        }, then: done)
    }
}

/// How the login window and the lock screen look for everybody, as in Lock Screen settings
/// on the Mac. Only administrators may change it; the login screen reads it before anybody is there.
public struct LoginWindow: Codable, Equatable, Sendable {
    /// A few words on the lock screen and the login window, such as whom the computer belongs to.
    public var message = ""
    public var showsPowerButtons = true
    /// A picture for each account; otherwise a name is typed as well as the password.
    public var listsUsers = true
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        showsPowerButtons = (try? c.decode(Bool.self, forKey: .showsPowerButtons)) ?? true
        listsUsers = (try? c.decode(Bool.self, forKey: .listsUsers)) ?? true
    }
    public static let longestMessage = 200
    static var file: String { ProcessInfo.processInfo.environment["LARKSPUR_LOGIN_WINDOW"].flatMap { $0.isEmpty ? nil : $0 } ?? "/etc/larkspur/login-window.json" }
    private static let helper = "/usr/lib/larkspur/bin/larkspur-login-window"
    public static var current: LoginWindow {
        guard let data = FileManager.default.contents(atPath: file), let read = try? JSONDecoder().decode(LoginWindow.self, from: data) else { return LoginWindow() }
        return read
    }
    /// It can be changed here: by the helper, or directly where the file is one's own.
    public static var canChange: Bool { FileManager.default.isExecutableFile(atPath: helper) || FileManager.default.isWritableFile(atPath: (file as NSString).deletingLastPathComponent) }
    /// `done` gets what went wrong, or "" if the user changed their mind.
    public func save(_ done: @escaping (String?) -> Void) {
        var clean = self
        clean.message = String(message.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(Self.longestMessage))
        let file = Self.file, helper = Self.helper
        Application.shared.loop.inBackground({ () -> String? in
            guard let data = try? JSONEncoder().encode(clean) else { return tr("The system refused.") }
            if FileManager.default.isWritableFile(atPath: (file as NSString).deletingLastPathComponent), !FileManager.default.isExecutableFile(atPath: helper) || file != "/etc/larkspur/login-window.json" {
                do { try data.write(to: URL(fileURLWithPath: file), options: .atomic); return nil } catch { return error.localizedDescription }
            }
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pkexec")
            process.arguments = [helper, clean.showsPowerButtons ? "1" : "0", clean.listsUsers ? "1" : "0", clean.message]
            (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, output)
            do { try process.run() } catch { return tr("This computer has no program for it.") }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            switch process.terminationStatus {
            case 0: return nil
            case 126: return ""
            default: return text.isEmpty ? tr("The system refused.") : text
            }
        }, then: done)
    }
}
