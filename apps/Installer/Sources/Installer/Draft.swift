import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the user has answered so far.
final class Draft {
    var language = "en_US.UTF-8", keyboard = KeyboardLayouts.usual.first ?? "us", zone = SystemClock.shared.zone
    var disks: [Disk] = [], disk: Disk?, place = Order.Place.wholeDisk
    var fullName = "", login = "", password = "", again = "", computer = ""
    /// The names follow the full name until somebody changes them.
    var hasOwnLogin = false, hasOwnComputer = false
    var isEncrypted = false
    let hasChip = Helper.hasChip
    var recoveryDrive: RecoveryDrive?, wantsDrive = false
    lazy var recoveryKey = RecoveryKey.make()
    var hasNotedKey = false

    func nameChanged(_ name: String) {
        fullName = name
        let isEmpty = name.trimmingCharacters(in: .whitespaces).isEmpty
        if !hasOwnLogin { login = isEmpty ? "" : Users.login(for: name, taken: []) }
        if !hasOwnComputer { computer = isEmpty ? "" : "\(Users.login(for: name, taken: []))s-computer" }
    }

    var shortestPassword: Int { isEncrypted ? DiskKeys.shortest(usesChip: hasChip) : Users.shortestPassword }
    /// The first thing that is not right yet, or nil. Says nothing about what is still empty.
    var accountProblem: String? {
        if !login.isEmpty, let problem = Users.problem(login: login, taken: ["live"]) { return problem }
        if fullName.contains(where: { $0 == ":" || $0 == "," }) { return tr("A name cannot have a colon or a comma.") }
        if !password.isEmpty, password.count < shortestPassword {
            return isEncrypted && !hasChip ? tr("The password protects the disk here, so it needs at least \(shortestPassword) characters. A few words are good and easy to type.") : tr("A password needs at least \(shortestPassword) characters.")
        }
        if !again.isEmpty, again != password { return tr("The two passwords are not the same.") }
        return nil
    }
    var isAccountReady: Bool {
        ![fullName.trimmingCharacters(in: .whitespaces), login, password, again, networkName].contains("") && password.count >= shortestPassword && password == again && accountProblem == nil
    }
    var networkName: String { ComputerName.networkName(for: computer) }

    var order: Order? {
        guard let disk else { return nil }
        let parts = keyboard.split(whereSeparator: { "()".contains($0) }).map(String.init)
        return Order(disk: disk.path, fingerprint: disk.fingerprint, place: place, recoveryKey: isEncrypted ? recoveryKey : nil,
                     usesChip: isEncrypted && hasChip, recoveryDrive: isEncrypted && wantsDrive ? recoveryDrive : nil,
                     user: .init(name: login, fullName: fullName.trimmingCharacters(in: .whitespaces), password: password), computer: networkName,
                     language: language, keyboard: parts.first ?? "us", keyboardVariant: parts.count > 1 ? parts[1] : "", timeZone: zone)
    }

    static func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(Locale(identifier: Language.code))) }
    static func size(_ bytes: Int64) -> String {
        let unit = bytes < 1_000_000_000 ? 1e6 : bytes < 1_000_000_000_000 ? 1e9 : 1e12, value = Double(bytes) / unit
        // As on the box that the disk came in.
        let number = value.formatted(.number.precision(.fractionLength(0...(value < 100 ? 1 : 0))).locale(Locale(identifier: Language.code)))
        return unit == 1e6 ? tr("\(number) MB") : unit == 1e9 ? tr("\(number) GB") : tr("\(number) TB")
    }
}

/// What usually goes with a language, so that most people only choose that.
enum Places {
    /// Where a country's largest city is first, as in the list of time zones.
    private static let zones: [String: String] = {
        var out: [String: String] = [:]
        for file in ["/usr/share/zoneinfo/zone.tab"] {
            for line in ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n") where !line.hasPrefix("#") {
                let parts = line.split(separator: "\t")
                if parts.count >= 3, out[String(parts[0])] == nil { out[String(parts[0])] = String(parts[2]) }
            }
        }
        return out
    }()
    static func zone(for language: String) -> String? { country(language).flatMap { zones[$0] } }
    static func country(_ language: String) -> String? { language.split(separator: ".").first?.split(separator: "_").dropFirst().first.map(String.init) }
    /// The layout of the country, if there is one by that name.
    static func keyboard(for language: String) -> String? {
        guard let country = country(language)?.lowercased() else { return nil }
        let speech = language.prefix { $0 != "_" }
        // Where a country has several languages, its layouts have them as variants.
        let choices = ["\(country)(\(speech))", country, String(speech)]
        return choices.first { id in KeyboardLayout.all.contains { $0.id == id } }
    }
}
