import Foundation
@_spi(Shell) import LarkspurKit

/// Windows a page opens without being asked: kept back with a notice, kept back, or let through,
/// for each site or as the settings say for all of them.
enum PopUps {
    static let notify = "notify", block = "block", allow = "allow"
    static let all = [notify, block, allow]
    static func name(_ choice: String) -> String {
        switch choice {
        case block: tr("Block Without Notice")
        case allow: tr("Allow")
        default: tr("Block and Notify")
        }
    }
    /// What holds for a site.
    static func choice(for address: String) -> String {
        let own = AllSites.of(address).popUps
        return own.flatMap { all.contains($0) ? $0 : nil } ?? (all.contains(BrowserSettings.now.popUps) ? BrowserSettings.now.popUps : notify)
    }
    /// The site's choice; the same as for all sites is no choice of its own.
    static func choose(_ choice: String, for address: String) {
        AllSites.change(address) { $0.popUps = choice == BrowserSettings.now.popUps ? nil : choice }
    }
    /// Where a window would have gone: the site and its page, not too long.
    static func shown(_ address: String) -> String {
        guard let c = URLComponents(string: address), c.host?.isEmpty == false else { return String(address.prefix(60)) }
        let whole = Address.short(address) + (c.path == "/" ? "" : c.path)
        return whole.count > 60 ? String(whole.prefix(59)) + "…" : whole
    }
    /// A small window in front of another, crossed out.
    static let symbol = Symbol(path: "M3 12 V4.5 H13 V8 M3 12 H6.5 M7 8.5 H17 V16 H7 Z M10.4 10.6 L13.6 13.9 M13.6 10.6 L10.4 13.9")
}
