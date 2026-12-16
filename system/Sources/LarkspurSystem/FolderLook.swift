import CFiles
import Foundation
@_spi(Shell) import LarkspurKit

/// How the user dressed a folder: a colour, and an emoji or a symbol on it.
/// Kept with the folder itself (the attribute `user.larkspur.folder`), so it
/// goes along when the folder is copied or moved.
public struct FolderLook: Codable, Hashable, Sendable {
    /// One of `colors`, by name.
    public var color: String?
    /// One character, drawn in its own colours.
    public var emoji: String?
    /// One of `symbols`, by name, pressed into the folder.
    public var symbol: String?
    public init(color: String? = nil, emoji: String? = nil, symbol: String? = nil) { (self.color, self.emoji, self.symbol) = (color, emoji, symbol) }
    public var isPlain: Bool { color == nil && emoji == nil && symbol == nil }

    private static let attribute = "user.larkspur.folder"
    public static func read(_ path: String) -> FolderLook? {
        var buffer = [UInt8](repeating: 0, count: 512)
        let n = cf_attribute(path, attribute, &buffer, buffer.count, 1)
        guard n > 0, var look = try? JSONDecoder().decode(FolderLook.self, from: Data(buffer[..<n])) else { return nil }
        // Only what can be drawn.
        if let color = look.color, color != "Blue", Self.color(color) == nil { look.color = nil }
        if let symbol = look.symbol, Self.symbols[symbol] == nil { look.symbol = nil }
        if let emoji = look.emoji, emoji.count != 1 { look.emoji = nil }
        return look.isPlain ? nil : look
    }
    /// Returns false where the disk cannot keep it.
    @discardableResult
    public static func write(_ look: FolderLook?, to path: String) -> Bool {
        guard let look, !look.isPlain, let data = try? JSONEncoder().encode(look) else { return cf_remove_attribute(path, attribute) == 0 || errno == ENODATA }
        let bytes = [UInt8](data)
        return cf_set_attribute(path, attribute, bytes, bytes.count) == 0
    }

    /// As in Finder: the colours of tags, and a few more. Blue is a folder's own.
    public static let colors: [(name: String, hex: UInt32)] = [
        ("Red", 0xF2554D), ("Orange", 0xF5922A), ("Yellow", 0xF2C230), ("Green", 0x4CBA5C), ("Mint", 0x3FC7B4), ("Blue", 0x4A9BF5),
        ("Indigo", 0x6466E0), ("Purple", 0xA95FD6), ("Pink", 0xF0629B), ("Brown", 0xA7825D), ("Gray", 0x8E8E95),
    ]
    public static func color(_ name: String) -> Color? { colors.first { $0.name == name }.map { Color(hex: $0.hex) } }
    /// Translated names, for menus.
    public static func title(ofColor name: String) -> String {
        switch name {
        case "Red": tr("Red")
        case "Orange": tr("Orange")
        case "Yellow": tr("Yellow")
        case "Green": tr("Green")
        case "Mint": tr("Mint")
        case "Blue": tr("Blue")
        case "Indigo": tr("Indigo")
        case "Purple": tr("Purple")
        case "Pink": tr("Pink")
        case "Brown": tr("Brown")
        default: tr("Gray")
        }
    }
    /// Those that make sense on a folder.
    public static let symbols: [String: Symbol] = [
        "home": .home, "desktop": .desktop, "document": .document, "note": .note, "picture": .picture, "camera": .camera, "download": .download,
        "archive": .archive, "cloud": .cloud, "bookmark": .bookmark, "flag": .flag, "tag": .tag, "calendar": .calendar, "person": .person,
        "people": .people, "globe": .globe, "game": .game, "bolt": .bolt, "lock": .lock, "gear": .gear, "terminal": .terminal, "puzzle": .puzzle,
        "phone": .phone, "headphones": .headphones, "computer": .computer, "printer": .printer, "sun": .sun, "moon": .moon, "bell": .bell, "smile": .smile,
    ]
    public static let symbolOrder = ["document", "note", "picture", "camera", "headphones", "game", "download", "archive", "cloud", "bookmark", "flag", "tag",
                                     "calendar", "person", "people", "home", "desktop", "computer", "phone", "printer", "terminal", "gear", "puzzle", "globe",
                                     "bolt", "lock", "bell", "sun", "moon", "smile"]

    /// What a folder looks like, with the colour of its first coloured tag if
    /// none was chosen.
    public static func of(_ path: String, tags: [String]) -> FolderLook? {
        var look = read(path) ?? FolderLook()
        if look.color == nil, let tag = tags.first(where: { $0 != "Blue" && color($0) != nil && FileTags.usual.contains($0) }) { look.color = tag }
        return look.isPlain ? nil : look
    }

    /// Paints a folder's picture in another colour. It keeps its light and shade.
    static func recolor(_ image: Image, to color: Color) -> Image? {
        let (w, h) = (image.width, image.height)
        guard var pixels = Image.render(width: w, height: h, { $0.draw(image, in: Rect(0, 0, Double(w), Double(h))) }) else { return nil }
        let target = hsl(color), base = 0.6
        for i in pixels.indices {
            let p = pixels[i], a = Double(p >> 24 & 0xFF) / 255
            guard a > 0 else { continue }
            let b = Double(p & 0xFF) / 255 / a, g = Double(p >> 8 & 0xFF) / 255 / a, r = Double(p >> 16 & 0xFF) / 255 / a
            let (hue, saturation, light) = hsl(Color(r, g, b))
            // Only the blue of the folder; white paper and shadows stay.
            guard saturation > 0.2, (180...260).contains(hue * 360) else { continue }
            let new = rgb(target.h, min(1, target.s * saturation / 0.75), max(0, min(1, target.l + (light - base))))
            func byte(_ v: Double) -> UInt32 { UInt32((max(0, min(1, v)) * a * 255).rounded()) }
            pixels[i] = p & 0xFF00_0000 | byte(new.r) << 16 | byte(new.g) << 8 | byte(new.b)
        }
        return pixels.withUnsafeBytes { Image(pixels: $0, width: w, height: h) }
    }

    /// Hue, saturation and lightness, each from 0 to 1.
    private static func hsl(_ c: Color) -> (h: Double, s: Double, l: Double) {
        let high = max(c.r, c.g, c.b), low = min(c.r, c.g, c.b), l = (high + low) / 2, d = high - low
        guard d > 0.0001 else { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h = high == c.r ? (c.g - c.b) / d : high == c.g ? (c.b - c.r) / d + 2 : (c.r - c.g) / d + 4
        h /= 6
        if h < 0 { h += 1 }
        return (h, min(1, s), l)
    }
    private static func rgb(_ h: Double, _ s: Double, _ l: Double) -> Color {
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs((h * 6).truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let (r, g, b): (Double, Double, Double) = switch Int(h * 6) % 6 {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return Color(r + m, g + m, b + m)
    }
}
