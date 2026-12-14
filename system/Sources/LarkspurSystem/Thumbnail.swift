import CFiles
import Foundation
@_spi(Shell) import LarkspurKit

/// Small versions of pictures. Reading one that is damaged on purpose must not
/// take the menu bar down or reach anything of the user, so a process of its own does
/// it, which can read that file, write in a folder that goes, and reach nobody.
public enum Thumbnail {
    public static let endings: Set = ["png", "jpg", "jpeg", "webp", "svg"], fonts: Set = ["ttf", "otf", "ttc", "otc"]
    /// What other programs draw for us, if they are installed. `%i` is the file,
    /// `%o` a picture to make, `%s` its size and `%p` the page.
    private static let helpers: [(endings: Set<String>, words: [String])] = [
        (["pdf"], ["pdftocairo", "-png", "-singlefile", "-f", "%p", "-scale-to", "%s", "%i", "%o"]),
        (["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg", "wmv", "ogv", "3gp"], ["ffmpegthumbnailer", "-i", "%i", "-o", "%o.png", "-s", "%s"]),
        (["gif", "bmp", "tif", "tiff", "ico", "heic", "heif", "avif", "xpm", "pnm", "ppm", "tga"], ["gdk-pixbuf-thumbnailer", "-s", "%s", "%i", "%o.png"]),
    ]
    private static func helper(_ ending: String) -> [String]? { helpers.first { $0.endings.contains(ending) && Launcher.find($0.words[0]) != nil }?.words }
    /// Whether there is a picture of files with this ending.
    public static func canDraw(_ ending: String) -> Bool { endings.contains(ending) || fonts.contains(ending) || helper(ending) != nil }
    private static let flag = "--thumbnail", infoFlag = "--document-info"
    public static let largest = 4096
    /// So that a folder full of photos does not keep the whole computer busy.
    private static let turns = DispatchSemaphore(value: 3)

    /// Waits for the result; not for the main thread.
    public static func make(_ path: String, pixels: Int, page: Int = 1) -> Image? {
        turns.wait()
        defer { turns.signal() }
        // The only place where it can write.
        var name = Array((NSTemporaryDirectory() + "/larkspur-XXXXXX").utf8CString)
        guard mkdtemp(&name) != nil else { return nil }
        let folder = String(cString: name)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        process.arguments = [flag, path, String(min(pixels, largest)), String(page), folder]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 10)
        timer.setEventHandler { process.terminate() }
        timer.resume()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationStatus == 0, data.count > 8 else { return nil }
        let (w, h) = data.withUnsafeBytes { (Int($0.load(as: Int32.self)), Int($0.load(fromByteOffset: 4, as: Int32.self))) }
        guard (1...largest).contains(w), (1...largest).contains(h), data.count == 8 + w * h * 4 else { return nil }
        return Data(data.dropFirst(8)).withUnsafeBytes { Image(pixels: $0, width: w, height: h) }
    }

    /// One that was made before if there is one, or else a new one that is kept. Not for the main thread.
    public static func kept(_ path: String, pixels: Int) -> Image? { ThumbnailStore.picture(of: path, pixels: pixels) { make(path, pixels: $0) } }

    /// How many pages a document has, and the shape of the first one.
    public static func pages(_ path: String) -> (count: Int, width: Double, height: Double) {
        let process = Process(), output = Pipe()
        guard Launcher.find("pdfinfo") != nil else { return (1, 1, 1.414) }
        process.executableURL = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        process.arguments = [infoFlag, path]
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
        (process.standardOutput, process.standardError) = (output, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return (1, 1, 1.414) }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        func line(_ name: String) -> [Substring] { text.split(separator: "\n").first { $0.hasPrefix(name) }?.dropFirst(name.count).split(separator: " ") ?? [] }
        let size = line("Page size:"), turn = line("Page rot:").first.flatMap { Int($0) } ?? 0
        var shape = (size.first.flatMap { Double($0) } ?? 1, size.count > 2 ? Double(size[2]) ?? 1.414 : 1.414)
        if turn % 180 != 0 { shape = (shape.1, shape.0) }
        guard shape.0 > 0, shape.1 > 0 else { shape = (1, 1.414); return (1, 1, 1.414) }
        return (max(1, line("Pages:").first.flatMap { Int($0) } ?? 1), shape.0, shape.1)
    }

    /// The other side. Returns false if this process was not started for it.
    public static func runIfAsked() -> Bool {
        let words = CommandLine.arguments
        if words.count == 3, words[1] == infoFlag {
            limit()
            guard lock(words[2], folder: nil), let program = Launcher.find("pdfinfo") else { exit(1) }
            var given: [UnsafeMutablePointer<CChar>?] = [strdup(program), strdup(words[2]), nil]
            execv(program, &given)
            exit(1)
        }
        guard words.count == 6, words[1] == flag, let size = Int(words[3]), let page = Int(words[4]), (1...largest).contains(size) else { return false }
        limit()
        var picture = words[2]
        let folder = words[5]
        // Programs that keep something do so there.
        for name in ["TMPDIR", "HOME", "XDG_CACHE_HOME"] { setenv(name, folder, 1) }
        guard lock(picture, folder: folder) else { exit(1) }
        let ending = (picture as NSString).pathExtension.lowercased()
        if !endings.contains(ending), let words = helper(ending) {
            let out = folder + "/picture", program = Launcher.find(words[0])!
            // Foundation would want connections for this.
            var given: [UnsafeMutablePointer<CChar>?] = ([program] + words.dropFirst().map {
                $0.replacingOccurrences(of: "%s", with: String(size)).replacingOccurrences(of: "%p", with: String(page)).replacingOccurrences(of: "%o", with: out).replacingOccurrences(of: "%i", with: picture)
            }).map { strdup($0) } + [nil]
            guard larkspur_run(program, &given) == 0 else { exit(1) }
            picture = out + ".png"
        }
        if fonts.contains(ending) {
            guard let font = FontFile(picture), let pixels = letters(of: font, size) else { exit(1) }
            write(pixels, size, size)
            exit(0)
        }
        guard let image = Image(path: picture, fitting: size, size),
              let pixels = Image.render(width: image.width, height: image.height, { $0.draw(image, in: Rect(0, 0, Double(image.width), Double(image.height))) })
        else { exit(1) }
        write(pixels, image.width, image.height)
        exit(0)
    }
    /// No picture needs more than this.
    private static func limit() {
        var memory = rlimit(rlim_cur: 2 << 30, rlim_max: 2 << 30), time = rlimit(rlim_cur: 8, rlim_max: 8)
        setrlimit(__rlimit_resource_t(RLIMIT_AS.rawValue), &memory)
        setrlimit(__rlimit_resource_t(RLIMIT_CPU.rawValue), &time)
        var none = rlimit(rlim_cur: 0, rlim_max: 0)
        setrlimit(__rlimit_resource_t(RLIMIT_CORE.rawValue), &none)
    }
    /// For good. Without it nothing unknown is opened.
    private static func lock(_ file: String, folder: String?) -> Bool { larkspur_lock_down(file, folder) == 0 }
    /// Two letters of a font on a sheet of paper.
    private static func letters(of font: FontFile, _ size: Int) -> [UInt32]? {
        let side = Double(size), sheet = Rect(side * 0.12, 0, side * 0.76, side)
        let text = font.has(0x41) && font.has(0x67) ? "Ag" : String(String.UnicodeScalarView(font.characters.filter { $0 > 0xA0 }.compactMap(Unicode.Scalar.init).filter { $0.properties.isAlphabetic || $0.properties.generalCategory == .otherSymbol }.prefix(1)))
        let large = TextLayout(text, font: Font(font, size: side * 0.42), color: Color(hex: 0x23262E), alignment: .left), fits = min(1, sheet.width * 0.86 / max(1, large.width))
        let layout = fits < 1 ? TextLayout(text, font: Font(font, size: side * 0.42 * fits), color: Color(hex: 0x23262E), alignment: .left) : large
        return Image.render(width: size, height: size) { canvas in
            canvas.fill(sheet, radius: side * 0.03, Color(1, 1, 1))
            canvas.stroke(sheet, radius: side * 0.03, width: max(1, side / 256), Color(0, 0, 0, 0.15))
            canvas.draw(layout, at: Point((side - layout.width) / 2, (side - layout.height) / 2))
        }
    }
    private static func write(_ pixels: [UInt32], _ width: Int, _ height: Int) {
        var out = Data()
        for n in [Int32(width), Int32(height)] { withUnsafeBytes(of: n) { out.append(contentsOf: $0) } }
        pixels.withUnsafeBytes { out.append(contentsOf: $0) }
        FileHandle.standardOutput.write(out)
    }
}
