import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Who can log in, or whose session this is.
struct Person: Equatable {
    var login: String, name: String, picture: String?, uid: Int, needsPassword = true
    var title: String { name.isEmpty ? login : name }

    /// Without the accounts service, what the system's own list says.
    static var me: Person {
        guard let entry = getpwuid(getuid()) else { return Person(login: NSUserName(), name: "", picture: nil, uid: Int(getuid())) }
        let full = String(cString: entry.pointee.pw_gecos).split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return Person(login: String(cString: entry.pointee.pw_name), name: full, picture: nil, uid: Int(getuid()))
    }
    init(_ user: Users.User) { self.init(login: user.login, name: user.name, picture: user.picture, uid: user.uid, needsPassword: user.needsPassword) }
    init(login: String, name: String, picture: String?, uid: Int, needsPassword: Bool = true) {
        (self.login, self.name, self.picture, self.uid, self.needsPassword) = (login, name, picture, uid, needsPassword)
    }
    /// Somebody who is not in the list and types their name.
    static let other = Person(login: "", name: tr("Other…"), picture: nil, uid: -1)
    var isOther: Bool { uid < 0 }

    /// Those for the login screen: whoever was there last comes first.
    static func all(_ users: [Users.User], last: String?) -> [Person] { order(users.map(Person.init), last: last) }
    static func order(_ people: [Person], last: String?) -> [Person] {
        people.filter { $0.uid >= 1000 && $0.uid < 60_000 }
            .sorted { ($0.login == last ? 0 : 1, $0.title.lowercased()) < ($1.login == last ? 0 : 1, $1.title.lowercased()) }
    }
}

/// Who logged in last. Only the login screen has it.
enum LastLogin {
    private static var file: String? {
        let environment = ProcessInfo.processInfo.environment
        return environment["LARKSPUR_LOGIN_STATE"].map { $0 + "/last" }
    }
    static var name: String? {
        get { file.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) }
        set { if let file, let newValue { try? newValue.write(toFile: file, atomically: true, encoding: .utf8) } }
    }
}

/// A round picture, or the first letter on a colour. The same as in Settings.
final class Portrait: View {
    var person: Person { didSet { if person != oldValue { load() } } }
    private var image: Image?
    init(_ person: Person) { self.person = person; super.init(); load() }
    private func load() {
        image = nil
        setNeedsDisplay()
        guard let path = person.picture else { return }
        // Everybody chooses their own, and this is the login screen of all.
        Application.shared.loop.inBackground({ PictureFile.image(path, fitting: 256, 256) }) { [weak self] image in
            guard let self, person.picture == path else { return }
            self.image = image
            setNeedsDisplay()
        }
    }
    private static let colors: [UInt32] = [0x5B7FE8, 0x2AA5B8, 0x3BA55D, 0xD98A2B, 0xDB3F73, 0x9468DC]
    override func draw(_ canvas: Canvas) {
        if let image { canvas.draw(image, in: bounds, radius: bounds.width / 2) }
        else {
            canvas.fill(bounds, radius: bounds.width / 2, Color(hex: person.isOther ? 0x7A828F : Self.colors[person.uid % Self.colors.count]))
            if person.isOther { canvas.draw(.user, in: bounds, size: bounds.width * 0.56, weight: 1.5, Color(1, 1, 1)) }
            let letter = TextLayout(person.isOther ? "" : person.title.prefix(1).localizedUppercase, font: Font(size: bounds.width * 0.44, weight: 600), color: Color(1, 1, 1), alignment: .center, maxLines: 1, maxWidth: bounds.width)
            canvas.draw(letter, at: Point(0, (bounds.height - letter.height) / 2))
        }
        canvas.stroke(bounds, radius: bounds.width / 2, width: 1, Color(1, 1, 1, 0.35))
    }
}
