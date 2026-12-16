import Foundation
import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// Writes what a file says about its music. The sound stays as it is, bit for bit.
enum Tags {
    /// What ffmpeg reads as a list of names and values.
    static func list(_ tags: [String: String]) -> String {
        func safe(_ s: String) -> String { s.reduce(into: "") { if "=;#\\\n".contains($1) { $0 += "\\" }; $0.append($1) } }
        return ";FFMETADATA1\n" + tags.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty }.map { safe($0.key) + "=" + safe($0.value) + "\n" }.joined()
    }
    static func arguments(_ path: String, tags: String, picture: String?, into out: String) -> [String] {
        let ending = (out as NSString).pathExtension.lowercased(), isOgg = ["ogg", "oga", "opus"].contains(ending)
        var all = ["-y", "-nostdin", "-loglevel", "error", "-i", "file:" + path, "-f", "ffmetadata", "-i", "file:" + tags]
        if let picture, !isOgg { all += ["-i", "file:" + picture] }
        all += ["-map", "0:a"]
        // Covers in Ogg files are among the names.
        if !isOgg { all += picture == nil ? ["-map", "0:v?"] : ["-map", "2:v"]; all += ["-disposition:v", "attached_pic"] }
        all += ["-c", "copy", "-map_metadata", "1", "-map_metadata:s:a", isOgg ? "1:g" : "-1", "-map_chapters", "0"]
        if ["mp3", "aiff", "aif"].contains(ending) { all += ["-id3v2_version", "3", "-write_id3v2", "1"] }
        return all + ["file:" + out]
    }
    /// A cover the way FLAC and Ogg keep it.
    static func block(_ picture: Data) -> String {
        let mime = picture.starts(with: [0x89, 0x50]) ? "image/png" : "image/jpeg"
        var d = Data()
        func number(_ n: Int) { withUnsafeBytes(of: UInt32(n).bigEndian) { d.append(contentsOf: $0) } }
        number(3); number(mime.utf8.count); d.append(Data(mime.utf8)); number(0)
        for _ in 0..<4 { number(0) }
        number(picture.count); d.append(picture)
        return d.base64EncodedString()
    }

    /// Waits until it is done; nil if it went well. `changes` with an empty value take a name away.
    static func write(_ path: String, _ changes: [String: String], picture: Data? = nil) -> String? {
        guard let program = Launcher.find("ffmpeg") else { return tr("The program “ffmpeg” is missing, which writes names into music.") }
        guard access(path, W_OK) == 0, access((path as NSString).deletingLastPathComponent, W_OK) == 0 else { return tr("You are not allowed to change it.") }
        guard let old = try? MediaFile(path) else { return tr("It can’t be read.") }
        let ending = (path as NSString).pathExtension.lowercased()
        var tags = old.tags
        // The same thing may have two names.
        let twins = ["track": ["tracknumber"], "disc": ["discnumber"], "album_artist": ["albumartist", "album artist"], "date": ["year", "tyer"]]
        for (name, value) in changes { tags[name] = value; twins[name]?.forEach { tags[$0] = nil } }
        for name in ["encoder", "major_brand", "minor_version", "compatible_brands", "creation_time", "handler_name", "vendor_id", "metadata_block_picture"] { tags[name] = nil }
        if ["ogg", "oga", "opus"].contains(ending), let cover = picture ?? old.cover { tags["metadata_block_picture"] = block(cover) }
        let work = NSTemporaryDirectory() + "/larkspur-music-" + UUID().uuidString
        guard (try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else { return tr("There is no room for temporary files.") }
        defer { try? FileManager.default.removeItem(atPath: work) }
        let image = picture.map { _ in work + "/cover" }
        guard FileManager.default.createFile(atPath: work + "/tags", contents: Data(list(tags).utf8)), image.map({ FileManager.default.createFile(atPath: $0, contents: picture) }) ?? true else { return tr("There is no room for temporary files.") }
        let partial = (path as NSString).deletingLastPathComponent + "/.\(UUID().uuidString).\(ending)"
        defer { unlink(partial) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments(path, tags: work + "/tags", picture: image, into: partial)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return tr("The program “ffmpeg” can’t be started.") }
        process.waitUntilExit()
        // Only a whole file takes the place of the old one.
        guard process.terminationStatus == 0, let new = try? MediaFile(partial), new.hasSound, abs(new.duration - old.duration) < max(0.5, old.duration * 0.01),
              changes.allSatisfy({ $1.isEmpty || new.tags[$0] != nil || $0 == "compilation" }) else { return tr("Names can’t be written into a file of this kind.") }
        if let s = try? FileManager.default.attributesOfItem(atPath: path), let mode = s[.posixPermissions] { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: partial) }
        return rename(partial, path) == 0 ? nil : tr("It could not be replaced.")
    }
}
