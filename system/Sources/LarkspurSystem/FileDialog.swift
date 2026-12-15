import Foundation
@_spi(Shell) import LarkspurKit

/// Asks for files with the dialog that the desktop offers to all apps. The
/// dialog belongs to the window it is for, and must be answered first.
public final class FileDialog {
    public struct Kind {
        public var name: String, endings: [String]
        /// No endings stand for all files.
        public init(_ name: String, _ endings: [String] = []) { (self.name, self.endings) = (name, endings) }
    }
    /// Something more to choose, below the files.
    public struct Choice {
        public var id: String, title: String, options: [(id: String, title: String)], selected: String
        public init(_ id: String, _ title: String, options: [(id: String, title: String)], selected: String) {
            (self.id, self.title, self.options, self.selected) = (id, title, options, selected)
        }
    }
    public struct Answer { public var files: [String], choices: [String: String] }

    private static var answers: [String: Bus.Subscription] = [:]

    /// `endings` are those of the files to show. `done` runs unless the user cancels.
    public static func open(_ title: String, kinds: String, endings: [String], several: Bool = true, on window: Window? = nil, _ done: @escaping ([String]) -> Void) {
        open(title, [Kind(kinds, endings)], several: several, on: window) { if let files = $0?.files { done(files) } }
    }
    public static func openFolder(_ title: String, on window: Window? = nil, _ done: @escaping (String) -> Void) {
        ask("OpenFile", title, [entry("directory", .bool(true))], on: window) { if let files = $0?.files { done(files[0]) } }
    }
    /// `done` gets nil if the user cancels.
    public static func openFolder(_ title: String, in folder: String?, on window: Window? = nil, _ done: @escaping (String?) -> Void) {
        ask("OpenFile", title, [entry("directory", .bool(true))] + common([], folder, []), on: window) { done($0?.files.first) }
    }
    /// `done` gets nil if the user cancels.
    public static func open(_ title: String, _ kinds: [Kind], several: Bool = true, in folder: String? = nil, choices: [Choice] = [], on window: Window? = nil,
                            _ done: @escaping (Answer?) -> Void) {
        ask("OpenFile", title, [entry("multiple", .bool(several))] + common(kinds, folder, choices), on: window, done)
    }
    /// Asks where to keep a file. The user has agreed if it replaces another.
    public static func save(_ title: String, name: String, _ kinds: [Kind] = [], in folder: String? = nil, choices: [Choice] = [], on window: Window? = nil,
                            _ done: @escaping (Answer?) -> Void) {
        ask("SaveFile", title, [entry("current_name", .string(name))] + common(kinds, folder, choices), on: window, done)
    }

    private static func entry(_ key: String, _ value: BusValue) -> BusValue { .entry(.string(key), .variant(value)) }
    private static func common(_ kinds: [Kind], _ folder: String?, _ choices: [Choice]) -> [BusValue] {
        var out: [BusValue] = []
        if !kinds.isEmpty {
            out.append(entry("filters", .array("(sa(us))", kinds.map { kind in
                let patterns = kind.endings.isEmpty ? ["*"] : kind.endings.map { "*." + $0 }
                return .structure([.string(kind.name), .array("(us)", patterns.map { .structure([.uint32(0), .string($0)]) })])
            })))
        }
        if let folder { out.append(entry("current_folder", .bytes(Data(folder.utf8) + [0]))) }
        if !choices.isEmpty {
            out.append(entry("choices", .array("(ssa(ss)s)", choices.map { choice in
                .structure([.string(choice.id), .string(choice.title), .array("(ss)", choice.options.map { .structure([.string($0.id), .string($0.title)]) }), .string(choice.selected)])
            })))
        }
        return out
    }

    private static func ask(_ member: String, _ title: String, _ options: [BusValue], on window: Window?, _ done: @escaping (Answer?) -> Void) {
        guard let window = window ?? Application.shared.activeWindow else { return send(member, title, options, "", done) }
        window.withHandle { send(member, title, options, $0.map { "wayland:" + $0 } ?? "", done) }
    }
    private static func send(_ member: String, _ title: String, _ options: [BusValue], _ parent: String, _ done: @escaping (Answer?) -> Void) {
        let token = "larkspur\(UInt32.random(in: 0 ... .max))", bus = Bus.session, portal = "org.freedesktop.portal.Desktop"
        // The answer is a signal of an object that is made for this question.
        answers[token] = bus.subscribe(portal, nil, "org.freedesktop.portal.Request", "Response") { message in
            guard message.path.hasSuffix("/" + token) else { return }
            answers[token] = nil
            guard message.arguments.count == 2, message.arguments[0].int == 0 else { return done(nil) }
            let values = message.arguments[1].dictionary
            let files = values["uris"]?.items.compactMap { $0.string.flatMap(URL.init(string:)) }.filter(\.isFileURL).map(\.path) ?? []
            let choices = values["choices"]?.items.compactMap { pair in pair.items.count == 2 ? pair.items[0].string.flatMap { key in pair.items[1].string.map { (key, $0) } } : nil } ?? []
            done(files.isEmpty ? nil : Answer(files: files, choices: Dictionary(choices) { $1 }))
        }
        bus.call(portal, "/org/freedesktop/portal/desktop", "org.freedesktop.portal.FileChooser", member,
                 [.string(parent), .string(title), .array("{sv}", [entry("handle_token", .string(token))] + options)], timeout: 25) { result in
            guard case .failure(let error) = result else { return }
            answers[token] = nil
            Alert(tr("The files cannot be shown."), message: error.message, style: .warning).show()
            done(nil)
        }
    }
}
