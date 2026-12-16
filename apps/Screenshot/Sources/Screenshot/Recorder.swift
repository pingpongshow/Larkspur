import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Makes a film of a screen or a part of it. Only what has changed becomes a new
/// picture in it, so a screen that stands still costs next to nothing.
final class Recorder {
    private let connection: Connection, screen: Screen, area: Rect?, pointer: Bool, sound: Bool, path: String
    /// Why it failed, or nil, and the first picture.
    var onEnd: (String?, Raster?) -> Void = { _, _ in }
    private var encoder: Encoder?, frames: [Pixels] = [], last: Pixels?, first: Raster?
    private var isStopping = false, isOver = false, lastTime = 0.0
    private var border: ScreenCover?

    init(_ connection: Connection, _ screen: Screen, area: Rect?, pointer: Bool, sound: Bool, _ path: String) {
        (self.connection, self.screen, self.pointer, self.sound, self.path) = (connection, screen, pointer, sound, path)
        self.area = area.map { Rect($0.x.rounded(), $0.y.rounded(), max(8, $0.width.rounded()), max(8, $0.height.rounded())) }
    }

    func start() {
        if let area, let cover = ScreenCover(tr("Recorded Area"), on: screen, content: Border(area)) {
            cover.touchable = []
            cover.show()
            border = cover
        }
        next(isFirst: true)
    }
    func stop() {
        guard !isStopping else { return }
        isStopping = true
        // The last picture stays until now.
        if let last, encoder?.isBusy == false { encoder?.add(last) {} }
        guard let encoder else { return end(nil) }
        encoder.finish()
    }
    func screensChanged() { if !Application.shared.screens.contains(where: { $0 === screen }) { stop() } }

    private func next(isFirst: Bool) {
        guard !isStopping else { return }
        connection.take(screen, area: area, pointer: pointer, onChange: !isFirst, reusing: frames.popLast()) { [weak self] pixels in
            guard let self, !isOver else { return }
            guard let pixels else { return isFirst ? end(tr("The screen could not be read.")) : stop() }
            got(pixels, isFirst)
        }
    }
    private func got(_ pixels: Pixels, _ isFirst: Bool) {
        if isFirst {
            first = pixels.raster(isOpaque: true).scaled(to: min(pixels.width, 800), max(1, pixels.height * min(pixels.width, 800) / pixels.width))
            let new = Encoder(width: pixels.width, height: pixels.height, sound: sound, to: path)
            new.onEnd = { [weak self] problem in self?.end(problem) }
            guard new.start() else { return end(tr("The program “ffmpeg” is missing, which makes films.")) }
            encoder = new
        }
        // Another size means that the display has changed. A film has only one.
        guard let encoder, (pixels.width, pixels.height) == (encoder.width, encoder.height) else { return stop() }
        guard !isStopping else { return }
        if let last { frames.append(last) }
        last = pixels
        let pace = pixels.width * pixels.height > 2_600_000 ? 1.0 / 30 : 1.0 / 60
        encoder.add(pixels) { [weak self] in
            // If the computer cannot keep up there are fewer pictures, never a longer wait for the rest.
            guard let self else { return }
            let pause = max(0, lastTime + pace - EventLoop.now)
            if pause < 0.001 { lastTime = EventLoop.now; next(isFirst: false) }
            else { Application.shared.loop.schedule(after: pause) { [weak self] in self?.lastTime = EventLoop.now; self?.next(isFirst: false) } }
        }
    }
    private func end(_ problem: String?) {
        guard !isOver else { return }
        (isOver, isStopping) = (true, true)
        border?.close()
        if problem != nil { unlink(path) }
        onEnd(problem, first)
    }

    /// Shows which part is in the film.
    private final class Border: View {
        private let area: Rect
        init(_ area: Rect) { self.area = area; super.init() }
        override func draw(_ canvas: Canvas) {
            let dark = Color(0, 0, 0, 0.28), r = area
            canvas.fill(Rect(0, 0, bounds.width, r.y), dark)
            canvas.fill(Rect(0, r.y + r.height, bounds.width, bounds.height - r.y - r.height), dark)
            canvas.fill(Rect(0, r.y, r.x, r.height), dark)
            canvas.fill(Rect(r.x + r.width, r.y, bounds.width - r.x - r.width, r.height), dark)
            canvas.stroke(r.insetBy(-1), width: 1.5, Color(1, 1, 1, 0.8))
        }
    }
}

/// ffmpeg, which gets the pixels through a pipe.
final class Encoder {
    let width, height: Int
    private let sound: Bool, path: String
    private let process = Process(), pipe = Pipe(), problems = Pipe()
    private let queue = DispatchQueue(label: "film") // never shown
    private(set) var isBusy = false
    private var isFinished = false
    /// What went wrong, or nil. The file is complete then.
    var onEnd: (String?) -> Void = { _ in }

    init(width: Int, height: Int, sound: Bool, to path: String) { (self.width, self.height, self.sound, self.path) = (width, height, sound, path) }

    static func arguments(width: Int, height: Int, sound: Bool, to path: String) -> [String] {
        // Pictures count from when they arrive.
        ["-y", "-nostdin", "-loglevel", "error", "-use_wallclock_as_timestamps", "1", "-f", "rawvideo", "-pixel_format", "bgr0", "-video_size", "\(width)x\(height)", "-framerate", "60", "-thread_queue_size", "4", "-i", "pipe:0"]
            + (sound ? ["-use_wallclock_as_timestamps", "1", "-f", "pulse", "-thread_queue_size", "1024", "-i", "default", "-c:a", "aac", "-b:a", "160k", "-shortest"] : [])
            // Its colors take up half as many pixels, so both sides have to be even.
            + ["-vf", "crop=trunc(iw/2)*2:trunc(ih/2)*2,setpts=PTS-STARTPTS,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", "-fps_mode", "vfr",
               "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart", path]
    }
    func start() -> Bool {
        guard let program = Launcher.find("ffmpeg") else { return false }
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = Self.arguments(width: width, height: height, sound: sound, to: path)
        (process.standardInput, process.standardOutput, process.standardError) = (pipe, FileHandle.nullDevice, problems)
        let loop = Application.shared.loop
        process.terminationHandler = { [problems] process in
            let said = String(decoding: problems.fileHandleForReading.availableData, as: UTF8.self), status = process.terminationStatus
            loop.post { [weak self] in
                guard let self else { return }
                let isBroken = status != 0 || !FileManager.default.fileExists(atPath: path)
                if isBroken { FileHandle.standardError.write(Data("ffmpeg ended with \(status): \(said)\n".utf8)) }
                onEnd(!isBroken ? nil : said.contains("No space left") ? tr("There is no space left for it.") : sound && said.contains("pulse") ? tr("The microphone can’t be used.") : tr("The film could not be written."))
            }
        }
        return (try? process.run()) != nil
    }
    /// `done` runs when the next one may come.
    func add(_ pixels: Pixels, _ done: @escaping () -> Void) {
        guard !isFinished else { return }
        isBusy = true
        let out = pipe.fileHandleForWriting.fileDescriptor, loop = Application.shared.loop
        queue.async {
            var sent = 0
            while sent < pixels.bytes {
                let n = write(out, pixels.memory + sent, pixels.bytes - sent)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { break }
                sent += n
            }
            loop.post { [weak self] in self?.isBusy = false; done() }
        }
    }
    func finish() {
        guard !isFinished else { return }
        isFinished = true
        queue.async { [pipe] in try? pipe.fileHandleForWriting.close() }
    }
}
