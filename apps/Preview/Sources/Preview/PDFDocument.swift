import Foundation
@_spi(Shell) import LarkspurKit
import class LarkspurPages.PageReader
import class LarkspurPages.PageText
import LarkspurSystem

/// Pages of a PDF file. What is marked in them, how they are turned and in which
/// order they lie can be changed.
final class PDFDocument: Document {
    struct Info: Decodable {
        struct Page: Decodable { var width, height: Double, label: String }
        struct Entry: Decodable { var title: String, level: Int, page: Int?, y: Double?, uri: String? }
        var pages: [Page], title, author: String, mayCopy, mayChange: Bool, outline: [Entry]
    }
    struct Link { var box: Rect, uri: String?, page: Int?, y: Double? }
    struct Mark: Codable, Equatable {
        var kind: String, color: String, boxes: [[Double]]
        func contains(_ p: Point) -> Bool { boxes.contains { $0.count == 4 && p.x >= $0[0] && p.x <= $0[2] && p.y >= $0[1] && p.y <= $0[3] } }
    }
    struct Page: Equatable { var origin: Int, quarters: Int, id: Int }

    let info: Info
    private(set) var pages: [Page]
    /// One draws and changes the pages, the other one finds text meanwhile.
    private let drawing: PageReader, reading: PageReader
    private let file: FileHandle, password: String
    private var marked = 0

    // MARK: Opening

    enum Trouble { case unreadable, password, damaged }
    static func open(_ path: String, password: String = "", _ done: @escaping (PDFDocument?, Trouble) -> Void) {
        // It stays the same file if another app puts a new one in its place.
        guard let file = FileHandle(forReadingAtPath: path) else { return done(nil, .unreadable) }
        let same = "/proc/\(getpid())/fd/\(file.fileDescriptor)", drawing = PageReader(same)
        drawing.ask(["open", password], { try? JSONDecoder().decode(Info.self, from: $0) }) { answer in
            switch answer {
            case .success(let info) where !info.pages.isEmpty: done(PDFDocument(path, info, file, password, drawing, PageReader(same)), .damaged)
            case .failure(.said("password")): done(nil, .password)
            case .failure(.said("unreadable")): done(nil, .unreadable)
            default: _ = file; done(nil, .damaged)
            }
        }
    }
    /// Reads the file once more, as another app has changed it.
    func reopen(_ done: @escaping (PDFDocument?) -> Void) { Self.open(path, password: password) { new, _ in done(new) } }
    private init(_ path: String, _ info: Info, _ file: FileHandle, _ password: String, _ drawing: PageReader, _ reading: PageReader) {
        (self.info, self.file, self.password, self.drawing, self.reading) = (info, file, password, drawing, reading)
        pages = info.pages.indices.map { Page(origin: $0, quarters: 0, id: $0) }
        super.init(path)
        reading.ask(["open", password], { _ in true }) { _ in }
    }

    // MARK: Pages

    override var count: Int { pages.count }
    override func id(_ i: Int) -> Int { pages[i].id }
    override func index(id: Int) -> Int? { pages.firstIndex { $0.id == id } }
    func index(origin: Int) -> Int? { pages.firstIndex { $0.origin == origin } }
    func sizeInFile(_ i: Int) -> Size { let page = info.pages[pages[i].origin]; return Size(page.width, page.height) }
    override func extent(_ i: Int) -> Size { sizeInFile(i).turned(pages[i].quarters) }
    override func unit(_ pixelScale: Double) -> Double { 96 / 72 }
    override func label(_ i: Int) -> String { let label = info.pages[pages[i].origin].label; return label.isEmpty ? "\(i + 1)" : label }
    override var isPaper: Bool { true }

    private struct Look: Hashable { var origin, quarters: Int }
    private var smalls: [Look: Image] = [:], asked: Set<Look> = [], stale: Set<Int> = [], broken: Set<Int> = []
    private func look(_ i: Int) -> Look { Look(origin: pages[i].origin, quarters: pages[i].quarters) }
    override func cannotShow(_ i: Int) -> Bool { broken.contains(pages[i].origin) }
    override func small(_ i: Int) -> Image? {
        let look = look(i), known = smalls[look]
        if known == nil || stale.contains(look.origin), !asked.contains(look), !broken.contains(look.origin) {
            asked.insert(look)
            stale.remove(look.origin)
            let size = extent(i), scale = 480 / max(size.width, size.height)
            draw(look, scale: scale, x: 0, y: 0, width: max(1, Int((size.width * scale).rounded())), height: max(1, Int((size.height * scale).rounded())), urgency: 1, isWanted: { [weak self] in self?.pages.contains { $0.origin == look.origin } == true }) { [weak self] image in
                guard let self else { return }
                asked.remove(look)
                if let image { smalls[look] = image }
                onLook(Set(pages.filter { $0.origin == look.origin }.map(\.id)))
            }
        }
        return known
    }
    override func partScale(_ i: Int, wanted: Double) -> Double? {
        if let small = smalls[look(i)], Double(small.width) >= extent(i).width * wanted { return nil }
        return cannotShow(i) ? nil : wanted
    }
    override func part(_ i: Int, scale: Double, x: Int, y: Int, width: Int, height: Int, isWanted: @escaping () -> Bool, _ done: @escaping (Image?) -> Void) {
        draw(look(i), scale: scale, x: x, y: y, width: width, height: height, urgency: 2, isWanted: isWanted, done)
    }
    private func draw(_ look: Look, scale: Double, x: Int, y: Int, width: Int, height: Int, urgency: Int, isWanted: @escaping () -> Bool, _ done: @escaping (Image?) -> Void) {
        drawing.ask(["render", "\(look.origin)", "\(look.quarters)", "\(scale)", "\(x)", "\(y)", "\(width)", "\(height)"], urgency: urgency, isWanted: isWanted, { data in
            data.withUnsafeBytes { Image(pixels: $0, width: width, height: height) }
        }) { [weak self] answer in
            switch answer {
            case .success(let image): done(image)
            case .failure(.dropped): done(nil)
            case .failure:
                self?.broken.insert(look.origin)
                done(nil)
            }
        }
    }
    /// All of a page in a size, for copying it and for other formats.
    func raster(_ i: Int, scale: Double, _ done: @escaping (Raster?) -> Void) {
        let size = extent(i), (width, height) = (max(1, Int((size.width * scale).rounded())), max(1, Int((size.height * scale).rounded())))
        drawing.ask(["render", "\(pages[i].origin)", "\(pages[i].quarters)", "\(scale)", "0", "0", "\(width)", "\(height)"], urgency: 5, { data in
            Raster(width: width, height: height) { rows, out in
                data.withUnsafeBytes { let from = $0.bindMemory(to: UInt32.self).baseAddress!; (out + rows.lowerBound * width).update(from: from + rows.lowerBound * width, count: rows.count * width) }
            }
        }) { done(try? $0.get()) }
    }

    // MARK: Text and links

    private var texts: [Int: PageText] = [:], textsAsked: [Int: [(PageText?) -> Void]] = [:]
    private var links: [Int: [Link]] = [:], marks: [Int: [Mark]] = [:], marksAsked: Set<Int> = []
    func text(_ i: Int) -> PageText? { texts[pages[i].origin] }
    func links(_ i: Int) -> [Link] { links[pages[i].origin] ?? [] }
    func marks(_ i: Int) -> [Mark] { marks[pages[i].origin] ?? [] }

    /// Finds out what is on a page, as one may point at it soon.
    func prepare(_ i: Int) {
        let origin = pages[i].origin
        if texts[origin] == nil { text(origin: origin) { [weak self] _ in self?.onLook([]) } }
        if links[origin] == nil {
            links[origin] = []
            struct Answer: Decodable { var box: [Double], uri: String?, page: Int?, y: Double? }
            reading.ask(["links", "\(origin)"], urgency: 1, { try? JSONDecoder().decode([Answer].self, from: $0) }) { [weak self] answer in
                guard let found = try? answer.get() else { return }
                self?.links[origin] = found.filter { $0.box.count == 4 }.map { Link(box: Rect($0.box[0], $0.box[1], $0.box[2] - $0.box[0], $0.box[3] - $0.box[1]), uri: $0.uri, page: $0.page, y: $0.y) }
            }
        }
        if marks[origin] == nil { readMarks(origin) }
    }
    private func readMarks(_ origin: Int) {
        guard marksAsked.insert(origin).inserted else { return }
        drawing.ask(["marks", "\(origin)"], urgency: 1, { try? JSONDecoder().decode([Mark].self, from: $0) }) { [weak self] answer in
            self?.marksAsked.remove(origin)
            self?.marks[origin] = (try? answer.get()) ?? []
        }
    }
    func text(origin: Int, urgency: Int = 2, _ done: @escaping (PageText?) -> Void) {
        if let known = texts[origin] { return done(known) }
        textsAsked[origin, default: []].append(done)
        guard textsAsked[origin]!.count == 1 else { return }
        reading.ask(["text", "\(origin)"], urgency: urgency, { PageText(json: $0) }) { [weak self] answer in
            guard let self else { return }
            texts[origin] = (try? answer.get()) ?? PageText("", [])
            for done in textsAsked.removeValue(forKey: origin) ?? [] { done(texts[origin]) }
        }
    }

    // MARK: Changes

    override var canEdit: Bool { info.mayChange }
    var canArrange: Bool { canEdit && Launcher.find("qpdf") != nil }

    private func changed(_ origin: Int) {
        marks[origin] = nil
        readMarks(origin)
        stale.insert(origin)
        onLook(Set(pages.filter { $0.origin == origin }.map(\.id)))
    }
    private func put(_ mark: Mark, on origin: Int) {
        marked += 1
        drawing.ask(["mark", "\(origin)", mark.kind, mark.color, mark.boxes.flatMap { $0 }.map { "\($0)" }.joined(separator: ",")], urgency: 4, { _ in true }) { [weak self] _ in self?.changed(origin) }
    }
    private func take(at p: Point, on origin: Int, _ done: @escaping (Mark?) -> Void = { _ in }) {
        marked += 1
        drawing.ask(["unmark", "\(origin)", "\(p.x)", "\(p.y)"], urgency: 4, { try? JSONDecoder().decode(Mark.self, from: $0) }) { [weak self] answer in
            self?.changed(origin)
            done(try? answer.get())
        }
    }
    private static func middle(_ mark: Mark) -> Point { mark.boxes.first.map { Point(($0[0] + $0[2]) / 2, ($0[1] + $0[3]) / 2) } ?? Point(0, 0) }
    /// Marks text on one or more pages. The boxes are those of the file.
    func mark(_ kind: String, _ color: String, _ places: [(origin: Int, boxes: [Rect])]) {
        let all = places.filter { !$0.boxes.isEmpty }.map { ($0.origin, Mark(kind: kind, color: color, boxes: $0.boxes.map { [$0.x, $0.y, $0.x + $0.width, $0.y + $0.height] })) }
        guard !all.isEmpty else { return }
        let redo = { [weak self] in for (origin, mark) in all { self?.put(mark, on: origin) } }
        redo()
        did(kind == "highlight" ? tr("Highlight", context: "undo") : kind == "underline" ? tr("Underline", context: "undo") : tr("Strikethrough", context: "undo"), undo: { [weak self] in for (origin, mark) in all { self?.take(at: Self.middle(mark), on: origin) } }, redo: redo)
    }
    /// Removes the mark at a point of a page as it is in the file.
    func unmark(_ i: Int, at p: Point) {
        let origin = pages[i].origin
        take(at: p, on: origin) { [weak self] removed in
            guard let removed else { return }
            self?.did(tr("Remove Mark", context: "undo"), undo: { self?.put(removed, on: origin) }, redo: { self?.take(at: p, on: origin) })
        }
    }

    private func arrange(_ title: String, _ new: [Page]) {
        let old = pages
        guard new != old, !new.isEmpty else { return }
        let set = { [weak self] (pages: [Page]) in self?.pages = pages; self?.onPages() }
        set(new)
        did(title, undo: { set(old) }, redo: { set(new) })
    }
    func turn(_ indexes: IndexSet, by quarters: Int) {
        var new = pages
        for i in indexes where new.indices.contains(i) { new[i].quarters = (new[i].quarters + quarters + 4) % 4 }
        arrange(indexes.count == 1 ? tr("Rotate Page", context: "undo") : tr("Rotate Pages", context: "undo"), new)
    }
    func delete(_ indexes: IndexSet) {
        arrange(indexes.count == 1 ? tr("Delete Page", context: "undo") : tr("Delete Pages", context: "undo"), pages.enumerated().filter { !indexes.contains($0.offset) }.map(\.element))
    }
    /// Puts pages before another one, or at the end.
    func move(_ indexes: IndexSet, to place: Int) {
        let moved = indexes.map { pages[$0] }, before = pages[..<place].filter { !moved.contains($0) }, after = pages[place...].filter { !moved.contains($0) }
        arrange(indexes.count == 1 ? tr("Move Page", context: "undo") : tr("Move Pages", context: "undo"), before + moved + after)
    }

    // MARK: Saving

    override func content(_ done: @escaping (Result<Data, SafeFile.Problem>) -> Void) {
        let name = name, fail = { (why: String) in done(.failure(.init(title: tr("“\(name)” can’t be saved."), message: why))) }
        let pages = pages, isArranged = pages != info.pages.indices.map { Page(origin: $0, quarters: 0, id: $0) }, password = password
        let arrange = { (data: Data) in
            guard isArranged else { return done(.success(data)) }
            Application.shared.loop.inBackground({ Self.arranged(data, pages, password) }) { new in if let new { done(.success(new)) } else { fail(tr("The pages could not be put into this order.")) } }
        }
        guard marked > 0 else {
            let file = file
            return Application.shared.loop.inBackground({ () -> Data? in
                var info = stat()
                guard fstat(file.fileDescriptor, &info) == 0 else { return nil }
                var data = Data(count: Int(info.st_size))
                let read = data.withUnsafeMutableBytes { pread(file.fileDescriptor, $0.baseAddress, $0.count, 0) }
                return read == data.count ? data : nil
            }) { if let data = $0 { arrange(data) } else { fail(tr("The file can’t be read any more.")) } }
        }
        drawing.ask(["save"], urgency: 6, { $0.isEmpty ? nil : $0 }) { answer in if case .success(let data) = answer { arrange(data) } else { fail(tr("The document is damaged.")) } }
    }
    /// Without its password, which a printer could not know.
    func printable(_ done: @escaping (Data?) -> Void) {
        let password = password
        content { result in
            guard let data = try? result.get() else { return done(nil) }
            Application.shared.loop.inBackground({ Self.qpdf(data, password) { ["--decrypt", $0] } ?? data }, then: done)
        }
    }
    /// qpdf leaves everything in the pages as it is, and keeps the password.
    private static func arranged(_ data: Data, _ pages: [Page], _ password: String) -> Data? {
        qpdf(data, password) { file in
            var words = [file, "--pages", ".", pages.map { "\($0.origin + 1)" }.joined(separator: ","), "--"]
            for quarters in 1...3 {
                let turned = pages.indices.filter { pages[$0].quarters == quarters }
                if !turned.isEmpty { words.append("--rotate=+\(quarters * 90):" + turned.map { "\($0 + 1)" }.joined(separator: ",")) }
            }
            return words
        }
    }
    private static func qpdf(_ data: Data, _ password: String, _ words: (String) -> [String]) -> Data? {
        guard let program = Launcher.find("qpdf") else { return nil }
        let folder = NSTemporaryDirectory() + "larkspur-preview-\(getpid())-\(UInt32.random(in: 0 ... .max))"
        guard mkdir(folder, 0o700) == 0 else { return nil }
        defer { try? FileManager.default.removeItem(atPath: folder) }
        guard FileManager.default.createFile(atPath: folder + "/in.pdf", contents: data, attributes: [.posixPermissions: 0o600]) else { return nil }
        let process = Process(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["--password-file=-"] + words(folder + "/in.pdf") + [folder + "/out.pdf"]
        (process.standardInput, process.standardOutput, process.standardError) = (input, FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return nil }
        try? input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        // 3 means that something in the file was not as it should be, but could be used.
        guard process.terminationStatus == 0 || process.terminationStatus == 3 else { return nil }
        return FileManager.default.contents(atPath: folder + "/out.pdf")
    }
}
