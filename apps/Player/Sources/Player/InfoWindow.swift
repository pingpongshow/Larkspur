import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// What is known about a film or a piece of music.
final class InfoWindow {
    private static var open: (owner: PlayerWindow, window: Window)?
    static func show(_ owner: PlayerWindow) {
        if let open, open.owner === owner { return open.window.activate() }
        open?.window.close()
        let stack = Stack(.vertical, spacing: 7, insets: Insets(top: 14, left: 16, bottom: 18, right: 16), alignment: .fill, views(owner.file))
        let window = Window(title: tr("\(owner.title) Info"), size: Size(340, stack.naturalSize(forWidth: 340).height.rounded(.up)), minimumSize: Size(340, 160), kind: .settings)
        window.content.addSubview(Filling(ScrollView(stack)))
        window.onClose = { if open?.window === window { open = nil } }
        open = (owner, window)
        window.activate()
    }
    static func facts(_ f: MediaFile) -> [(heading: String, facts: [(String, String)])] {
        func number(_ v: Double, _ digits: Int = 1) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }
        let isRemote = PlayerWindow.address(f.path) != nil
        var file = [(tr("Name"), isRemote ? f.path : (f.path as NSString).lastPathComponent)]
        if !isRemote { file.append((tr("Where"), (f.path as NSString).deletingLastPathComponent)) }
        if f.size > 0 { file.append((tr("Size"), FileSize.text(Int64(f.size)))) }
        if f.duration > 0 { file.append((tr("Length", context: "duration"), clockTime(f.duration))) }
        if f.bitRate > 0 { file.append((tr("Data rate"), tr("\(number(Double(f.bitRate) / 1_000_000, 2)) Mbit/s"))) }
        var out = [(tr("File"), file)]
        if f.hasPictures {
            var film = [(tr("Size"), "\(f.width.formatted()) × \(f.height.formatted())"), (tr("Format"), name(f.pictureCodec))]
            if f.frameRate > 0 { film.append((tr("Frames"), tr("\(number(f.frameRate, 2)) each second"))) }
            out.append((tr("Film"), film))
        }
        if f.hasSound { out.append((tr("Sound"), [(tr("Format"), name(f.soundCodec)), (tr("Channels"), f.channels == 1 ? tr("Mono") : f.channels == 2 ? tr("Stereo") : "\(f.channels)"), (tr("Sampling"), tr("\(number(Double(f.sampleRate) / 1000)) kHz"))])) }
        let known = [("title", tr("Title")), ("artist", tr("Artist")), ("album", tr("Album")), ("genre", tr("Genre")), ("date", tr("Date")), ("composer", tr("Composer")), ("comment", tr("Comment")), ("copyright", tr("Copyright"))]
        let about = known.compactMap { key, name in f.tags[key].flatMap { $0.isEmpty ? nil : (name, $0) } }
        if !about.isEmpty { out.append((tr("About"), about)) }
        return out
    }
    static func name(_ codec: String) -> String {
        ["h264": "H.264", "hevc": "H.265 (HEVC)", "av1": "AV1", "vp9": "VP9", "vp8": "VP8", "mpeg4": "MPEG-4", "mpeg2video": "MPEG-2", "theora": "Theora", "prores": "ProRes", "mjpeg": "Motion JPEG", // Names of formats, the same in every language.
         "aac": "AAC", "mp3": "MP3", "flac": "FLAC", "opus": "Opus", "vorbis": "Vorbis", "alac": "ALAC", "ac3": "Dolby Digital", "eac3": "Dolby Digital Plus"][codec] ?? codec.uppercased() // Names of formats, the same in every language.
    }
    private static func views(_ f: MediaFile) -> [View] {
        var views: [View] = []
        for (heading, facts) in facts(f) {
            if !views.isEmpty { views.append(Rule()) }
            let label = Label(heading, font: Font(size: 12, weight: 600)); label.isHeading = true
            views.append(label)
            for (name, value) in facts { views.append(Fact(name, value, column: 84)) }
        }
        return views
    }
}
