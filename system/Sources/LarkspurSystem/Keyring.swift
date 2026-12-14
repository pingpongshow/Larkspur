import Foundation

/// The keyring of the user, which opens with the login.
public enum Keyring {
    private static func run(_ words: [String], _ input: String? = nil) -> String? { ask(words, input).map(\.said) }
    private static func ask(_ words: [String], _ input: String? = nil) -> (said: String, more: String)? {
        guard let program = Launcher.find("secret-tool") else { return nil }
        let process = Process(), output = Pipe(), feed = Pipe(), notes = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { unlink(notes) }
        let more = open(notes, O_RDWR | O_CREAT | O_EXCL, 0o600)
        defer { if more >= 0 { close(more) } }
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = words
        (process.standardOutput, process.standardError, process.standardInput) = (output, more < 0 ? FileHandle.nullDevice : FileHandle(fileDescriptor: more, closeOnDealloc: false), feed)
        guard (try? process.run()) != nil else { return nil }
        if let input { try? feed.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? feed.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? (String(decoding: data, as: UTF8.self), (try? String(contentsOfFile: notes, encoding: .utf8)) ?? "") : nil
    }
    /// Each of these waits: not for the main thread.
    public static func password(of account: String) -> String? { run(["lookup", "application", "larkspur", "account", account]) }
    public static func keep(_ password: String, of account: String, name: String) -> Bool { run(["store", "--label=\(name)", "application", "larkspur", "account", account], password) != nil }
    public static func forget(_ account: String) { _ = run(["clear", "application", "larkspur", "account", account]) }

    // MARK: Passwords of websites

    public struct Login: Equatable, Sendable {
        public var host: String, user: String, password: String
        public init(host: String, user: String, password: String) { (self.host, self.user, self.password) = (host, user, password) }
    }
    /// Those for one host, or all.
    public static func logins(_ host: String? = nil) -> [Login] {
        let words = ["search", "--all", "--unlock", "application", "larkspur-browser"] + (host.map { ["host", $0] } ?? [])
        return ask(words).map { logins(in: $0.said, $0.more) } ?? []
    }
    /// The program answers in lines, and takes what begins with dashes for an option of its own.
    static func canKeep(_ login: Login) -> Bool {
        [login.host, login.user, login.password].allSatisfy { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } } && login.password.utf8.count < 4096 && login.user.utf8.count < 1024
    }
    public static func keep(_ login: Login) -> Bool {
        canKeep(login) && run(["store", "--label=\(login.host) (\(login.user))", "--", "application", "larkspur-browser", "host", login.host, "user", login.user], login.password) != nil
    }
    public static func forget(_ login: Login) { _ = run(["clear", "--", "application", "larkspur-browser", "host", login.host, "user", login.user]) }
    /// The program says what is secret in one place and what is not in another, in the same order.
    static func logins(in said: String, _ more: String) -> [Login] {
        func values(_ text: String, _ name: String) -> [String] { text.split(separator: "\n", omittingEmptySubsequences: false).filter { $0.hasPrefix(name + " = ") }.map { String($0.dropFirst(name.count + 3)) } }
        let notes = values(said, "attribute.host").isEmpty ? more : said
        let secrets = values(said, "secret"), hosts = values(notes, "attribute.host"), users = values(notes, "attribute.user")
        guard secrets.count == hosts.count, hosts.count == users.count else { return [] }
        return zip(zip(hosts, users), secrets).map { Login(host: $0.0, user: $0.1, password: $1) }
    }
}
