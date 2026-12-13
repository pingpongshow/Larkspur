import Foundation
@_spi(Shell) import LarkspurKit

/// Asks for files with the dialog that the desktop offers to all apps.
public final class FileDialog {
    private static var answer: Bus.Subscription?

    /// `endings` are those of the files to show. `done` runs unless the user cancels.
    public static func open(_ title: String, kinds: String, endings: [String], several: Bool = true, _ done: @escaping ([String]) -> Void) {
        ask(title, kinds: kinds, endings: endings, several: several, folder: false, done)
    }
    public static func openFolder(_ title: String, _ done: @escaping (String) -> Void) {
        ask(title, kinds: "", endings: [], several: false, folder: true) { done($0[0]) }
    }
    private static func ask(_ title: String, kinds: String, endings: [String], several: Bool, folder: Bool, _ done: @escaping ([String]) -> Void) {
        let token = "larkspur\(UInt32.random(in: 0 ... .max))", bus = Bus.session
        let patterns: [BusValue] = endings.flatMap { [$0, $0.uppercased()] }.map { .structure([.uint32(0), .string("*." + $0)]) }
        let filter: BusValue = .structure([.string(kinds), .array("(us)", patterns)])
        let options: [BusValue] = [
            .entry(.string("handle_token"), .variant(.string(token))),
            .entry(.string("multiple"), .variant(.bool(several))),
        ] + (folder ? [.entry(.string("directory"), .variant(.bool(true)))] : [.entry(.string("filters"), .variant(.array("(sa(us))", [filter])))])
        // The answer is a signal of an object that is made for this question.
        answer = bus.subscribe("org.freedesktop.portal.Desktop", nil, "org.freedesktop.portal.Request", "Response") { message in
            guard message.path.hasSuffix("/" + token) else { return }
            answer = nil
            guard message.arguments.count == 2, message.arguments[0].int == 0 else { return }
            let files = message.arguments[1].dictionary["uris"]?.items.compactMap { $0.string.flatMap(URL.init(string:)) }.filter(\.isFileURL).map(\.path) ?? []
            if !files.isEmpty { done(files) }
        }
        bus.call("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop", "org.freedesktop.portal.FileChooser", "OpenFile",
                 [.string(""), .string(title), .array("{sv}", options)], timeout: 25) { result in
            guard case .failure(let error) = result else { return }
            answer = nil
            Alert("The files cannot be shown.", message: error.message, style: .warning).show()
        }
    }
}
