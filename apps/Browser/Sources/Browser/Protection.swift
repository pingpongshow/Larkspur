import Foundation
import LarkspurSystem

/// Copy-protected films and music. Only companies that sell the protection can make a part that
/// opens them, and none gives it to an engine like ours. So the answer is always no.
enum Protection {
    /// Without any answer, players fall over even where they could play something else.
    static let answer = #"""
    (() => {
      if (!window.isSecureContext || navigator.requestMediaKeySystemAccess) return;
      const no = {requestMediaKeySystemAccess(system, wishes) {
        if (!system || !wishes || !wishes.length) return Promise.reject(new TypeError('A system and at least one configuration are needed.'));
        document.dispatchEvent(new CustomEvent('larkspur-protected', {detail: String(system)}));
        return Promise.reject(new DOMException('Unsupported keySystem or supportedConfigurations.', 'NotSupportedError'));
      }};
      Object.defineProperty(Navigator.prototype, 'requestMediaKeySystemAccess', {value: no.requestMediaKeySystemAccess, writable: true, enumerable: true, configurable: true});
    })();
    """#
    /// Hears in our own world that the page asked. It says no more than that.
    static let message = "protection"
    static let watch = "document.addEventListener('larkspur-protected', () => window.webkit.messageHandlers.protection.postMessage('asked'), {once: true});"

    /// Those whose films or songs are protected throughout. Many others only ask to find out what there is, and play without.
    static let services = "netflix.com disneyplus.com hulu.com hbomax.com max.com primevideo.com peacocktv.com paramountplus.com tv.apple.com music.apple.com music.amazon.com spotify.com tidal.com crunchyroll.com starz.com fubo.tv sling.com tv.youtube.com dazn.com nowtv.com hotstar.com".split(separator: " ").map(String.init)
        + [ProcessInfo.processInfo.environment["LARKSPUR_PROTECTED"]].compactMap { $0 } // for tests
    static func isService(_ address: String) -> Bool {
        guard let parts = URLComponents(string: address), parts.scheme == "https", let host = parts.host?.lowercased() else { return false }
        return services.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    /// Other browsers, those first that bring the licensed part for this kind of computer.
    static var others: [DesktopEntry] {
        let all = FileApps.apps(for: "x-scheme-handler/https").filter { $0.id != "org.larkspur.Browser" }
        return all.filter(mayPlay) + all.filter { !mayPlay($0) }
    }
    static func mayPlay(_ app: DesktopEntry) -> Bool { mayPlay(app.id) }
    static func mayPlay(_ id: String) -> Bool { makers.contains { id.lowercased().contains($0) } }
    #if arch(arm64)
    /// Chrome has it for ARM since 2026, Firefox does not.
    private static let makers = ["chrome"]
    static let proposed = (name: "Google Chrome", id: "com.google.Chrome")
    #else
    private static let makers = ["chrome", "firefox", "edge", "brave", "opera", "vivaldi"]
    static let proposed = (name: "Firefox", id: "org.mozilla.firefox")
    #endif
}
