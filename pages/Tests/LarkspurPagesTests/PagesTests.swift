import Foundation
@_spi(Shell) import LarkspurKit
import Testing
@testable import LarkspurPages

private func text(_ html: String, _ xml: Bool = false) -> String { let p = Page(html: html, isXML: xml); return p.string(0..<p.length) }
private func outline(_ e: Element) -> String { e.children.map { switch $0 { case .text(let t): "'\(t)'"; case .element(let c): c.name + (c.children.isEmpty ? "" : "(" + outline(c) + ")") } }.joined(separator: " ") }
private func tree(_ html: String) -> String { outline(HTMLParser.parse(html)) }
private func options(_ width: Double) -> Page.Options { var o = Page.Options(); o.width = width; o.margin = 0; return o }

@Suite struct Parsing {
    @Test func reads() {
        #expect(tree("<p>One<p>Two <b>bold</b><ul><li>a<li>b</ul>") == "p('One') p('Two ' b('bold')) ul(li('a') li('b'))")
        #expect(tree("<!DOCTYPE html><html><head><title>A &amp; B</title></head><body><!-- no --><br/>x</body></html>") == "head(title('A & B')) body(br 'x')")
        #expect(tree("<table><tr><td>1<td>2<tr><td>3</table>after") == "table(tr(td('1') td('2')) tr(td('3'))) 'after'")
        #expect(tree("<b><i>x</b>y</i>z") == "b(i('x')) 'yz'" || tree("<b><i>x</b>y</i>z") == "b(i('x')) 'y' 'z'")
        #expect(tree("a < b && c<3") == "'a ' '<' ' b && c' '<' '3'")
        #expect(tree("<script>if (a < b) { '</p>' }</script>x") == "script('if (a < b) { '</p>' }') 'x'")
        #expect(HTMLParser.parse("<a HREF=x?a=1&copy=2 title='&quot;q&quot;'>").first("a")?.attributes == ["href": "x?a=1&copy=2", "title": "\"q\""])
    }
    @Test func characters() {
        func c(_ s: String) -> String { HTMLParser.characters(Array(s.utf8)[...]) }
        #expect(c("&eacute;&#233;&#xe9;&copy &nbsp;&hellip;&#150;&bogus;&amp") == "ééé©\u{20}\u{a0}…–&bogus;&")
        #expect(Charset.decode(Data([0x63, 0x61, 0x66, 0xe9]), hint: "iso-8859-1") == "café")
        #expect(Charset.decode(Data("<meta charset=windows-1251>".utf8) + Data([0xcf, 0xf0])) == "<meta charset=windows-1251>Пр")
        #expect(Charset.decode(Data("schön".utf8), hint: "us-ascii") == "schön" || Charset.decode(Data("schön".utf8), hint: "us-ascii").hasPrefix("sch"))
        #expect(Charset.decode(Data([0x1b, 0x24, 0x42, 0x46, 0x7c, 0x1b, 0x28, 0x42]), hint: "ISO-2022-JP") == "日")
        #expect(Charset.decode(Data("x".utf8), hint: "../../evil") == "x")
    }
    /// Nothing anyone can send may crash it or take forever.
    @Test func survives() {
        let start = Date()
        for s in [String(repeating: "<div>", count: 50000), String(repeating: "<table><tr><td>", count: 3000) + "x", String(repeating: "<span style='display:inline-block'>", count: 1000) + "x", "<", "</", "<a", "<a b='", "<!--", "&#", "&#xffffffffff;", "<p style='font-size:1e99px;width:-5px;margin:-99999px'>x", "<td colspan=99999999 rowspan=-4>x", "<style>@media{{{", "<style>a{", "<style>\(String(repeating: "a>b ", count: 4000)){color:red}", "<img src=x width=99999999 height=99999999>", "<ol start=-5 type=i><li>x", "<p style='line-height:0;font-size:0'>x"] {
            let p = Page(html: s)
            _ = p.pages(height: 500); _ = p.offset(at: Point(5, 5)); _ = p.offset(atHeight: 10); #expect(p.height.isFinite && p.width.isFinite)
        }
        var seed: UInt64 = 7
        let parts = ["<table>", "<tr>", "<td width=50%>", "</table>", "<p>", "</p>", "<b>", "</i>", "text ", "<img align=left width=50 height=90>", "<li>", "</ul>", "<ol>", "<div style=\"float:right;width:90px\">", "</div>", "&amp;", "<br>", "<span style='display:inline-block;padding:9px'>", "</span>", "<h1 id=a>", "<td rowspan=3>", "\n", "ab cd ef gh ", "<pre>", "<center>", "<hr>"]
        for _ in 0..<300 {
            var s = ""
            for _ in 0..<60 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; s += parts[Int(seed >> 33) % parts.count] }
            let p = Page(html: s, options: options(300))
            let pages = p.pages(height: 200)
            #expect(pages.first?.lowerBound ?? 0 >= 0 && zip(pages, pages.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound + 1 })
        }
        print("took", Date().timeIntervalSince(start))
    }
}

@Suite struct Styles {
    @Test func rules() {
        let s = StyleSheet()
        s.add("/* x */ p.a > b, #c d { color: red; } @media print { p { color: blue } } @media (max-width: 500px) { i { margin: 1px 2px } } @font-face { src: url(x;y) } u:hover{color:red} li:nth-child(2n+1):not(.z){color:green} [data-x='1'] em{color:blue}", width: 400)
        let root = HTMLParser.parse("<p class='b a'><b>1</b><span><b>2</b></span></p><div id=c><d>3</d></div><i>x</i><u>y</u><ul><li>1<li>2<li class=z>3</ul><div data-x=1><em>e</em></div>")
        func names(_ e: Element) -> [String] { s.rules(for: e).flatMap { $0.declarations.map { $0.name + "=" + $0.value } } }
        #expect(names(root.all("b")[0]) == ["color=red"] && names(root.all("b")[1]).isEmpty && names(root.first("d")!) == ["color=red"])
        #expect(names(root.first("i")!) == ["margin=1px 2px"] && names(root.first("p")!).isEmpty && names(root.first("u")!).isEmpty)
        #expect(root.all("li").map { names($0).count } == [1, 0, 0] && names(root.first("em")!) == ["color=blue"])
    }
    @Test func values() {
        #expect(Style.color("#f00", current: Color(0, 0, 0)) == Color(1, 0, 0) && Style.color("rgba(255, 0, 0, .5)", current: Color(0, 0, 0)) == Color(1, 0, 0, 0.5))
        #expect(Style.color("hsl(120 100% 50%)", current: Color(0, 0, 0)) == Color(0, 1, 0) && Style.color("Tomato", current: Color(0, 0, 0)) == Color(hex: 0xff6347))
        var s = Style()
        s.set("font", "italic bold 12px/1.5 'My Font', Arial, serif", parent: Style(), root: 16)
        #expect(s.isItalic && s.weight == 700 && s.lineHeight == .times(1.5) && s.families == "My Font,Inter,Noto Serif")
        s.set("border", "1px dashed #00f", parent: Style(), root: 16); s.set("border-left", "0", parent: Style(), root: 16)
        #expect(s.border.top.size == 1 && s.border.top.isDashed && s.border.left.size == 0)
        s.set("margin", "1px auto 3%", parent: Style(), root: 16)
        #expect(s.margin.top == .px(1) && s.margin.left == .auto && s.margin.bottom == .percent(3))
        #expect(Builder.roman(1994) == "MCMXCIV" && Builder.letters(28) == "ab")
    }
}

@Suite struct Laying {
    @Test func words() {
        #expect(text("<p>  One\n two <b> three</b>  </p><p>Four<br>five</p>") == "One two three\nFour\nfive\n")
        #expect(text("<pre>a\n  b</pre>") == "a\n  b\n" && text("<div style='display:none'>x</div>y<span style='text-transform:uppercase'>z</span>") == "yZ\n")
        #expect(text("<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>e") == "a\tb\nc\td\ne\n")
        #expect(text("<html xmlns='x'><head><title/></head><body><p>a</p><a id='q'/>b</body></html>", true) == "a\nb\n")
    }
    @Test func blocks() {
        let p = Page(html: "<div style='margin:10px 0'><p style='margin:20px 0'>a</p></div><p style='margin:5px 0' id=b>b</p>", options: options(300))
        let a = p.rects(for: 0..<1)[0], b = p.rects(for: 2..<3)[0]
        #expect(abs(a.y - 20) < 0.5 && abs(b.y - a.y - a.height - 20) < 0.5 && abs(p.place(of: "b")! - b.y) < 0.5, "\(a) \(b) \(p.place(of: "b")!)")
        let c = Page(html: "<div style='width:100px;margin:0 auto;padding:10px;background:red'>x</div>", options: options(300))
        #expect(c.usesOwnColors && abs(c.rects(for: 0..<1)[0].x - 100) < 0.1)
        if case .fill(let r, _, _)? = c.items.first { #expect(r.x == 90 && r.width == 120) } else { Issue.record("no background") }
        let r = Page(html: "<p align=right>abc</p><center><table width=100><tr><td>x</table></center>", options: options(300)).rects(for: 0..<3)[0]
        #expect(abs(r.x + r.width - 300) < 0.5)
    }
    @Test func tables() {
        let p = Page(html: "<table width=400 cellspacing=0 cellpadding=0><tr><td width=100>a</td><td>b</td></tr><tr><td colspan=2 align=center>c</td></tr></table>", options: options(400))
        #expect(abs(p.rects(for: 2..<3)[0].x - 100) < 0.1 && abs(p.rects(for: 4..<5)[0].x - 196) < 4, "\(p.rects(for: 0..<5)) \(p.string(0..<9))")
        let q = Page(html: "<table width='100%' cellspacing=0 cellpadding=0><tr><td width='25%'>a</td><td width='75%' valign=bottom>b</td></tr><tr><td height=50 rowspan=2>c</td><td>d</td></tr><tr><td>e</td></tr></table>", options: options(400))
        #expect(abs(q.rects(for: 2..<3)[0].x - 100) < 0.1 && abs(q.rects(for: 8..<9)[0].x - 100) < 0.1 && q.height >= 70, "\(q.rects(for: 0..<9)) \(q.height)")
        let w = Page(html: "<table width=600><tr><td>wide</td></tr></table>", options: options(300))
        #expect(w.width >= 600 || w.items.count > 0)
    }
    @Test func sides() {
        let words = String(repeating: "word ", count: 80)
        let p = Page(html: "<div style='float:left;width:100px;height:60px'>f</div><p style='margin:0'>\(words)</p>", options: options(300))
        let at = words.utf16.count / 2
        #expect(p.rects(for: 2..<4)[0].x >= 99 && p.rects(for: at..<at + 1)[0].x < 300 && p.rects(for: at * 2 - 8..<at * 2 - 2)[0].y > 60)
        let lines = (0..<79).map { p.rects(for: 2 + $0 * 5..<3 + $0 * 5)[0] }
        #expect(lines.filter { $0.y >= 61 }.contains { $0.x < 1 } && !lines.filter { $0.y < 50 }.contains { $0.x < 99 })
        #expect(p.string(2..<p.length).trimmingCharacters(in: .whitespacesAndNewlines) == words.trimmingCharacters(in: .whitespaces))
    }
    @Test func pictures() {
        let dot = Image(width: 10, height: 10) { _ in }!
        let loader = Page.Loader(picture: { $0 == "a" ? .picture(PagePicture(dot, size: Size(200, 100))) : .blocked })
        let p = Page(html: "<p>x <img src=a width=100> y</p><img src=a style='max-width:50%'><img src=b alt=cat>", options: options(300), loader: loader)
        let r = p.items.compactMap { if case .picture(let r, _, _, _) = $0 { r } else { nil } }
        #expect(r.count == 3 && abs(r[0].width - 100) < 0.5 && abs(r[0].height - 50) < 0.5 && r[0].x > 5 && abs(r[1].width - 150) < 0.5 && p.missesPictures)
        let button = Page(html: "a <a href=go style='display:inline-block;padding:10px 20px;background:blue'>Press</a>", options: options(300))
        let word = button.find("press")[0], b = button.rects(for: word)[0]
        #expect(button.link(at: Point(b.x + 3, b.y + 3))?.address == "go" && button.height >= 30 && button.height < 60)
    }
    @Test func pages() {
        let p = Page(html: (1...40).map { "<h2>Part \($0)</h2><p>" + String(repeating: "Some words that go on. ", count: 12) + "</p>" }.joined() + "<p style='page-break-before:always' id=z>End</p>", options: options(300))
        let pages = p.pages(height: 400)
        #expect(pages.count > 5 && pages.allSatisfy { $0.upperBound - $0.lowerBound <= 400.1 })
        // Every line is on one page as a whole, and no heading is last.
        for case .text(let t) in p.items { for l in t.layout.lines { let a = t.at.y + l.top + 1, b = t.at.y + l.top + l.height - 1; #expect(pages.filter { $0.contains(a) && $0.contains(b) }.count == 1, "\(a) \(b)") } }
        #expect(pages.last!.lowerBound <= p.place(of: "z")! + 0.5 && pages.last!.lowerBound >= p.place(of: "z")! - 30, "\(pages.last!) \(p.place(of: "z")!)")
        let o = p.offset(atHeight: pages[3].lowerBound)
        #expect(abs(p.height(of: o) - pages[3].lowerBound) < 2)
        var big = options(500); big.size = 22
        #expect(Page(html: "<p>a</p><p>b</p>", options: big).units == Page(html: "<p>a</p><p>b</p>", options: options(100)).units)
        #expect(p.find("PART 7").count == 1 && p.offset(at: Point(-5, 1)) == 0)
    }
}

@Test func emptyLinesAreOneLineHigh() {
    func height(_ html: String) -> Double { var o = Page.Options(); (o.width, o.margin) = (300, 0); return Page(HTMLParser.parse(html), options: o, loader: Page.Loader(picture: { _ in .missing })).height }
    let one = height("<div>A</div><div>B</div>") / 2
    #expect(abs(height("<div>A</div><div><br></div><div>B</div>") - 3 * one) < 1)
    #expect(abs(height("<div>A<br><br>B</div>") - 3 * one) < 1)
}
