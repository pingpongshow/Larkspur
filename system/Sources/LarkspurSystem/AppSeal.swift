import CFiles
import Foundation
import LarkspurKit

/// The signature of an app that comes from elsewhere than a store: who made it, and that
/// nothing of it changed since. It is in `Contents/_Signature` of the app:
///
/// - `seal.json`: the app's id and every file of it, with its SHA-256 and whether it is a
///   program, and every link with where it points. `seal.sig` is its signature by the
///   developer's key (Ed25519).
/// - `developer.json`: the developer's name, an id, that key (raw, Base64), and until when it
///   holds. `developer.sig` is its signature by the key with which Larkspur vouches for
///   developers, whose public half is in the system.
///
/// What is not in the seal must not be in the app. `image/signing/larkspur-sign` makes all of it.
public enum AppSeal: Equatable, Sendable {
    /// By whom, checked.
    case signed(developer: String)
    case unsigned
    /// Signed, but not right: changed afterwards, or not by someone Larkspur knows.
    case broken(String)

    public static let folder = "Contents/_Signature"
    public static var authority = "/usr/lib/larkspur/developer-key.pem"

    struct Developer: Codable { var name: String, id: String, key: String, until: String? }
    struct Seal: Codable {
        struct Item: Codable { var sha256: String?, program: Bool?, link: String? }
        var id: String, files: [String: Item]
    }

    /// Reads every file, so not on the main thread.
    public static func check(_ app: String, id: String) -> AppSeal {
        let base = app + "/" + folder + "/"
        let fm = FileManager.default
        guard fm.fileExists(atPath: base) else { return .unsigned }
        guard let developerText = fm.contents(atPath: base + "developer.json"), let developerSignature = fm.contents(atPath: base + "developer.sig"),
              let sealText = fm.contents(atPath: base + "seal.json"), let sealSignature = fm.contents(atPath: base + "seal.sig") else {
            return .broken(tr("Its signature is incomplete."))
        }
        // Larkspur vouches for the developer, and the developer for the app.
        guard verify(pem: authority, developerText, developerSignature), let developer = try? JSONDecoder().decode(Developer.self, from: developerText),
              let key = Data(base64Encoded: developer.key), key.count == 32 else {
            return .broken(tr("It is signed by someone whom Larkspur does not know."))
        }
        if let until = developer.until, let end = ISO8601DateFormatter().date(from: until), end < Date() {
            return .broken(tr("The signature of “\(developer.name)” no longer holds."))
        }
        guard verify(raw: key, sealText, sealSignature), let seal = try? JSONDecoder().decode(Seal.self, from: sealText) else {
            return .broken(tr("Its signature is not right."))
        }
        guard seal.id == id else { return .broken(tr("It is signed as another app.")) }
        return compare(app, seal) ?? .signed(developer: developer.name)
    }

    /// What differs from the seal, if anything.
    private static func compare(_ app: String, _ seal: Seal) -> AppSeal? {
        let changed = AppSeal.broken(tr("It was changed after it was signed."))
        var found = Set<String>()
        guard let walker = FileManager.default.enumerator(atPath: app) else { return changed }
        while let name = walker.nextObject() as? String {
            let path = app + "/" + name
            if name == folder || name.hasPrefix(folder + "/") { continue }
            var info = stat()
            guard lstat(path, &info) == 0 else { return changed }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: continue
            case S_IFLNK:
                guard let item = seal.files[name], let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path), item.link == target else { return changed }
            case S_IFREG:
                guard let item = seal.files[name], item.link == nil, let wanted = item.sha256 else { return changed }
                // A program that was not one when signed, or the other way round, is changed too.
                guard (info.st_mode & 0o111 != 0) == (item.program ?? false) else { return changed }
                var digest = [UInt8](repeating: 0, count: 32)
                guard cf_sha256_file(path, &digest) == 0, digest.map({ String(format: "%02x", $0) }).joined() == wanted.lowercased() else { return changed }
            default: return changed
            }
            found.insert(name)
        }
        return found == Set(seal.files.keys) ? nil : changed
    }

    private static func verify(pem: String, _ message: Data, _ signature: Data) -> Bool {
        message.withUnsafeBytes { m in signature.withUnsafeBytes { s in cf_ed25519_verify_pem(pem, m.baseAddress, m.count, s.bindMemory(to: UInt8.self).baseAddress, s.count) == 1 } }
    }
    private static func verify(raw key: Data, _ message: Data, _ signature: Data) -> Bool {
        key.withUnsafeBytes { k in message.withUnsafeBytes { m in signature.withUnsafeBytes { s in
            cf_ed25519_verify(k.bindMemory(to: UInt8.self).baseAddress, m.baseAddress, m.count, s.bindMemory(to: UInt8.self).baseAddress, s.count) == 1
        } } }
    }
}
