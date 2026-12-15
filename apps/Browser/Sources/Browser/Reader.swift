import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// Shows the text of a page without everything around it. The text is taken out of the page
/// by a script that the page can't reach, and shown in another page where no script runs.
enum Reader {
    struct Look: Codable, Equatable { var theme = "auto", font = "Inter", size = 18 }
    struct Article: Codable, Equatable { var title: String, author: String, language: String, text: String, isRightToLeft: Bool }
    static let themes: [(name: String, title: String, back: String, front: String, link: String)] = [
        ("white", tr("White"), "#ffffff", "#1d1d1f", "#0a62c9"), ("sepia", tr("Sepia"), "#f8f1e3", "#4f321c", "#a3541c"), ("gray", tr("Gray"), "#4a4a4d", "#e3e3e6", "#8fbcff"), ("night", tr("Night"), "#121212", "#c9c9cc", "#7fb0ff"),
    ]
    static let fonts = ["Inter", "Noto Serif", "Liberation Serif", "Liberation Sans", "JetBrains Mono"]

    /// Whether a page is an article, quick enough to run at each one.
    static let test = """
    (() => { let n = 0, all = 0; for (const p of document.querySelectorAll('p, pre')) { const l = p.textContent.trim().length; if (l > 80 && p.closest('nav,aside,footer,header,form') === null) { n++; all += l; } if (all > 1400 && n > 2) return true; } return false; })()
    """
    static let take = #"""
    (() => {
      const bad = /(^|[-_ ])(comments?|share|sharing|social|related|recommend\w*|promo\w*|sponsor\w*|advert\w*|ads?|newsletter|subscribe|sidebar|breadcrumbs?|cookie\w*|popup|modal|toolbar|navbox|navbar|menu|infobox|ambox|side-box|mw-editsection|noprint|reflist|hatnote|metadata|catlinks)($|[-_ ])/i;
      const good = /(^|[-_ ])(article|body|content|entry|main|post|story|text)($|[-_ ])/i;
      const name = e => ((typeof e.className === 'string' ? e.className : '') + ' ' + (e.id || ''));
      const links = e => { const l = e.textContent.length; if (!l) return 0; let n = 0; for (const a of e.querySelectorAll('a')) n += a.textContent.length; return n / l; };
      const seen = e => { const s = getComputedStyle(e); return s.display !== 'none' && s.visibility !== 'hidden'; };
      const score = new Map();
      for (const p of document.querySelectorAll('p, pre, blockquote, td')) {
        const t = p.textContent.trim(); if (t.length < 25 || p.closest('nav,aside,footer,form') || !seen(p)) continue;
        const s = 1 + (t.match(/[,，、،]/g) || []).length + Math.min(3, t.length / 100);
        let up = p.parentElement;
        for (let k = 0; up && up !== document.documentElement && k < 4; k++, up = up.parentElement) {
          if (!score.has(up)) score.set(up, (good.test(name(up)) ? 25 : 0) - (bad.test(name(up)) ? 40 : 0) + (up.tagName === 'ARTICLE' || up.tagName === 'MAIN' ? 30 : 0));
          score.set(up, score.get(up) + s / (k + 1));
        }
      }
      let best = null, most = 0;
      for (const [e, s] of score) { const v = s * (1 - links(e)); if (v > most) { most = v; best = e; } }
      if (!best) return null;
      const roots = [best];
      if (best.parentElement) for (const e of best.parentElement.children) if (e !== best && (score.get(e) || 0) * (1 - links(e)) > Math.max(10, most * 0.2)) roots.push(e);
      roots.sort((a, b) => a.compareDocumentPosition(b) & 4 ? -1 : 1);
      const text = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'), word = s => text(s).replace(/"/g, '&quot;');
      const keep = new Set('P H2 H3 H4 H5 H6 UL OL LI BLOCKQUOTE PRE CODE EM STRONG B I U S SUB SUP SMALL FIGURE FIGCAPTION TABLE THEAD TBODY TFOOT TR TD TH CAPTION BR HR DL DT DD KBD SAMP MARK CITE Q TIME'.split(' '));
      const drop = new Set('SCRIPT STYLE NOSCRIPT TEMPLATE NAV ASIDE FOOTER FORM BUTTON INPUT SELECT TEXTAREA IFRAME OBJECT EMBED CANVAS SVG VIDEO AUDIO DIALOG'.split(' '));
      const web = u => { try { const a = new URL(u, document.baseURI); return a.protocol === 'https:' || a.protocol === 'http:' ? a.href : null; } catch { return null; } };
      let size = 0;
      const write = n => {
        if (n.nodeType === 3) { size += n.data.length; return text(n.data); }
        if (n.nodeType !== 1 || size > 2e6) return '';
        const tag = n.tagName.toUpperCase();
        if (drop.has(tag) || n.getAttribute('aria-hidden') === 'true' || n.hidden || (!roots.includes(n) && bad.test(name(n)) && !good.test(name(n))) || !seen(n)) return '';
        if (tag === 'IMG') { const u = web(n.currentSrc || n.src || n.dataset.src || ''); return u && !(n.naturalWidth && n.naturalWidth < 60) ? `<img src="${word(u)}" alt="${word(n.alt || '')}">` : ''; }
        const inside = Array.from(n.childNodes, write).join('');
        if (tag === 'H1') return document.querySelectorAll('h1').length === 1 || inside.trim() === text(document.title).trim() ? '' : `<h2>${inside}</h2>`;
        if (tag === 'A') { const u = web(n.getAttribute('href') || ''); return u && inside.trim() ? `<a href="${word(u)}">${inside}</a>` : inside; }
        if (tag === 'BR' || tag === 'HR') return `<${tag.toLowerCase()}>`;
        if (!inside.trim() && tag !== 'TD' && tag !== 'TH') return '';
        if ((tag === 'UL' || tag === 'DIV' || tag === 'SECTION') && links(n) > 0.75 && !n.querySelector('img') && n.textContent.trim().length < 600 && n.querySelectorAll('a').length > 3) return '';
        if (tag === 'TD' || tag === 'TH') return `<${tag.toLowerCase()} colspan="${+n.colSpan || 1}" rowspan="${+n.rowSpan || 1}">${inside}</${tag.toLowerCase()}>`;
        return keep.has(tag) ? `<${tag.toLowerCase()}>${inside}</${tag.toLowerCase()}>` : /^(DIV|SECTION|ARTICLE|MAIN)$/.test(tag) ? `<div>${inside}</div>` : inside;
      };
      const meta = (...names) => { for (const k of names) { const m = document.querySelector(`meta[name="${k}"],meta[property="${k}"]`); if (m && m.content.trim()) return m.content.trim(); } return ''; };
      const h1 = document.querySelectorAll('h1');
      let author = meta('author', 'article:author', 'dc.creator'); if (/^https?:/.test(author)) author = '';
      return {title: (h1.length === 1 && h1[0].textContent.trim()) || meta('og:title') || document.title, author, language: document.documentElement.lang || '', text: roots.map(write).join('\n'), isRightToLeft: getComputedStyle(best).direction === 'rtl'};
    })()
    """#

    static func escape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    /// Automatic is as the rest of the screen: white or night.
    static func html(_ a: Article, _ look: Look, from address: String, isDark: Bool = false) -> String {
        let name = look.theme == "auto" ? isDark ? "night" : "white" : look.theme, t = themes.first { $0.name == name } ?? themes[0], font = fonts.contains(look.font) ? look.font : fonts[0], size = min(40, max(11, look.size))
        let language = a.language.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return """
        <!doctype html><html lang="\(language)" dir="\(a.isRightToLeft ? "rtl" : "ltr")"><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https:; style-src 'unsafe-inline'"><meta name="referrer" content="no-referrer"><title>\(escape(a.title))</title>
        <style>
        html { background: \(t.back); color: \(t.front); color-scheme: \(["gray", "night"].contains(t.name) ? "dark" : "light") }
        body { font: \(size)px/1.62 "\(font)", sans-serif; max-width: 38em; margin: 0 auto; padding: 3.2em 1.6em 5em; overflow-wrap: break-word }
        h1 { font-size: 1.9em; line-height: 1.2; margin: 0 0 .35em } h2 { font-size: 1.35em; line-height: 1.3; margin: 1.6em 0 .5em } h3, h4, h5, h6 { font-size: 1.1em; margin: 1.5em 0 .4em }
        .from { opacity: .62; font-size: .8em; margin: 0 0 2.2em } a { color: \(t.link); text-decoration-thickness: 1px; text-underline-offset: .15em }
        img { max-width: 100%; height: auto; border-radius: 6px; display: block; margin: 1.2em auto } figure { margin: 1.6em 0 } figcaption { font-size: .8em; opacity: .7; text-align: center }
        pre { font: .82em/1.5 "JetBrains Mono", monospace; background: color-mix(in srgb, currentColor 7%, transparent); padding: 1em; border-radius: 8px; overflow-x: auto } code, kbd, samp { font-family: "JetBrains Mono", monospace; font-size: .88em }
        blockquote { margin: 1.4em 0; padding-inline-start: 1.1em; border-inline-start: 3px solid color-mix(in srgb, currentColor 25%, transparent); opacity: .85 }
        table { border-collapse: collapse; font-size: .85em; display: block; overflow-x: auto; margin: 1.4em 0 } td, th { border: 1px solid color-mix(in srgb, currentColor 22%, transparent); padding: .4em .7em; text-align: start } hr { border: 0; border-top: 1px solid color-mix(in srgb, currentColor 22%, transparent); margin: 2em 0 }
        </style><h1>\(escape(a.title))</h1><p class="from">\(escape([a.author, Address.short(address)].filter { !$0.isEmpty }.joined(separator: " · ")))</p>\(a.text)</html>
        """
    }
}
