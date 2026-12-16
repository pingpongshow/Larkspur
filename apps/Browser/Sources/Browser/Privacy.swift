import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// Keeps those away who are on many sites only to see who goes where.
enum Privacy {
    /// They measure, trade in or sell what people do on sites of others. Sites themselves are never blocked, only their use from elsewhere.
    static let followers = """
    2mdn.net 33across.com 3lift.com adalyser.com addthis.com addtoany.com adform.net adgrx.com adition.com adjust.com admob.com adnxs.com adobedtm.com adroll.com adsafeprotected.com adsrvr.org adsymptotic.com adtechus.com advertising.com agkn.com amazon-adsystem.com amplitude.com app-measurement.com appsflyer.com atdmt.com bat.bing.com bidswitch.net bizible.com bizographics.com bluekai.com bounceexchange.com branch.io btloader.com casalemedia.com chartbeat.com chartbeat.net clarity.ms clickagy.com comscore.com connect.facebook.net contextweb.com crazyegg.com creativecdn.com criteo.com criteo.net crwdcntrl.net demdex.net doubleclick.net doubleverify.com everesttech.net exelator.com exponential.com eyeota.net flashtalking.com fullstory.com google-analytics.com googleadservices.com googlesyndication.com googletagmanager.com googletagservices.com gumgum.com heapanalytics.com hotjar.com hotjar.io id5-sync.com imrworldwide.com indexww.com inspectlet.com ipredictive.com kissmetrics.com krxd.net liadm.com licdn.com/li.lms-analytics lijit.com liveramp.com lkqd.net loopme.me luckyorange.com mathtag.com media.net mediamath.com mixpanel.com ml314.com moatads.com mookie1.com mouseflow.com mxpnl.com narrative.io nr-data.net omnitagjs.com omtrdc.net onaudience.com openx.net outbrain.com pardot.com parsely.com permutive.com pinimg.com/ct postrelease.com px.ads.linkedin.com pubmatic.com quantcount.com quantserve.com rfihub.com richrelevance.com rlcdn.com rubiconproject.com sc-static.net scorecardresearch.com segment.com segment.io semasio.net serving-sys.com sharethis.com sharethrough.com simpli.fi sitescout.com smartadserver.com snap.licdn.com spotxchange.com stackadapt.com static.ads-twitter.com statcounter.com stickyadstv.com taboola.com tapad.com teads.tv tiktokcdn.com/pixel trafficjunky.net tribalfusion.com truste.com/notice turn.com undertone.com unrulymedia.com w55c.net yieldmo.com yieldlab.net zemanta.com zeotap.com zopim.com/track
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    static func rules(_ followers: [String] = followers) -> String {
        let all: [[String: Any]] = followers.map { one in
            let parts = one.split(separator: "/", maxSplits: 1).map { $0.replacingOccurrences(of: ".", with: "\\.") }
            return ["trigger": ["url-filter": "^https?://([^/:]+\\.)?\(parts[0])\(parts.count > 1 ? "/" + parts[1] : "[/:]")", "load-type": ["third-party"]] as [String: Any], "action": ["type": "block"]]
        }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: all, options: [.sortedKeys])) ?? Data("[]".utf8), as: UTF8.self)
    }
    private(set) static var compiled: WebRules?
    private static var hasAsked = false
    /// Runs at once if they are ready, and again when they become so.
    static func whenReady(_ done: @escaping () -> Void) {
        if compiled != nil { return done() }
        waiting.append(done)
        guard !hasAsked else { return }
        hasAsked = true
        // The name says which list it is, so a newer one is compiled anew.
        let json = rules(), mark = json.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        WebRules.compile(json, name: "followers-" + String(mark, radix: 16), folder: BrowserFiles.cache + "/rules") { found in
            compiled = found
            let all = waiting
            waiting = []
            if found != nil { all.forEach { $0() } }
        }
    }
    private static var waiting: [() -> Void] = []
}

/// What the user decided for one site.
struct SiteSettings: Codable, Equatable {
    var zoom: Double?, blocks: Bool?, reader: Bool?, keepsPassword: Bool?, knowsProtection: Bool?
    var allowed: [String: Bool] = [:]
    /// Shown dark although it is light, as the rest of the system is.
    var dark: Bool?
    /// What the user hid on it, as CSS selectors.
    var hidden: [String]?
    /// Its own choice for pop-up windows, as in PopUps.
    var popUps: String?
    var isPlain: Bool { self == SiteSettings() }
}
struct AllSites: Codable, Equatable {
    var sites: [String: SiteSettings] = [:]
    static let store = SettingsStore<AllSites>("browser-sites", initial: .init())
    static func of(_ address: String) -> SiteSettings { store.settings.sites[Address.short(address)] ?? SiteSettings() }
    static func change(_ address: String, _ edit: (inout SiteSettings) -> Void) {
        let site = Address.short(address)
        guard !site.isEmpty else { return }
        store.change { all in
            var one = all.sites[site] ?? SiteSettings()
            edit(&one)
            all.sites[site] = one.isPlain ? nil : one
        }
    }
}

enum PrivacyReport {
    static func show(_ owner: BrowserWindow) {
        owner.session.followers { [weak owner] all in
            guard let owner else { return }
            let some = all.sorted { $0.sites > $1.sites }.prefix(12)
            let alert = Alert(tr("Privacy Report"), message: some.isEmpty ? tr("No followers have been found yet.") : tr("These were on several of the sites you visited. They are kept from recognizing you there."))
            if !some.isEmpty {
                alert.extra = Stack(.vertical, spacing: 4, alignment: .fill, some.map { Stack(.horizontal, [Label($0.domain, font: Font(size: 12)), Spacer(), Label(tr("\($0.sites) sites", one: "\($0.sites) site", count: $0.sites), font: Font(size: 12), isSecondary: true)]) })
            }
            alert.button(tr("OK")).show(on: owner.window)
        }
    }
    static func askToForget(_ owner: BrowserWindow?) {
        let spans: [(String, Double?)] = [(tr("The last hour"), 3600), (tr("Today"), Date().timeIntervalSince(Calendar.current.startOfDay(for: Date()))), (tr("Today and yesterday"), Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) + 86400), (tr("All of it"), nil)]
        let choice = PopUpButton(spans.map(\.0)), alert = Alert(tr("Clear History"), message: tr("This also removes cookies and other data of sites, so you may have to sign in again. Bookmarks and passwords stay."))
        alert.extra = choice
        alert.button(tr("Clear History"), role: .destructive) {
            let span = spans[choice.selected].1
            History.shared.forget(last: span)
            if span == nil { SiteIcons.forget() }
            BrowserWindow.forgetClosed()
            BrowserWindow.shared.forget(last: span)
        }.button(tr("Cancel"), role: .cancel).show(on: owner?.window)
    }
}
