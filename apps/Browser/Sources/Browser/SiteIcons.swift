import Foundation
@_spi(Shell) import LarkspurKit

/// The small pictures that sites have, kept for the start page and the sidebar.
enum SiteIcons {
    private static let folder: String = {
        let path = BrowserFiles.cache + "/icons"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return path
    }()
    private static var known: [String: Image?] = [:], fresh = Set<String>()
    private static func file(_ site: String) -> String { folder + "/" + String(site.unicodeScalars.map { $0.isASCII && $0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "." || $0 == "-" ? Character($0) : "_" }.prefix(120)) + ".png" }

    static func of(_ address: String) -> Image? {
        let site = Address.short(address)
        if let found = known[site] { return found }
        let image = FileManager.default.fileExists(atPath: file(site)) ? Image(path: file(site), fitting: 128, 128) : nil
        known[site] = .some(image)
        return image
    }
    /// Once for each site while the app runs, as they hardly ever change.
    static func keep(_ image: Image, _ address: String) {
        let site = Address.short(address)
        guard !site.isEmpty, fresh.insert(site).inserted else { return }
        known[site] = .some(image)
        _ = image.save(to: file(site))
    }
    static func forget() {
        (known, fresh) = ([:], [])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] { unlink(folder + "/" + name) }
    }

    /// The picture, or the first letter of the site on a color of its own.
    static func draw(_ address: String?, _ title: String, in r: Rect, on canvas: Canvas, _ theme: Theme, cell: Bool = false) {
        guard let address else { return canvas.draw(.folder, in: r, size: r.height, theme.accent) }
        if let image = of(address) {
            // Small ones would be a blur when large.
            let most = cell ? min(r.width * 0.62, max(32, Double(image.width))) : r.width, size = min(most, r.width), part = Rect(r.x + (r.width - size) / 2, r.y + (r.height - size) / 2, size, size)
            return canvas.draw(image, in: part, radius: size * 0.16)
        }
        let name = Address.short(address), letter = String((name.isEmpty ? title : name).first ?? "•").uppercased()
        let hue = name.utf8.reduce(5381) { ($0 &* 33) ^ Int($1) }, colors: [UInt32] = [0x5B8DEF, 0xE4713C, 0x4CA66B, 0xA567CF, 0xD65A82, 0x2E9FB0, 0xC08A2B, 0x6B74D6]
        let part = cell ? r.insetBy(r.width * 0.2) : r
        canvas.fill(part, radius: part.width * 0.24, Color(hex: colors[abs(hue) % colors.count]))
        let text = TextLayout(control: letter, font: Font(size: part.height * 0.56, weight: 600), color: Color(hex: 0xFFFFFF))
        canvas.draw(text, at: Point(part.x + (part.width - text.width) / 2, part.y + (part.height - text.height) / 2))
    }
}
