import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// Writes a film smaller, or only its sound, in formats that play everywhere.
enum Exporter {
    /// Quarter turns to the right and mirrors.
    struct Turn: Equatable { var quarters = 0, flipsAcross = false, flipsDown = false }
    /// What ffmpeg makes of it, in this order: the mirrors are of the film as it is in the file.
    static func filters(_ t: Turn) -> [String] {
        (t.flipsAcross ? ["hflip"] : []) + (t.flipsDown ? ["vflip"] : []) + [[], ["transpose=1"], ["hflip", "vflip"], ["transpose=2"]][((t.quarters % 4) + 4) % 4]
    }
    enum Form: Equatable {
        case film(lines: Int), sound, whole
        var title: String { switch self { case .film(let lines): "\(lines)p…"; case .sound: tr("Sound Only…"); case .whole: tr("Save…") } }
        var ending: String { self == .sound ? "m4a" : "mp4" }
        func name(_ path: String) -> String {
            let bare = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return switch self { case .film(let lines): "\(bare) (\(lines)p).mp4"; case .sound: bare + ".m4a"; case .whole: tr("\(bare) edited", context: "file name") + ".mp4" }
        }
    }
    static let sizes = [2160, 1080, 720, 480]
    /// Nothing is made larger than it is. The smaller side counts, as films may stand upright.
    static func forms(width: Int, height: Int, hasSound: Bool) -> [Form] {
        let lines = min(width, height)
        var forms: [Form] = lines <= 0 ? [] : sizes.filter { $0 <= lines }.map { .film(lines: $0) }
        if lines > 0, !sizes.contains(lines) { forms.insert(.film(lines: lines / 2 * 2), at: 0) }
        return forms + (hasSound ? [.sound] : [])
    }
    static func arguments(_ path: String, _ form: Form, _ turn: Turn = Turn(), into out: String) -> [String] {
        let turned = filters(turn).map { "," + $0 }.joined()
        let start = ["-y", "-nostdin", "-loglevel", "error", "-progress", "pipe:1", "-i", "file:" + path]
        let end = ["-c:a", "aac", "-b:a", "192k", "-map_metadata", "0", "-movflags", "+faststart", "file:" + out]
        switch form {
        case .sound: return start + ["-vn", "-sn", "-map", "0:a:0"] + end
        case .whole:
            return start + ["-map", "0:V:0", "-map", "0:a:0?", "-sn", "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2,setsar=1" + turned,
                            "-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p"] + end
        case .film(let lines):
            // V leaves out covers. Both sides have to be even.
            return start + ["-map", "0:V:0", "-map", "0:a:0?", "-sn",
                            "-vf", "scale='if(gt(iw,ih),-2,trunc(min(iw,\(lines))/2)*2)':'if(gt(iw,ih),trunc(min(ih,\(lines))/2)*2,-2)':flags=bicubic,setsar=1" + turned,
                            "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p"] + end
        }
    }
    /// One picture as PNG, turned as it is shown. Slow: not on the main thread.
    static func picture(_ path: String, at time: Double, _ turn: Turn) -> Data? {
        guard let program = Launcher.find("ffmpeg") else { return nil }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = ["-nostdin", "-loglevel", "error", "-ss", String(format: "%.3f", max(0, time)), "-i", "file:" + path, "-map", "0:V:0", "-frames:v", "1",
                       "-vf", (["setsar=1"] + filters(turn)).joined(separator: ","), "-f", "image2pipe", "-c:v", "png", "pipe:1"]
        (p.standardInput, p.standardOutput, p.standardError) = (FileHandle.nullDevice, out, FileHandle.nullDevice)
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 && data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? data : nil
    }
    /// How far it is, from a line of what the program tells.
    static func seconds(_ line: Substring) -> Double? {
        guard line.hasPrefix("out_time_us="), let n = Double(line.dropFirst(12)), n >= 0 else { return nil }
        return n / 1e6
    }

    static func ask(_ owner: PlayerWindow, _ form: Form) {
        let path = owner.file.path, length = owner.duration, turn = owner.turn
        FileDialog.save(tr("Export"), name: form.name(path), in: (path as NSString).deletingLastPathComponent, on: owner.window) { answer in
            guard var out = answer?.files.first else { return }
            if (out as NSString).pathExtension.lowercased() != form.ending {
                out += "." + form.ending
                // The question whether to replace was asked for another name.
                guard !FileManager.default.fileExists(atPath: out) else {
                    Alert(tr("“\((out as NSString).lastPathComponent)” exists already."), message: tr("Choose another name."), style: .warning).show(on: owner.window)
                    return
                }
            }
            guard !FilmWriter.isSame(out, path) else {
                Alert(tr("The film can’t replace itself."), message: tr("Choose another name."), style: .warning).show(on: owner.window)
                return
            }
            owner.player.pause()
            let writer = FilmWriter(), bar = ProgressBar(0), alert = Alert(tr("Exporting “\((out as NSString).lastPathComponent)”…"), message: tr("The film can be watched again when this is done."))
            alert.extra = bar
            let sheet = alert.button(tr("Cancel"), role: .cancel) { writer.cancel() }.show(on: owner.window)
            writer.onTime = { if length > 0 { bar.value = min(1, $0 / length) } }
            writer.write(into: out, { arguments(path, form, turn, into: $0) }) { problem in
                sheet.close()
                if let problem { Alert(tr("“\((out as NSString).lastPathComponent)” could not be exported."), message: problem, style: .warning).show(on: owner.window) }
                else if !writer.isCancelled { if form == .whole { owner.saved() }; FilesApp.show([out]) }
            }
        }
    }
}

/// Runs ffmpeg. The file has its name only once it is complete.
final class FilmWriter: @unchecked Sendable {
    private(set) var isCancelled = false
    var onTime: (Double) -> Void = { _ in }
    private let process = Process()

    static func isSame(_ a: String, _ b: String) -> Bool { URL(fileURLWithPath: a).resolvingSymlinksInPath().path == URL(fileURLWithPath: b).resolvingSymlinksInPath().path }
    func cancel() { isCancelled = true; if process.isRunning { process.terminate() } }

    func write(into out: String, _ arguments: (String) -> [String], _ done: @escaping (String?) -> Void) {
        guard let program = Launcher.find("ffmpeg") else { return done(tr("The program “ffmpeg” is missing, which writes films.")) }
        let partial = (out as NSString).deletingLastPathComponent + "/.\(UUID().uuidString)." + (out as NSString).pathExtension
        let problems = Pipe(), news = Pipe(), loop = Application.shared.loop, said = Said()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments(partial)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, news, problems)
        news.fileHandleForReading.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty { file.readabilityHandler = nil; return }
            if let time = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap(Exporter.seconds).last { loop.post { self.onTime(time) } }
        }
        // Read while it runs, or much of it would make the program wait for ever.
        problems.fileHandleForReading.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty { file.readabilityHandler = nil } else { said.add(data) }
        }
        process.terminationHandler = { process in
            let status = process.terminationStatus
            loop.post {
                guard !self.isCancelled, status == 0, rename(partial, out) == 0 else {
                    unlink(partial)
                    let words = said.text
                    return done(self.isCancelled ? nil : words.contains("No space left") ? tr("There is no space left for it.")
                        : words.contains("Permission denied") ? tr("You are not allowed to save it there.") : tr("A file of this kind can’t be written."))
                }
                done(nil)
            }
        }
        do { try process.run() } catch { done(tr("The program “ffmpeg” can’t be started.")) }
    }

    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ more: Data) { lock.withLock { if data.count < 65536 { data.append(more) } } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }
}
