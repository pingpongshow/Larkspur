import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// Changes what the files say about one song or many. What differs among many
/// stays as it is, unless something is typed.
enum EditSheet {
    private struct Line { var name: String, tag: String, get: (Song) -> String }
    private static func number(_ n: Int) -> String { n > 0 ? "\(n)" : "" }
    private static let lines = [
        Line(name: tr("Title"), tag: "title") { $0.title }, Line(name: tr("Artist"), tag: "artist") { $0.artist }, Line(name: tr("Album"), tag: "album") { $0.album },
        Line(name: tr("Album artist"), tag: "album_artist") { $0.albumArtist }, Line(name: tr("Genre"), tag: "genre") { $0.genre }, Line(name: tr("Year"), tag: "date") { number($0.year) },
        Line(name: tr("Track"), tag: "track") { number($0.track) }, Line(name: tr("Disc"), tag: "disc") { number($0.disc) },
    ]
    static func show(_ songs: [Song], _ owner: MusicWindow) {
        guard !songs.isEmpty else { return }
        var fields: [(line: Line, old: String, field: TextField)] = [], rows: [View] = []
        for line in lines where songs.count == 1 || !["title", "track"].contains(line.tag) {
            let all = Set(songs.map(line.get)), old = all.count == 1 ? all.first! : "", field = TextField(old, placeholder: all.count > 1 ? tr("Different") : "")
            field.accessibilityLabel = line.name
            fields.append((line, old, field))
            rows.append(Row(line.name, share: 0.66, field))
        }
        let cover = CoverField(songs.first { !$0.cover.isEmpty }?.cover ?? "", songs[0].albumName, owner), together = Switch(isOn: songs.allSatisfy(\.isCompilation)), wasTogether = together.isOn
        rows.append(Row(tr("Songs of different artists"), note: tr("Keeps the album together."), together))
        let progress = ProgressBar(0), save = Button(tr("Save"), style: .prominent) {}, cancel = Button(tr("Cancel")) {}
        progress.isHidden = true
        let heading = Label(songs.count == 1 ? tr("Edit Names") : tr("Edit \(songs.count) Songs", one: "Edit \(songs.count) Song", count: songs.count), font: Font(size: 15, weight: 700))
        let foot = Stack(.horizontal, spacing: 10, [progress, Spacer(), cancel, save]), card = Card(rows)
        let side = Stack(.vertical, spacing: 10, alignment: .center, [cover])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [heading, Stack(.horizontal, spacing: 16, alignment: .leading, [side, card]).stretching(card), foot])
        let size = Size(600, stack.naturalSize(forWidth: 600).height.rounded(.up)), sheet = Window(title: tr("Edit Names"), size: size, minimumSize: size, kind: .sheet(on: owner.window))
        save.isDefault = true
        sheet.content.addSubview(Filling(stack))
        cancel.action = { [unowned sheet] in sheet.close() }
        save.action = { [unowned sheet, unowned owner] in
            var changes: [String: String] = [:]
            for f in fields { let new = f.field.text.trimmingCharacters(in: .whitespacesAndNewlines); if new != f.old { changes[f.line.tag] = new } }
            if together.isOn != wasTogether { changes["compilation"] = together.isOn ? "1" : "" }
            let picture = cover.chosen.flatMap { FileManager.default.contents(atPath: $0) }
            guard !changes.isEmpty || picture != nil else { return sheet.close() }
            for f in fields { f.field.isEnabled = false }
            (save.isEnabled, cancel.isEnabled, progress.isHidden) = (false, false, false)
            let loop = Application.shared.loop, paths = songs.map(\.path), window = owner.window
            loop.inBackground({ () -> [(String, String)] in
                var problems: [(String, String)] = []
                for (i, path) in paths.enumerated() {
                    if let p = Tags.write(path, changes, picture: picture) { problems.append((path, p)) }
                    loop.post { progress.value = Double(i + 1) / Double(paths.count) }
                }
                return problems
            }) { problems in
                sheet.close()
                Library.shared.look()
                if let first = problems.first {
                    Alert(problems.count == 1 ? tr("“\((first.0 as NSString).lastPathComponent)” was not changed.") : tr("\(problems.count) songs were not changed.", one: "\(problems.count) song was not changed.", count: problems.count), message: first.1, style: .warning).show(on: window)
                }
            }
        }
        sheet.focus(fields[0].field)
    }
}

/// Shows the cover, and takes another one by a click or a drop.
private final class CoverField: PressControl {
    private let path: String, name: String
    private unowned let owner: MusicWindow
    private(set) var chosen: String? { didSet { setNeedsDisplay() } }
    private static let endings = ["jpg", "jpeg", "png"]
    private var observation: Observation?
    init(_ path: String, _ name: String, _ owner: MusicWindow) {
        (self.path, self.name, self.owner) = (path, name, owner)
        super.init()
        observation = Covers.shared.onLoad.add { [unowned self] in setNeedsDisplay() }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(130, 130) }
    override var ringRadius: Double { 10 }
    override var accessibility: Accessibility? { var e = Accessibility(.button, label: tr("Cover")); (e.description, e.actions) = (tr("Choose another picture"), [.press]); return e }
    override func press() { FileDialog.open(tr("Choose a Cover"), kinds: tr("Pictures"), endings: Self.endings, several: false, on: window) { [weak self] in if let f = $0.first { self?.chosen = f } } }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { if let f = files.first(where: { Self.endings.contains(($0 as NSString).pathExtension.lowercased()) }) { chosen = f } }
    override func draw(_ canvas: Canvas) { canvas.cover(chosen ?? path, name: name, in: bounds.insetBy(1), radius: 9, scale: pixelScale); drawFocusRing(canvas) }
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let new = Window(title: tr("Music Settings"), size: Size(480, 300), minimumSize: Size(480, 300), kind: .settings)
        new.onClose = { window = nil }
        window = new
        fill()
    }
    private static func fill() {
        guard let window else { return }
        let even = Switch(isOn: MusicSettings.now.evensLoudness) { on in MusicSettings.change { $0.evensLoudness = on } }
        let home = NSHomeDirectory(), folders = Library.folders
        func short(_ path: String) -> String { path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path }
        let rows = folders.enumerated().map { i, path -> Row in
            i == 0 ? Row(short(path), note: tr("New music is copied here.")) : Row(short(path), Button(tr("Remove")) {
                MusicSettings.change { $0.folders.removeAll { $0 == path } }; Library.shared.look(); fill()
            })
        }
        let add = Button(tr("Add Folder…")) {
            FileDialog.openFolder(tr("Add Folder"), on: window) { path in
                // A folder in another one is there already.
                guard !Library.folders.contains(where: { path == $0 || path.hasPrefix($0 + "/") }), path != "/", path != home else { return }
                MusicSettings.change { $0.folders.append(path) }; Library.shared.look(); fill()
            }
        }
        let now = MusicSettings.now
        let seconds = Label(tr("\(Int(now.crossfadeSeconds)) s", context: "seconds"), font: Font(size: 13), isSecondary: true)
        let length = Slider(now.crossfadeSeconds, in: 1...12, step: 1)
        length.accessibilityLabel = tr("Crossfade length")
        length.isEnabled = now.crossfades
        length.onChange = { v in
            MusicSettings.change { $0.crossfadeSeconds = v }
            seconds.text = tr("\(Int(v)) s", context: "seconds")
            seconds.superview?.setNeedsLayout()
            Playback.shared.crossfadeChanged()
        }
        let cross = Switch(isOn: now.crossfades) { on in
            MusicSettings.change { $0.crossfades = on }
            length.isEnabled = on
            Playback.shared.crossfadeChanged()
        }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Heading(tr("Playback")),
            Card([Row(tr("Crossfade songs"), note: tr("The end of a song fades into the next one. Songs of an album that follow each other are not faded."), cross),
                  Row(tr("Duration", context: "crossfade"), share: 0.5, seconds, length),
                  Row(tr("Play everything equally loud"), note: tr("For songs whose file says how loud they are (ReplayGain)."), even)]),
            Heading(tr("Music Folders")), Card(rows), Stack(.horizontal, [Spacer(), add])])
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(stack))
        window.resizeContent(to: Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up)))
    }
}
