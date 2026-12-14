import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// Names and passwords for sites, which the keyring keeps. The scripts run where pages can't
/// see them, and only in the page itself, never in what others put into it.
enum Passwords {
    static let message = "passwords"
    static let watch = #"""
    (() => {
      if (window !== window.top) return;
      const tell = m => window.webkit.messageHandlers.passwords.postMessage(JSON.stringify(m));
      const shown = e => e.offsetWidth > 0 && e.offsetHeight > 0;
      const secrets = f => Array.from((f || document).querySelectorAll('input[type=password]')).filter(shown);
      const nameOf = p => {
        const all = Array.from((p.form || document).querySelectorAll('input')).filter(e => shown(e) && /^(text|email|tel|url|)$/.test(e.getAttribute('type') || ''));
        return all.find(e => /username|email/.test(e.autocomplete)) || all.filter(e => e.compareDocumentPosition(p) & 4).pop() || null;
      };
      const pair = e => {
        if (!(e instanceof HTMLInputElement)) return null;
        if (e.type === 'password') return {user: nameOf(e), secret: e};
        const s = secrets(e.form)[0];
        if (s && nameOf(s) === e) return {user: e, secret: s};
        return /username/.test(e.autocomplete) ? {user: e, secret: null} : null;
      };
      let last = null;
      const ask = e => {
        const p = pair(e); if (!p) return; last = p;
        const r = e.getBoundingClientRect(), all = p.secret ? secrets(p.secret.form) : [];
        tell({what: 'field', x: r.x, y: r.y, width: r.width, height: r.height, isEmpty: !e.value, isNew: !!p.secret && (p.secret.autocomplete === 'new-password' || all.length > 1) && e.type === 'password'});
      };
      // Only after the user did something: no menu opens because a page wants it.
      addEventListener('focusin', e => { if (navigator.userActivation.isActive) ask(e.target); }, true);
      addEventListener('click', e => { if (document.activeElement === e.target) ask(e.target); }, true);
      addEventListener('focusout', e => { if (pair(e.target)) tell({what: 'left'}); }, true);
      let sent = '';
      const keep = form => {
        const s = secrets(form).filter(e => e.value); if (!s.length) return;
        const p = s[s.length - 1], u = nameOf(s[0]), now = JSON.stringify([u ? u.value : '', p.value]);
        if (now !== sent) { sent = now; tell({what: 'used', user: u ? u.value : '', password: p.value}); }
      };
      addEventListener('submit', e => keep(e.target), true);
      addEventListener('keydown', e => { if (e.key === 'Enter' && pair(e.target)) keep(e.target.form); }, true);
      addEventListener('click', e => { const b = e.target.closest && e.target.closest('button, input[type=submit], [role=button]'); if (b && secrets(b.form || null).some(p => p.value)) keep(b.form || null); }, true);
      window.larkspurFill = (user, password, all) => {
        const p = last; if (!p) return false;
        const set = (e, v) => { if (!e || v === null) return; Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, v); for (const k of ['input', 'change']) e.dispatchEvent(new Event(k, {bubbles: true})); };
        set(p.user, user); for (const e of all && p.secret ? secrets(p.secret.form) : [p.secret]) set(e, password);
        if (p.secret) { if (!all) p.secret.focus(); }
        return true;
      };
    })();
    """#
    struct Message: Decodable { var what: String, x, y, width, height: Double?, isEmpty, isNew: Bool?, user, password: String? }

    static func quoted(_ s: String) -> String { String(decoding: (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8), as: UTF8.self).replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029") }
    static func fill(_ user: String?, _ password: String, all: Bool = false) -> String { "window.larkspurFill(\(user.map(quoted) ?? "null"), \(quoted(password)), \(all))" }
    /// Passwords never go where others could read them on the way.
    static func place(_ address: String) -> String? {
        guard let parts = URLComponents(string: address), let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        guard parts.scheme == "https" || parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host) else { return nil }
        return host + (parts.port.map { ":\($0)" } ?? "")
    }
    /// Three groups, easy to read aloud, and enough for every rule that sites have.
    static func strong() -> String {
        var random = SystemRandomNumberGenerator()
        let small = Array("abcdefghjkmnpqrstuvwxyz"), large = Array("ABCDEFGHJKMNPQRSTUVWXYZ"), digits = Array("23456789")
        var all = (0..<18).map { _ in small.randomElement(using: &random)! }, places = Array(0..<18).shuffled(using: &random)
        all[places.removeLast()] = digits.randomElement(using: &random)!
        all[places.removeLast()] = large.randomElement(using: &random)!
        return stride(from: 0, to: 18, by: 6).map { String(all[$0..<$0 + 6]) }.joined(separator: "-")
    }
}
