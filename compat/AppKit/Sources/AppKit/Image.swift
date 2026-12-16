import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// A picture: from a file, from data, drawn by code, or one of the system's symbols.
/// The original platform's artwork is not used; named system images become Larkspur's symbols.
open class NSImage: NSObject, NSCopying, NSSecureCoding, @unchecked Sendable {
    public static var supportsSecureCoding: Bool { true }
    public typealias Name = String

    enum Content {
        case pixels(CGImage)
        case drawing((NSRect) -> Bool)
        case symbol(Symbol)
        case empty
        var isPicture: Bool { switch self { case .pixels, .drawing: true; default: false } }
    }
    var content: Content
    private var explicitSize: NSSize?
    open var isTemplate = false
    open var name: NSImage.Name?
    open var accessibilityDescription: String?
    open var capInsets = NSEdgeInsets()
    open var resizingMode = ResizingMode.stretch
    open var backgroundColor = NSColor.clear
    open var alignmentRect = NSRect.zero
    public enum ResizingMode: Int, Sendable { case tile, stretch }
    var representationsList: [NSImageRep] = []

    init(_ content: Content, size: NSSize?) { self.content = content; explicitSize = size; super.init() }

    public init(size: NSSize) { content = .empty; explicitSize = size; super.init() }
    /// An empty image, of no size.
    public convenience override init() { self.init(size: .zero) }
    public convenience init(size: NSSize, flipped: Bool, drawingHandler: @escaping (NSRect) -> Bool) {
        self.init(.drawing { rect in
            guard flipped, let c = NSGraphicsContext.current?.cgContext else { return drawingHandler(rect) }
            c.saveGState()
            c.translateBy(x: 0, y: rect.maxY + rect.minY)
            c.scaleBy(x: 1, y: -1)
            defer { c.restoreGState() }
            return drawingHandler(rect)
        }, size: size)
    }
    public convenience init?(contentsOfFile path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        self.init(data: data)
    }
    public convenience init?(contentsOf url: URL) {
        guard url.isFileURL ? true : false, let data = try? Data(contentsOf: url) else { return nil }
        self.init(data: data)
    }
    public convenience init?(byReferencingFile path: String) { self.init(contentsOfFile: path) }
    public convenience init(byReferencing url: URL) {
        if let data = try? Data(contentsOf: url), let (image, size) = NSImage.decode(data) { self.init(.pixels(image), size: size) } else { self.init(size: .zero) }
    }
    public convenience init?(data: Data) {
        guard let (image, size) = NSImage.decode(data) else { return nil }
        self.init(.pixels(image), size: size)
    }
    public convenience init?(pasteboardPropertyList list: Any, ofType type: NSPasteboard.PasteboardType) {
        guard let data = list as? Data else { return nil }
        self.init(data: data)
    }
    public convenience init(cgImage: CGImage, size: NSSize) {
        self.init(.pixels(cgImage), size: size == .zero ? NSSize(width: cgImage.width, height: cgImage.height) : size)
    }
    public required convenience init?(coder: NSCoder) { self.init(size: .zero) }
    public func encode(with coder: NSCoder) {}

    /// An image of the app's resources or asset catalogs, or one of the system's by its AppKit name.
    public convenience init?(named name: NSImage.Name) {
        if let symbol = NSImage.systemImages[name] {
            self.init(.symbol(symbol), size: NSSize(width: 16, height: 16))
            isTemplate = true
            self.name = name
            return
        }
        guard let data = NSImage.resource(name, Bundle.app) else { return nil }
        self.init(data: data)
        self.name = name
    }
    /// The original platform's symbols are not on Larkspur. Those that Larkspur draws in its own way stand in for them.
    public convenience init?(systemSymbolName name: String, accessibilityDescription: String?) {
        guard let symbol = NSImage.symbols[name] ?? NSImage.symbols[name.replacingOccurrences(of: ".fill", with: "")] else { return nil }
        self.init(.symbol(symbol), size: NSSize(width: 16, height: 16))
        isTemplate = true
        self.accessibilityDescription = accessibilityDescription
    }
    public convenience init?(systemSymbolName name: String, variableValue: Double, accessibilityDescription: String?) {
        self.init(systemSymbolName: name, accessibilityDescription: accessibilityDescription)
    }
    public func withSymbolConfiguration(_ configuration: NSImage.SymbolConfiguration) -> NSImage? {
        let copy = self.copy() as! NSImage
        if let size = configuration.pointSize { copy.size = NSSize(width: size, height: size) }
        return copy
    }
    public final class SymbolConfiguration: NSObject, @unchecked Sendable {
        let pointSize: CGFloat?
        public init(pointSize: CGFloat, weight: NSFont.Weight) { self.pointSize = pointSize }
        public init(pointSize: CGFloat, weight: NSFont.Weight, scale: SymbolScale) { self.pointSize = pointSize }
        public init(scale: SymbolScale) { pointSize = nil }
        public init(textStyle: NSFont.TextStyle) { pointSize = nil }
        public init(paletteColors: [NSColor]) { pointSize = nil }
        public init(hierarchicalColor: NSColor) { pointSize = nil }
        public static func preferringMulticolor() -> SymbolConfiguration { SymbolConfiguration(scale: .medium) }
        public func applying(_ other: SymbolConfiguration) -> SymbolConfiguration { other.pointSize == nil ? self : other }
    }
    public enum SymbolScale: Int, Sendable { case `default`, small, medium, large }

    public func copy(with zone: NSZone? = nil) -> Any {
        let c = NSImage(content, size: explicitSize)
        (c.isTemplate, c.name, c.accessibilityDescription) = (isTemplate, name, accessibilityDescription)
        return c
    }

    open var size: NSSize {
        get {
            if let explicitSize { return explicitSize }
            if case .pixels(let image) = content { return NSSize(width: image.width, height: image.height) }
            return .zero
        }
        set { explicitSize = newValue }
    }
    open var isValid: Bool { if case .empty = content { return explicitSize != nil } else { return true } }
    public var representations: [NSImageRep] {
        if !representationsList.isEmpty { return representationsList }
        if case .pixels(let i) = content { return [NSBitmapImageRep(cgImage: i)] }
        return []
    }
    public func addRepresentation(_ rep: NSImageRep) {
        representationsList.append(rep)
        if let bitmap = rep as? NSBitmapImageRep, let cg = bitmap.cgImage { content = .pixels(cg); if explicitSize == nil { explicitSize = rep.size } }
    }
    public func removeRepresentation(_ rep: NSImageRep) { representationsList.removeAll { $0 === rep } }
    public func recache() {}

    // MARK: Drawing into an image

    private var focus: (NSGraphicsContext?, NSGraphicsContext)?
    /// Draws what follows into this image, until `unlockFocus`.
    open func lockFocus() {
        let s = size
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: max(1, Int(s.width * scale)), height: max(1, Int(s.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        focus = (NSGraphicsContext.current, g)
        NSGraphicsContext.current = g
        // What the image showed so far stays.
        draw(in: NSRect(origin: .zero, size: s))
    }
    open func lockFocusFlipped(_ flipped: Bool) { lockFocus() }
    open func unlockFocus() {
        guard let (old, g) = focus else { return }
        focus = nil
        NSGraphicsContext.current = old
        if let image = g.cgContext.makeImage() { let s = size; content = .pixels(image); explicitSize = s }
    }

    // MARK: Drawing an image

    /// Pixels of the image at a size, drawing it if it is drawn by code.
    func pixels(width: Int, height: Int) -> CGImage? {
        switch content {
        case .pixels(let image): return image
        case .empty: return nil
        case .symbol, .drawing:
            return Drawing.render(width: max(1, width), height: max(1, height)) { canvas in
                let backend = KitBackend(canvas)
                let ctx = CGContext(backend: backend, base: CGAffineTransform(a: CGFloat(width) / max(1, size.width), b: 0, c: 0, d: -CGFloat(height) / max(1, size.height), tx: 0, ty: CGFloat(height)), size: CGSize(width: width, height: height))
                NSGraphicsContext(cgContext: ctx, flipped: false).making { draw(in: NSRect(origin: .zero, size: size)) }
            }
        }
    }
    public func cgImage(forProposedRect rect: UnsafeMutablePointer<NSRect>?, context: NSGraphicsContext?, hints: [NSImageRep.HintKey: Any]?) -> CGImage? {
        let s = size
        return pixels(width: Int(s.width * 2), height: Int(s.height * 2))
    }
    public var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    open func draw(in rect: NSRect) { draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1) }
    open func draw(at point: NSPoint, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat) {
        let s = from == .zero ? size : from.size
        draw(in: NSRect(origin: point, size: s), from: from, operation: operation, fraction: fraction)
    }
    open func draw(in rect: NSRect, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat, respectFlipped: Bool, hints: [NSImageRep.HintKey: Any]?) {
        draw(in: rect, from: from, operation: operation, fraction: fraction)
    }
    /// Draws upright into `rect` of the current context; template images take the label color.
    open func draw(in rect: NSRect, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        switch content {
        case .empty: return
        case .symbol(let symbol):
            Drawing.symbol(symbol, in: rect, color: (NSImage.tint ?? .labelColor).withAlphaComponent(fraction))
        case .drawing(let handler):
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            if size.width > 0, size.height > 0 { context.scaleBy(x: rect.width / size.width, y: rect.height / size.height) }
            if fraction < 1 { context.setAlpha(fraction) }
            _ = handler(NSRect(origin: .zero, size: size))
            context.restoreGState()
        case .pixels(var image):
            if from != .zero, from.size != size, let cropped = image.cropping(to: NSRect(x: from.minX * CGFloat(image.width) / size.width,
                                                                                         y: (size.height - from.maxY) * CGFloat(image.height) / size.height,
                                                                                         width: from.width * CGFloat(image.width) / size.width,
                                                                                         height: from.height * CGFloat(image.height) / size.height)) {
                image = cropped
            }
            if isTemplate, let tint = NSImage.tint { image = NSImage.tinted(image, tint) }
            guard let kit = Drawing.kitImage(image) else { return }
            Drawing.image(kit, in: rect, opacity: fraction)
        }
    }
    /// A template image in one color: its shape kept, from its alpha.
    static func tinted(_ image: CGImage, _ color: NSColor) -> CGImage {
        guard let p = image.pixels else { return image }
        let c = color.kit
        let (r, g, b) = (UInt8(max(0, min(255, c.r * 255))), UInt8(max(0, min(255, c.g * 255))), UInt8(max(0, min(255, c.b * 255))))
        var out = p
        for i in stride(from: 0, to: out.count, by: 4) {
            out[i] = r; out[i + 1] = g; out[i + 2] = b
            out[i + 3] = UInt8(Double(p[i + 3]) * max(0, min(1, c.a)))
        }
        return CGImage(width: image.width, height: image.height, rgba: out)
    }
    /// Draws an image on a kit canvas, as kit controls draw their pictures; template images take `tint`.
    static func drawKit(_ image: NSImage, in canvas: Canvas, rect: Rect, tint: Color?) {
        let r = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        NSGraphicsContext.making(canvas: canvas, size: NSSize(width: r.maxX, height: r.maxY), flipped: true) {
            let old = NSImage.tint
            if image.isTemplate, let tint { NSImage.tint = NSColor(srgbRed: tint.r, green: tint.g, blue: tint.b, alpha: tint.a) }
            image.draw(in: r)
            NSImage.tint = old
        }
    }
    /// The color that template images take while a control draws them.
    nonisolated(unsafe) static var tint: NSColor?

    /// A color that stands for the image, for patterns.
    var averageColor: Color {
        guard let p = pixels(width: 4, height: 4)?.pixels, !p.isEmpty else { return Color(0.5, 0.5, 0.5) }
        var (r, g, b, a) = (0.0, 0.0, 0.0, 0.0)
        for i in stride(from: 0, to: p.count, by: 4) { r += Double(p[i]); g += Double(p[i + 1]); b += Double(p[i + 2]); a += Double(p[i + 3]) }
        let n = Double(p.count / 4) * 255
        return Color(r / n, g / n, b / n, a / n)
    }

    // MARK: Data

    /// The image as PNG. Larkspur has no TIFF writer, and apps that keep TIFF data read PNG back as well.
    open var tiffRepresentation: Data? { pngData }
    public func tiffRepresentation(using: NSBitmapImageRep.TIFFCompression, factor: Float) -> Data? { pngData }
    var pngData: Data? {
        let s = size
        guard let image = pixels(width: max(1, Int(s.width)), height: max(1, Int(s.height))) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func decode(_ data: Data) -> (CGImage, NSSize)? {
        guard let image = Image(data: data, fitting: 16384, 16384) else { return nil }
        let rendered = Drawing.render(width: image.width, height: image.height) { $0.draw(image, in: Rect(0, 0, Double(image.width), Double(image.height))) }
        guard let cg = rendered else { return nil }
        cg.native = image
        return (cg, NSSize(width: image.width, height: image.height))
    }

    /// An image from the app's resources or the asset catalogs among them.
    static func resource(_ name: String, _ bundle: Bundle) -> Data? {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        for e in ext.isEmpty ? ["png", "jpg", "jpeg", "svg", "webp", "gif", "icns", "tiff", "pdf"] : [ext] {
            for suffix in ["@2x", ""] {
                if let url = bundle.url(forResource: base + suffix, withExtension: e), let d = try? Data(contentsOf: url) { return d }
            }
        }
        if let set = AssetCatalog.find(base, "imageset", bundle) ?? AssetCatalog.find(base, "appiconset", bundle),
           let files = try? FileManager.default.contentsOfDirectory(at: set, includingPropertiesForKeys: nil) {
            let images = files.filter { ["png", "jpg", "jpeg", "svg", "pdf"].contains($0.pathExtension.lowercased()) }
            if let best = images.sorted(by: { ($0.lastPathComponent.contains("@2x") ? 1 : 0) > ($1.lastPathComponent.contains("@2x") ? 1 : 0) }).first {
                return try? Data(contentsOf: best)
            }
        }
        return nil
    }

    /// AppKit's named images, drawn by Larkspur.
    static let systemImages: [String: Symbol] = [
        "NSAscendingSortIndicator": .chevronUp, "NSDescendingSortIndicator": .chevronDown,
        "NSAddTemplate": .plus, "NSRemoveTemplate": .minus, "NSStopProgressTemplate": .cross, "NSStopProgressFreestandingTemplate": .cross,
        "NSGoLeftTemplate": .chevronLeft, "NSGoRightTemplate": .chevronRight, "NSGoBackTemplate": .chevronLeft, "NSGoForwardTemplate": .chevronRight,
        "NSActionTemplate": .more, "NSShareTemplate": .share, "NSFolder": .folder, "NSTrashEmpty": .trash, "NSTrashFull": .trash,
        "NSMenuOnStateTemplate": .check, "NSMenuMixedStateTemplate": .dash, "NSCaution": .warning, "NSComputer": .computer,
        "NSRefreshTemplate": .restart, "NSListViewTemplate": .list, "NSIconViewTemplate": .grid, "NSTouchBarSearchTemplate": .search,
        "NSQuickLookTemplate": .search, "NSSmartBadgeTemplate": .more, "NSRevealFreestandingTemplate": .search, "NSFollowLinkFreestandingTemplate": .chevronRight,
    ]
    static let symbols: [String: Symbol] = [
        "plus": .plus, "minus": .minus, "xmark": .cross, "checkmark": .check, "chevron.left": .chevronLeft, "chevron.right": .chevronRight,
        "chevron.up": .chevronUp, "chevron.down": .chevronDown, "chevron.up.chevron.down": .chevronUpDown, "sidebar.left": .sidebar,
        "magnifyingglass": .search, "square.and.arrow.up": .share, "trash": .trash, "folder": .folder, "doc": .document, "flag": .flag,
        "tray": .tray, "list.bullet": .list, "square.grid.2x2": .grid, "ellipsis": .more, "ellipsis.circle": .more,
        "exclamationmark.triangle": .warning, "desktopcomputer": .computer, "photo": .picture, "keyboard": .keyboard,
        "speaker.wave.2": .speaker, "speaker.wave.1": .speakerSoft, "speaker": .speakerEmpty, "moon": .moon,
        "arrow.clockwise": .restart, "power": .power, "plus.circle": .plus, "minus.circle": .minus, "xmark.circle": .cross,
        "arrow.down": .chevronDown, "arrow.up": .chevronUp, "arrow.left": .chevronLeft, "arrow.right": .chevronRight,
    ]

    public static let applicationIconName: Name = "NSApplicationIcon"
    public static let actionTemplateName: Name = "NSActionTemplate", addTemplateName: Name = "NSAddTemplate", removeTemplateName: Name = "NSRemoveTemplate"
    public static let cautionName: Name = "NSCaution", folderName: Name = "NSFolder", computerName: Name = "NSComputer"
    public static let menuOnStateTemplateName: Name = "NSMenuOnStateTemplate", refreshTemplateName: Name = "NSRefreshTemplate"
    public static let shareTemplateName: Name = "NSShareTemplate", stopProgressTemplateName: Name = "NSStopProgressTemplate"
    public static let goLeftTemplateName: Name = "NSGoLeftTemplate", goRightTemplateName: Name = "NSGoRightTemplate"
    public static let trashEmptyName: Name = "NSTrashEmpty", trashFullName: Name = "NSTrashFull"
    public static let listViewTemplateName: Name = "NSListViewTemplate", iconViewTemplateName: Name = "NSIconViewTemplate"
    public static let statusAvailableName: Name = "NSStatusAvailable", statusUnavailableName: Name = "NSStatusUnavailable"
}

open class NSImageRep: NSObject, NSCopying, @unchecked Sendable {
    public struct HintKey: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
    open var size: NSSize = .zero
    open var pixelsWide = 0, pixelsHigh = 0
    open var hasAlpha = true, isOpaque = false
    open var bitsPerSample = 8
    open var colorSpaceName = NSColorSpaceName.calibratedRGB
    public override init() { super.init() }
    public func copy(with zone: NSZone? = nil) -> Any { self }
    open func draw() -> Bool { false }
    open func draw(in rect: NSRect) -> Bool { false }
    open class func imageReps(withContentsOfFile path: String) -> [NSImageRep]? {
        guard let data = FileManager.default.contents(atPath: path), let rep = NSBitmapImageRep(data: data) else { return nil }
        return [rep]
    }
}

/// Pixels in memory, and the file formats they are read from and written to.
open class NSBitmapImageRep: NSImageRep, @unchecked Sendable {
    public enum FileType: UInt, Sendable { case tiff, bmp, gif, jpeg, png, jpeg2000 }
    public enum TIFFCompression: UInt, Sendable { case none = 1, ccittfax3 = 3, ccittfax4 = 4, lzw = 5, jpeg = 6, next = 32766, packBits = 32773, oldJPEG = 32865 }
    public struct PropertyKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let compressionFactor = PropertyKey(rawValue: "NSImageCompressionFactor"), interlaced = PropertyKey(rawValue: "NSImageInterlaced")
    }
    public struct Format: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let alphaFirst = Format(rawValue: 1), alphaNonpremultiplied = Format(rawValue: 2)
    }
    var cgImage: CGImage? { didSet { if let i = cgImage { (pixelsWide, pixelsHigh) = (i.width, i.height) } } }

    public init(cgImage: CGImage) {
        super.init()
        self.cgImage = cgImage
        (pixelsWide, pixelsHigh, size) = (cgImage.width, cgImage.height, NSSize(width: cgImage.width, height: cgImage.height))
    }
    public init?(data: Data) {
        guard let (image, size) = NSImage.decode(data) else { return nil }
        super.init()
        cgImage = image
        (pixelsWide, pixelsHigh, self.size) = (image.width, image.height, size)
    }
    public convenience init?(focusedViewRect rect: NSRect) { return nil }
    public init?(bitmapDataPlanes planes: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, pixelsWide w: Int, pixelsHigh h: Int, bitsPerSample: Int, samplesPerPixel: Int,
                 hasAlpha: Bool, isPlanar: Bool, colorSpaceName: NSColorSpaceName, bytesPerRow: Int, bitsPerPixel: Int) {
        guard w > 0, h > 0 else { return nil }
        super.init()
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        if let data = planes?.pointee {
            let spp = samplesPerPixel, row = bytesPerRow > 0 ? bytesPerRow : w * spp
            for y in 0..<h { for x in 0..<w {
                let s = y * row + x * spp, d = (y * w + x) * 4
                if spp >= 3 { rgba[d] = data[s]; rgba[d + 1] = data[s + 1]; rgba[d + 2] = data[s + 2]; rgba[d + 3] = spp == 4 ? data[s + 3] : 255 }
                else { rgba[d] = data[s]; rgba[d + 1] = data[s]; rgba[d + 2] = data[s]; rgba[d + 3] = spp == 2 ? data[s + 1] : 255 }
            } }
        }
        cgImage = CGImage(width: w, height: h, rgba: rgba)
        (pixelsWide, pixelsHigh, size, self.hasAlpha) = (w, h, NSSize(width: w, height: h), hasAlpha)
    }
    public required init?(coder: NSCoder) { return nil }

    public var bitmapData: UnsafeMutablePointer<UInt8>? { nil }
    public var bytesPerRow: Int { pixelsWide * 4 }
    public var samplesPerPixel: Int { 4 }
    public var bitsPerPixel: Int { 32 }
    public var bitmapFormat: Format { .alphaNonpremultiplied }

    public func colorAt(x: Int, y: Int) -> NSColor? {
        guard let p = cgImage?.pixels, x >= 0, y >= 0, x < pixelsWide, y < pixelsHigh else { return nil }
        let i = (y * pixelsWide + x) * 4
        return NSColor(srgbRed: CGFloat(p[i]) / 255, green: CGFloat(p[i + 1]) / 255, blue: CGFloat(p[i + 2]) / 255, alpha: CGFloat(p[i + 3]) / 255)
    }
    public func setColor(_ color: NSColor, atX x: Int, y: Int) {
        guard var p = cgImage?.pixels, x >= 0, y >= 0, x < pixelsWide, y < pixelsHigh else { return }
        let i = (y * pixelsWide + x) * 4, c = color.resolved
        (p[i], p[i + 1], p[i + 2], p[i + 3]) = (UInt8(c.r * 255), UInt8(c.g * 255), UInt8(c.b * 255), UInt8(c.a * 255))
        cgImage = CGImage(width: pixelsWide, height: pixelsHigh, rgba: p)
    }

    /// The pixels as a file: PNG, JPEG, or (as PNG) the formats Larkspur does not write.
    public func representation(using type: FileType, properties: [PropertyKey: Any]) -> Data? {
        guard let image = cgImage, let kit = Drawing.kitImage(image) else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("larkspur-appkit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let bgra = Image.render(width: image.width, height: image.height, { $0.draw(kit, in: Rect(0, 0, Double(image.width), Double(image.height))) }) else { return nil }
        let quality = (properties[.compressionFactor] as? Double).map { $0 * 100 } ?? (properties[.compressionFactor] as? Float).map { Double($0) * 100 } ?? 90
        let ok = bgra.withUnsafeBytes { Image.write($0.baseAddress!, width: image.width, height: image.height, to: tmp.path, as: type == .jpeg ? .jpeg : .png, quality: quality) }
        return ok ? try? Data(contentsOf: tmp) : nil
    }
    public static func representationOfImageReps(in reps: [NSImageRep], using type: FileType, properties: [PropertyKey: Any]) -> Data? {
        (reps.first as? NSBitmapImageRep)?.representation(using: type, properties: properties)
    }
    open override func draw(in rect: NSRect) -> Bool {
        guard let cg = cgImage, let kit = Drawing.kitImage(cg) else { return false }
        Drawing.image(kit, in: rect, opacity: 1)
        return true
    }
    open override func draw() -> Bool { draw(in: NSRect(origin: .zero, size: size)) }
}

extension Bundle {
    /// An image among the bundle's resources or asset catalogs.
    public func image(forResource name: NSImage.Name) -> NSImage? {
        NSImage.resource(name, self).flatMap { NSImage(data: $0) }
    }
}
