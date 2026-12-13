import Foundation
@_spi(Shell) import LarkspurKit

/// Small versions of pictures. Reading one that is damaged on purpose must not
/// take the menu bar down, so a process of its own does it.
enum Thumbnail {
    static let endings: Set = ["png", "jpg", "jpeg", "webp", "svg"]
    private static let flag = "--thumbnail"
    private static let largest = 1024
    /// So that a folder full of photos does not keep the whole computer busy.
    private static let turns = DispatchSemaphore(value: 3)

    /// Waits for the result; not for the main thread.
    static func make(_ path: String, pixels: Int) -> Image? {
        turns.wait()
        defer { turns.signal() }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        process.arguments = [flag, path, String(min(pixels, largest))]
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

    /// The other side. Returns false if this process was not started for it.
    static func runIfAsked() -> Bool {
        let words = CommandLine.arguments
        guard words.count == 4, words[1] == flag, let size = Int(words[3]), (1...largest).contains(size) else { return false }
        // No picture needs more than this.
        var memory = rlimit(rlim_cur: 2 << 30, rlim_max: 2 << 30), time = rlimit(rlim_cur: 8, rlim_max: 8)
        setrlimit(__rlimit_resource_t(RLIMIT_AS.rawValue), &memory)
        setrlimit(__rlimit_resource_t(RLIMIT_CPU.rawValue), &time)
        guard let image = Image(path: words[2], fitting: size, size),
              let pixels = Image.render(width: image.width, height: image.height, { $0.draw(image, in: Rect(0, 0, Double(image.width), Double(image.height))) })
        else { exit(1) }
        var out = Data()
        for n in [Int32(image.width), Int32(image.height)] { withUnsafeBytes(of: n) { out.append(contentsOf: $0) } }
        pixels.withUnsafeBytes { out.append(contentsOf: $0) }
        FileHandle.standardOutput.write(out)
        return true
    }
}
