import Foundation
import LarkspurKit

/// Files of the desktop gathered into piles by what they are, by date or by tag.
/// Folders, apps and disks stay on their own, as does a pile of one.
public enum DesktopStacks {
    public enum Key: String, Codable, CaseIterable, Sendable {
        case kind, modified, created, tags
        public var title: String {
            switch self {
            case .kind: tr("Kind")
            case .modified: tr("Date Modified")
            case .created: tr("Date Created")
            case .tags: tr("Tags")
            }
        }
    }

    /// One pile: what it is called, and its files, the newest first.
    public struct Stack: Equatable, Sendable {
        public var key: String, title: String, files: [FileEntry]
        public var entry: FileEntry { FileEntry(stack: title, key: key) }
    }

    /// The paths of piles begin with this, which no real path does.
    public static let prefix = "stack:"
    public static func isStack(_ path: String) -> Bool { path.hasPrefix(prefix) }

    /// The piles, in the order they are shown, and the files that stay alone.
    public static func gather(_ files: [FileEntry], by key: Key, now: Date = Date(), calendar: Calendar = .current) -> (stacks: [Stack], alone: [FileEntry]) {
        var groups: [String: (title: String, order: Double, files: [FileEntry])] = [:], alone: [FileEntry] = []
        for file in files {
            if file.isFolder || file.isApp || file.isDisk || file.isServer || file.isStack { alone.append(file); continue }
            let (id, title, order) = group(of: file, by: key, now: now, calendar: calendar)
            groups[id, default: (title, order, [])].files.append(file)
        }
        var stacks: [Stack] = []
        for (id, group) in groups.sorted(by: { ($0.value.order, $0.value.title) < ($1.value.order, $1.value.title) }) {
            let newest = group.files.sorted { ($0.modified, $1.name) > ($1.modified, $0.name) }
            if newest.count == 1 { alone.append(newest[0]) } else { stacks.append(Stack(key: key.rawValue + "/" + id, title: group.title, files: newest)) }
        }
        alone.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (stacks, alone)
    }

    /// Which pile a file goes into: an id, its title, and where it stands among the others.
    static func group(of file: FileEntry, by key: Key, now: Date, calendar: Calendar) -> (String, String, Double) {
        switch key {
        case .kind:
            let kind = kind(of: file)
            return (kind, kind, 0)
        case .tags:
            guard let tag = file.tags.first else { return ("", tr("No Tags"), 1) }
            return ("#" + tag, tag, 0)
        case .modified, .created:
            let seconds = key == .modified ? file.modified : (file.created > 0 ? file.created : file.modified)
            return period(Date(timeIntervalSince1970: seconds), now: now, calendar: calendar)
        }
    }

    /// Today, yesterday, the last week and month, then months of this year and years before.
    static func period(_ date: Date, now: Date, calendar: Calendar) -> (String, String, Double) {
        let today = calendar.startOfDay(for: now), day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if days <= 0 { return ("today", tr("Today"), 0) }
        if days == 1 { return ("yesterday", tr("Yesterday"), 1) }
        if days <= 7 { return ("week", tr("Previous 7 Days"), 2) }
        if days <= 30 { return ("month", tr("Previous 30 Days"), 3) }
        let year = calendar.component(.year, from: date), month = calendar.component(.month, from: date)
        if year == calendar.component(.year, from: now) {
            return ("\(year)-\(month)", calendar.standaloneMonthSymbols[month - 1], 4 + Double(13 - month) / 100)
        }
        return ("\(year)", "\(year)", 5 + Double(10_000 - year) / 100_000)
    }

    /// What a file is, as a person would name a pile of them.
    public static func kind(of file: FileEntry) -> String {
        let ending = file.ending, name = file.name.lowercased()
        if images.contains(ending) { return name.hasPrefix("screenshot") ? tr("Screenshots") : tr("Images") }
        if ending == "pdf" { return tr("PDF Documents") }
        if films.contains(ending) { return name.hasPrefix("screen recording") ? tr("Screen Recordings") : tr("Movies") }
        if music.contains(ending) { return tr("Music") }
        if tables.contains(ending) { return tr("Spreadsheets") }
        if slides.contains(ending) { return tr("Presentations") }
        if documents.contains(ending) { return tr("Documents") }
        if archives.contains(ending) { return tr("Archives") }
        if code.contains(ending) { return tr("Developer") }
        return tr("Other")
    }
    private static let images: Set = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg", "avif", "jxl", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "ico", "psd", "xcf"]
    private static let films: Set = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg", "ogv", "wmv", "3gp", "ts"]
    private static let music: Set = ["mp3", "m4a", "flac", "ogg", "oga", "opus", "wav", "aac", "aif", "aiff", "alac", "wma", "mid", "midi"]
    private static let tables: Set = ["xls", "xlsx", "ods", "csv", "tsv", "numbers"]
    private static let slides: Set = ["ppt", "pptx", "odp", "key"]
    private static let documents: Set = ["txt", "md", "markdown", "rtf", "doc", "docx", "odt", "pages", "epub", "tex", "html", "htm", "eml", "vcf", "ics"]
    private static let archives: Set = ["zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "iso", "img", "dmg", "deb", "rpm", "flatpakref"]
    private static let code: Set = ["swift", "py", "js", "ts", "c", "h", "cc", "cpp", "hpp", "m", "mm", "rs", "go", "java", "kt", "rb", "php", "sh", "json", "xml", "yaml", "yml", "toml", "css", "sql", "lua", "pl"]
}
