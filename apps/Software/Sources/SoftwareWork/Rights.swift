import Foundation

/// What an app in a container can reach, in words. From the file that comes with it.
public struct Right: Equatable, Sendable {
    public enum Kind: Sendable { case network, sound, devices, files, outside, nothing }
    public var kind: Kind, text: String
    /// The container then keeps it from little.
    public var isWide: Bool
    public init(_ kind: Kind, _ text: String, isWide: Bool = false) { (self.kind, self.text, self.isWide) = (kind, text, isWide) }

    public static func all(_ lines: [String]) -> [Right] {
        var section = "", values: [String: [String: [String]]] = [:]
        for line in lines {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]") { section = String(line.dropFirst().dropLast()); continue }
            guard let equal = line.firstIndex(of: "=") else { continue }
            values[section, default: [:]][String(line[..<equal])] = line[line.index(after: equal)...].split(separator: ";").map(String.init).filter { !$0.hasPrefix("!") }
        }
        let context = values["Context"] ?? [:], session = values["Session Bus Policy"] ?? [:], system = values["System Bus Policy"] ?? [:]
        func has(_ key: String, _ value: String) -> Bool { context[key]?.contains(value) == true }
        var out: [Right] = []
        func open(_ bus: [String: [String]], _ names: [String]) -> Bool { bus.contains { key, value in names.contains(key) && value.contains { $0 == "talk" || $0 == "own" } } }
        if open(session, ["org.freedesktop.Flatpak", "org.freedesktop.*", "org.freedesktop.systemd1"]) || has("sockets", "session-bus") || has("sockets", "system-bus") || open(system, ["org.freedesktop.systemd1"]) {
            out.append(.init(.outside, "Can start programs outside of its container, and so do all that you can", isWide: true))
        }
        // Reading only is told apart; of two for the same place, the wider counts.
        let folders = context["filesystems"] ?? []
        func place(_ f: String) -> (name: String, isRead: Bool) {
            let parts = f.split(separator: ":", maxSplits: 1)
            return (String(parts.first ?? ""), parts.count > 1 && parts[1] == "ro")
        }
        let places = folders.map(place)
        func reaches(_ names: Set<String>) -> Bool? { let m = places.filter { names.contains($0.name) }; return m.isEmpty ? nil : m.allSatisfy(\.isRead) }
        if let isRead = reaches(["host", "/"]) { out.append(.init(.files, isRead ? "Reads all your files, and those of the system" : "Reads and changes all your files", isWide: true)) }
        else if let isRead = reaches(["home", "~"]) { out.append(.init(.files, isRead ? "Reads all your files" : "Reads and changes all your files", isWide: true)) }
        else {
            let usual = ["xdg-documents": "Documents", "xdg-download": "Downloads", "xdg-music": "Music", "xdg-pictures": "Pictures", "xdg-videos": "Movies", "xdg-desktop": "Desktop", "xdg-public-share": "Public", "/media": "other disks", "/run/media": "other disks", "/mnt": "other disks"]
            var seen: [String: Bool] = [:]
            for p in places { if let name = usual[p.name.split(separator: "/").first.map { p.name.hasPrefix("/") ? p.name : String($0) } ?? p.name] { seen[name] = (seen[name] ?? true) && p.isRead } }
            for (isRead, word) in [(false, "Reads and changes what is in "), (true, "Reads what is in ")] {
                let names = seen.filter { $0.value == isRead }.keys.sorted()
                if !names.isEmpty { out.append(.init(.files, word + (names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!))) }
            }
        }
        if has("shared", "network") { out.append(.init(.network, "Uses the network")) }
        if has("devices", "all") { out.append(.init(.devices, "Reaches all devices, like the camera and game controllers")) }
        if has("sockets", "pulseaudio") { out.append(.init(.sound, "Plays sound, and can use the microphone")) }
        if !out.contains(where: { $0.kind == .files || $0.kind == .outside }) { out.append(.init(.nothing, "Sees only files that you open with it")) }
        return out
    }
}
