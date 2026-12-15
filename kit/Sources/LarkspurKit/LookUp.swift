import Foundation

/// Asks the dictionary about a word, from any text.
public enum LookUp {
    /// Whether there is an app for it, found once.
    private static let isAvailable: Bool = {
        let shares = ProcessInfo.processInfo.environment["XDG_DATA_DIRS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        return shares.split(separator: ":").contains { FileManager.default.fileExists(atPath: $0 + "/applications/org.larkspur.Dictionary.desktop") }
    }()
    /// For the menu of a text; nil if the text is none that a dictionary could have.
    public static func item(for text: String) -> MenuItem? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard isAvailable, fits(word) else { return nil }
        return MenuItem(tr("Look Up “\(word)”")) { show(word) }
    }
    static func fits(_ word: String) -> Bool {
        (1...40).contains(word.count) && word.contains(where: \.isLetter) && !word.contains(where: \.isNewline) && word.split(separator: " ").count <= 4 && !word.contains("/") && !word.contains("@")
    }
    static func address(_ word: String) -> String { "dict:" + (word.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") }
    public static func show(_ word: String) {
        Application.shared.activationToken(for: "org.larkspur.Dictionary") { token in
            let process = Process()
            (process.executableURL, process.arguments) = (URL(fileURLWithPath: "/usr/bin/xdg-open"), [address(word)])
            var environment = ProcessInfo.processInfo.environment
            environment["XDG_ACTIVATION_TOKEN"] = token
            process.environment = environment
            (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try? process.run()
        }
    }
}
