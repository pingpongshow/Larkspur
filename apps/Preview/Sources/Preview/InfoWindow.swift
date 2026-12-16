import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is known about the document in front.
final class InfoWindow {
    private static var open: InfoWindow?
    private let window: Window, document: Document
    static func show(_ document: Document) {
        if let open, open.document === document { return open.window.activate() }
        open?.window.close()
        open = InfoWindow(document)
        open!.window.activate()
    }
    private init(_ document: Document) {
        self.document = document
        // What a camera writes is at the start of the file.
        let camera = document is PictureDocument ? (try? Data(contentsOf: URL(fileURLWithPath: document.path), options: .mappedIfSafe)).map(PictureNotes.facts(of:)) ?? [] : []
        let stack = Stack(.vertical, spacing: 7, insets: Insets(top: 14, left: 16, bottom: 18, right: 16), alignment: .fill, Self.views(document, camera))
        window = Window(title: tr("\(document.name) Info"), size: Size(320, stack.naturalSize(forWidth: 320).height.rounded(.up)), minimumSize: Size(320, 160), kind: .settings)
        window.content.addSubview(Filling(ScrollView(stack)))
        window.onClose = { [unowned self] in if Self.open === self { Self.open = nil } }
    }
    private static func views(_ document: Document, _ camera: [(name: String, value: String)]) -> [View] {
        var views: [View] = []
        func fact(_ name: String, _ value: String) { if !value.isEmpty { views.append(Fact(name, value, column: 84)) } }
        func heading(_ text: String) { let label = Label(text, font: Font(size: 12, weight: 600)); label.isHeading = true; views.append(label) }
        func number(_ v: Double, _ digits: Int = 1) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }
        heading(tr("File"))
        fact(tr("Name"), document.name)
        fact(tr("Where"), (document.path as NSString).deletingLastPathComponent)
        if let attributes = try? FileManager.default.attributesOfItem(atPath: document.path) {
            fact(tr("Size"), FileSize.text((attributes[.size] as? Int64) ?? 0))
            if let date = attributes[.modificationDate] as? Date {
                let format = DateFormatter()
                (format.locale, format.dateStyle, format.timeStyle) = (RegionSettings.store.settings.locale, .medium, .short)
                fact(tr("Modified"), format.string(from: date))
            }
        }
        views.append(Rule())
        if let pdf = document as? PDFDocument {
            heading(tr("Document"))
            fact(tr("Title"), pdf.info.title)
            fact(tr("Author"), pdf.info.author)
            fact(tr("Pages"), pdf.count.formatted())
            let size = pdf.extent(0)
            fact(tr("Page size"), tr("\(number(size.width / 72 * 2.54)) × \(number(size.height / 72 * 2.54)) cm"))
            if !pdf.info.mayCopy { fact(tr("Copying"), tr("Not allowed")) }
            if !pdf.info.mayChange { fact(tr("Changing"), tr("Not allowed")) }
        } else if let picture = document as? PictureDocument {
            heading(tr("Picture"))
            fact(tr("Dimensions"), picture.isDrawing ? "\(picture.width.formatted()) × \(picture.height.formatted())" : tr("\(picture.width.formatted()) × \(picture.height.formatted()) pixels"))
            let millions = Double(picture.width * picture.height) / 1_000_000
            if !picture.isDrawing, millions >= 0.95 { fact(tr("Resolution"), tr("\(number(millions)) megapixels", one: "\(number(millions)) megapixel", count: number(millions) == "1" ? 1 : max(2, Int(millions)))) }
            if picture.frames.count > 1 { fact(tr("Frames"), picture.frames.count.formatted()) }
            if !camera.isEmpty { views.append(Rule()); heading(tr("Photo")); for (name, value) in camera { fact(name, value) } }
        }
        return views
    }
}
