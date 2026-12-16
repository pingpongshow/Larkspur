import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurWeb

/// What the user changed about how sites look: light ones shown dark while the
/// system is dark, and what they hid on them. Both are the user's own styles,
/// for the sites they chose, from the first moment of each page.
enum SiteLooks {
    static let message = "hide"
    private static let darkGroup = "larkspur-dark", hiddenGroup = "larkspur-hidden"

    /// Turns the page around and the colors back to theirs: what is white is dark grey,
    /// black is a soft white, and blue is still blue. Pictures and films are turned back,
    /// a little dimmer, as suits the dark.
    static let dark = """
    html { filter: invert(1) hue-rotate(180deg) contrast(0.82) !important; background-color: #fff !important; }
    img, picture, video, canvas, iframe, embed, object, svg image, [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; }
    """
    /// The addresses of a site, with or without "www.", by any scheme.
    static func patterns(_ site: String) -> [String] {
        let host = site.split(separator: ":").first.map(String.init) ?? site
        return ["*://\(host)/*", "*://www.\(host)/*"]
    }

    /// Anew, after a change, for every page.
    static func apply(to page: WebPage) {
        page.remove(group: darkGroup)
        page.remove(group: hiddenGroup)
        let sites = AllSites.store.settings.sites
        let dark = sites.filter { $0.value.dark == true }.keys.sorted().flatMap(patterns)
        if Theme.appearance == .dark, !dark.isEmpty { page.add(style: Self.dark, group: darkGroup, world: nil, allow: dark, allFrames: false) }
        for (site, one) in sites {
            guard let hidden = one.hidden, !hidden.isEmpty else { continue }
            // One rule each, as a selector a browser does not know would take the others with it.
            page.add(style: hidden.map { $0 + " { display: none !important; }" }.joined(separator: "\n"), group: hiddenGroup, world: nil, allow: patterns(site), allFrames: false)
        }
    }

    /// Whether a page is light without a dark look of its own. The answer is "true" or "false".
    static let isLight = """
    (() => {
      const lightness = e => {
        if (!e) return null;
        const c = (getComputedStyle(e).backgroundColor.match(/[\\d.]+/g) || []).map(Number);
        if (c.length < 3 || (c.length > 3 && c[3] < 0.5)) return null;
        return (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) / 255;
      };
      const l = lightness(document.body) ?? lightness(document.documentElement) ?? 1;
      return l > 0.62 && document.body && document.body.innerText.length > 0;
    })()
    """

    /// Lets the user click what they want gone. Each is hidden at once and told
    /// with a CSS selector; Escape or Done ends it.
    static func picker(hint: String, done: String) -> String {
        let words = (try? String(data: JSONEncoder().encode([hint, done]), encoding: .utf8)) ?? "[\"\",\"\"]"
        return """
        (() => {
          if (window.__larkspurPicking) return;
          window.__larkspurPicking = true;
          const [hint, doneWord] = \(words);
          const tell = m => window.webkit.messageHandlers.hide.postMessage(JSON.stringify(m));
          const host = document.createElement('div');
          host.style.cssText = 'all: initial; position: fixed; inset: 0; z-index: 2147483647; pointer-events: none;';
          const shadow = host.attachShadow({ mode: 'closed' });
          shadow.innerHTML = `<style>
            .frame { position: fixed; border: 2px solid #3b82f6; background: rgba(59,130,246,.18); border-radius: 4px; pointer-events: none; transition: all .06s; }
            .bar { position: fixed; left: 50%; top: 12px; transform: translateX(-50%); display: flex; gap: 12px; align-items: center; padding: 8px 8px 8px 16px;
                   font: 13px system-ui, sans-serif; color: #fff; background: rgba(30,30,34,.92); border-radius: 12px; box-shadow: 0 6px 24px rgba(0,0,0,.3); pointer-events: auto; }
            button { font: 600 13px system-ui, sans-serif; color: #fff; background: #3b82f6; border: 0; border-radius: 7px; padding: 5px 14px; cursor: pointer; }
          </style><div class="frame" hidden></div><div class="bar"><span></span><button></button></div>`;
          const frame = shadow.querySelector('.frame'), bar = shadow.querySelector('.bar');
          shadow.querySelector('span').textContent = hint;
          shadow.querySelector('button').textContent = doneWord;
          document.documentElement.appendChild(host);
          const plain = s => /^[A-Za-z][\\w-]*$/.test(s);
          const selector = e => {
            const parts = [];
            for (let n = e; n && n.nodeType === 1 && n !== document.documentElement; n = n.parentElement) {
              if (n.id && plain(n.id) && document.querySelectorAll('#' + n.id).length === 1) { parts.unshift('#' + n.id); break; }
              let part = n.localName;
              const kind = [...n.classList].find(c => plain(c) && c.length < 40);
              if (kind) part += '.' + kind;
              const same = n.parentElement ? [...n.parentElement.children].filter(c => c.localName === n.localName) : [];
              if (same.length > 1) part += ':nth-of-type(' + (same.indexOf(n) + 1) + ')';
              parts.unshift(part);
              if (n === document.body) break;
            }
            return parts.join(' > ');
          };
          let chosen = null;
          const pick = e => {
            let n = e;
            // Not the whole page, but what is on it.
            while (n && (n === document.body || n === document.documentElement || n.offsetWidth * n.offsetHeight > innerWidth * innerHeight * 0.9)) n = null;
            return n;
          };
          const move = ev => {
            chosen = pick(document.elementFromPoint(ev.clientX, ev.clientY));
            if (!chosen || chosen === host) { frame.hidden = true; return; }
            const r = chosen.getBoundingClientRect();
            Object.assign(frame.style, { left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
            frame.hidden = false;
          };
          const end = () => {
            removeEventListener('mousemove', move, true); removeEventListener('click', click, true); removeEventListener('keydown', key, true);
            host.remove(); window.__larkspurPicking = false; tell({ done: true });
          };
          const click = ev => {
            if (ev.composedPath().includes(bar)) return;
            ev.preventDefault(); ev.stopPropagation();
            if (!chosen) return;
            const s = selector(chosen);
            chosen.style.setProperty('display', 'none', 'important');
            frame.hidden = true;
            if (s) tell({ selector: s });
          };
          const key = ev => { if (ev.key === 'Escape') { ev.preventDefault(); end(); } };
          shadow.querySelector('button').addEventListener('click', ev => { ev.stopPropagation(); end(); });
          addEventListener('mousemove', move, true); addEventListener('click', click, true); addEventListener('keydown', key, true);
        })()
        """
    }
    struct Picked: Decodable { var selector: String?, done: Bool? }
}
