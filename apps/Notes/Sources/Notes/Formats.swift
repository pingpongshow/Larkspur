import Foundation
import LarkspurKit
import LarkspurPages

/// Notes in other forms: HTML, as for the clipboard, mail servers and pages; Markdown; plain text.
enum Formats {
    // MARK: HTML

    /// A picture's data for a page: inline, or a name the caller keeps it under.
    typealias Source = (_ id: String, _ a: Attachment) -> String?

    static func html(_ body: NoteBody, title: String? = nil, pictures: Source = { _, _ in nil }) -> String {
        let t = body.text, units = Array(t.string.utf16), ranges = t.paragraphRanges
        var out = "", open: [String] = []
        func close(to depth: Int) { while open.count > depth { out += "</\(open.removeLast())>" } }
        func inline(_ r: Range<Int>) -> String {
            var s = ""
            for run in t.runs(in: r) {
                let text = String(utf16CodeUnits: Array(units[run.range]), count: run.range.count)
                if let id = run.style.attachment, let a = body.attachments[id] { s += attachment(id, a, pictures); continue }
                var piece = escape(text)
                let st = run.style
                if st.isBold { piece = "<b>\(piece)</b>" }
                if st.isItalic { piece = "<i>\(piece)</i>" }
                if st.isUnderlined { piece = "<u>\(piece)</u>" }
                if st.isStruck { piece = "<s>\(piece)</s>" }
                if let h = st.highlight { piece = "<span style=\"color:\(hex(h.lightColor));background-color:\(hex(h.lightColor))22\" data-highlight=\"\(h.rawValue)\">\(piece)</span>" }
                if let link = st.link { piece = "<a href=\"\(escape(link, quotes: true))\">\(piece)</a>" }
                s += piece
            }
            return s.isEmpty ? "<br>" : s
        }
        var i = 0
        while i < ranges.count {
            let p = t.paragraphs[i], r = ranges[i]
            let align = p.alignment == .leading ? "" : " style=\"text-align:\(p.alignment == .center ? "center" : "right")\""
            if p.kind.isList {
                // Lists, one in another by depth; a list of another kind begins anew.
                close(to: 0)
                var depths: [RichText.Paragraph.Kind] = []
                func attrs(_ k: RichText.Paragraph.Kind) -> String { k == .checklist ? " class=\"checklist\"" : k == .dash ? " class=\"dashed\"" : "" }
                func tag(_ k: RichText.Paragraph.Kind) -> String { k == .number ? "ol" : "ul" }
                while i < ranges.count, t.paragraphs[i].kind.isList {
                    let q = t.paragraphs[i]
                    while depths.count > q.indent + 1 { out += "</\(open.removeLast())>"; depths.removeLast() }
                    if depths.count == q.indent + 1, depths.last != q.kind { out += "</\(open.removeLast())>"; depths.removeLast() }
                    while depths.count < q.indent + 1 { out += "<\(tag(q.kind))\(attrs(q.kind))>"; open.append(tag(q.kind)); depths.append(q.kind) }
                    let checked = q.kind == .checklist && q.isChecked ? " class=\"checked\"" : ""
                    out += "<li\(checked)>\(inline(ranges[i]))</li>"
                    i += 1
                }
                close(to: 0)
                continue
            }
            var html: String
            switch p.kind {
            case .title: html = "<h1\(align)>\(inline(r))</h1>"
            case .heading: html = "<h2\(align)>\(inline(r))</h2>"
            case .subheading: html = "<h3\(align)>\(inline(r))</h3>"
            case .mono: html = "<pre>\(escape(String(utf16CodeUnits: Array(units[r]), count: r.count)))</pre>"
            default: html = "<div\(align)>\(inline(r))</div>"
            }
            if p.indent > 0 { html = String(repeating: "<blockquote style=\"margin-left:2em;border:none\">", count: p.indent) + html + String(repeating: "</blockquote>", count: p.indent) }
            if p.isQuote { html = "<blockquote>\(html)</blockquote>" }
            out += html
            i += 1
        }
        close(to: 0)
        let head = title.map { "<head><meta charset=\"utf-8\"><title>\(escape($0))</title></head>" } ?? "<head><meta charset=\"utf-8\"></head>"
        return "<html>\(head)<body>\(out)</body></html>"
    }
    private static func attachment(_ id: String, _ a: Attachment, _ pictures: Source) -> String {
        switch a.kind {
        case .picture:
            guard let src = pictures(id, a) else { return "" }
            return "<img src=\"\(escape(src, quotes: true))\" alt=\"\(escape(a.name, quotes: true))\"\(a.width.map { " width=\"\(Int(min(800, $0)))\"" } ?? "")>"
        case .file:
            guard let src = pictures(id, a) else { return escape("[\(a.name)]") }
            return "<a href=\"\(escape(src, quotes: true))\">\(escape(a.name))</a>"
        case .table:
            let rows = a.cells ?? []
            return "<table border=\"1\" style=\"border-collapse:collapse\">" + rows.map { "<tr>" + $0.map { "<td style=\"padding:4px 8px\">\(escape($0).replacingOccurrences(of: "\n", with: "<br>"))</td>" }.joined() + "</tr>" }.joined() + "</table>"
        }
    }
    static func escape(_ s: String, quotes: Bool = false) -> String {
        var out = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if quotes { out = out.replacingOccurrences(of: "\"", with: "&quot;") }
        return out
    }
    private static func hex(_ c: Color) -> String { String(format: "#%02X%02X%02X", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255)) }

    /// A note from a page. `picture` gives the data that an image's address stands for.
    static func read(html: String, picture: @escaping (String) -> (Data, String)? = { _ in nil }) -> NoteBody {
        let root = HTMLParser.parse(html)
        var b = Builder(picture: picture)
        b.walk(root.first("body") ?? root)
        return b.finish()
    }

    /// Builds rich text from the elements of a page.
    private struct Builder {
        var picture: (String) -> (Data, String)?
        var parts: [RichText] = [], line = RichText(), paragraph = RichText.Paragraph()
        var style = RichText.Style()
        var attachments: [String: Attachment] = [:]
        var lists: [(kind: RichText.Paragraph.Kind, depth: Int)] = []
        var quote = 0, indent = 0
        var inPre = false

        mutating func breakLine() {
            var p = paragraph
            p.isQuote = quote > 0
            if let list = lists.last { p.indent = list.depth } else { p.indent = min(RichText.Paragraph.deepest, indent) }
            line.setParagraph(0, p)
            parts.append(line)
            line = RichText()
            paragraph = RichText.Paragraph()
            if let list = lists.last { paragraph.kind = list.kind }
        }
        /// Ends the paragraph under way if it has something.
        mutating func endBlock() { if line.length > 0 { breakLine() } }
        mutating func add(_ text: String) {
            var text = text
            if !inPre {
                text = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
                while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
                if line.length == 0 { text = String(text.drop { $0 == " " }) }
                if text.isEmpty { return }
            }
            if inPre {
                let pieces = text.split(separator: "\n", omittingEmptySubsequences: false)
                for (k, piece) in pieces.enumerated() {
                    if k > 0 { paragraph.kind = .mono; breakLine(); paragraph.kind = .mono }
                    line.insert(RichText(String(piece), style: style), at: line.length)
                }
                return
            }
            line.insert(RichText(text, style: style), at: line.length)
        }
        mutating func walk(_ e: Element) {
            for node in e.children {
                switch node {
                case .text(let t): add(t)
                case .element(let c): element(c)
                }
            }
        }
        mutating func element(_ e: Element) {
            let name = e.name.lowercased(), saved = style
            switch name {
            case "script", "style", "head", "title": return
            case "br": breakLine(); return
            case "b", "strong": style.isBold = true
            case "i", "em": style.isItalic = true
            case "u", "ins": style.isUnderlined = true
            case "s", "strike", "del": style.isStruck = true
            case "a": if let href = e["href"], !href.hasPrefix("javascript:") { style.link = href }
            case "span", "font":
                if let h = e["data-highlight"].flatMap(RichText.Highlight.init(rawValue:)) { style.highlight = h }
                let css = (e["style"] ?? "").lowercased()
                if css.contains("font-weight:bold") || css.contains("font-weight: bold") || css.contains("font-weight:700") { style.isBold = true }
                if css.contains("italic") { style.isItalic = true }
                if css.contains("line-through") { style.isStruck = true }
                if css.contains("underline") { style.isUnderlined = true }
            case "img":
                if let src = e["src"], let data = picture(src)?.0 ?? dataURL(src) {
                    let id = Library.shared.keep(data)
                    let size = Image(data: data, fitting: 4096, 4096).map { ($0.width, $0.height) }
                    attachments[id] = Attachment(kind: .picture, name: e["alt"] ?? "", type: "image", width: size.map { Double($0.0) }, height: size.map { Double($0.1) })
                    var s = style; s.attachment = id
                    line.insert(RichText("\u{FFFC}", style: s), at: line.length)
                }
                return
            case "object", "embed":
                // How Apple's Notes writes a file: `<object type="application/x-apple-msg-attachment" data="cid:…">`.
                if let src = e["data"] ?? e["src"], let (data, name) = picture(src) {
                    let id = Library.shared.keep(data), ending = (name as NSString).pathExtension.lowercased()
                    if let image = ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(ending) ? Image(data: data, fitting: 4096, 4096) : nil {
                        attachments[id] = Attachment(kind: .picture, name: name, type: "image/" + ending, width: Double(image.width), height: Double(image.height))
                    } else {
                        attachments[id] = Attachment(kind: .file, name: name, type: ending)
                    }
                    var s = style; s.attachment = id
                    line.insert(RichText("\u{FFFC}", style: s), at: line.length)
                }
                return
            case "table":
                endBlock()
                let rows = e.all("tr").map { tr in tr.elements.filter { $0.name.lowercased() == "td" || $0.name.lowercased() == "th" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) } }.filter { !$0.isEmpty }
                if !rows.isEmpty {
                    let width = rows.map(\.count).max() ?? 1
                    let id = UUID().uuidString
                    attachments[id] = Attachment(kind: .table, cells: rows.map { $0 + Array(repeating: "", count: width - $0.count) })
                    var s = RichText.Style(); s.attachment = id
                    line = RichText("\u{FFFC}", style: s)
                    breakLine()
                }
                return
            default: break
            }
            let blocks: [String: RichText.Paragraph.Kind] = ["h1": .title, "h2": .heading, "h3": .subheading, "h4": .subheading, "h5": .subheading, "h6": .subheading]
            if let kind = blocks[name] { endBlock(); paragraph.kind = kind; walk(e); endBlock(); style = saved; return }
            switch name {
            case "p", "div", "section", "article", "header", "footer", "dd", "dt", "figure", "figcaption", "center":
                endBlock()
                if let a = e["style"]?.lowercased(), a.contains("text-align") { paragraph.alignment = a.contains("center") ? .center : a.contains("right") ? .trailing : .leading }
                walk(e)
                endBlock()
            case "pre":
                endBlock(); inPre = true; paragraph.kind = .mono; walk(e); endBlock(); inPre = false
            case "tt", "code":
                walk(e)
            case "blockquote":
                endBlock()
                let isIndent = (e["style"] ?? "").contains("border:none")
                if isIndent { indent += 1 } else { quote += 1 }
                walk(e)
                endBlock()
                if isIndent { indent -= 1 } else { quote -= 1 }
            case "ul", "ol":
                endBlock()
                let classes = e["class"] ?? ""
                let kind: RichText.Paragraph.Kind = name == "ol" ? .number : classes.contains("checklist") ? .checklist : classes.contains("dashed") ? .dash : .bullet
                lists.append((kind, min(RichText.Paragraph.deepest, lists.count)))
                paragraph.kind = kind
                walk(e)
                endBlock()
                lists.removeLast()
                paragraph.kind = lists.last?.kind ?? .body
            case "li":
                endBlock()
                if let list = lists.last { paragraph.kind = list.kind }
                if (e["class"] ?? "").contains("checked") || e.first("input")?["checked"] != nil { paragraph.isChecked = true }
                walk(e)
                endBlock()
            case "hr": endBlock()
            default: walk(e)
            }
            style = saved
        }
        mutating func finish() -> NoteBody {
            endBlock()
            // Pages often end with empty lines.
            while let last = parts.last, last.length == 0, parts.count > 1 { parts.removeLast() }
            return NoteBody(text: RichText.joined(parts), attachments: attachments)
        }
        func dataURL(_ s: String) -> Data? {
            guard s.hasPrefix("data:"), let comma = s.firstIndex(of: ",") else { return nil }
            let head = s[..<comma], rest = String(s[s.index(after: comma)...])
            return head.hasSuffix(";base64") ? Data(base64Encoded: rest) : rest.removingPercentEncoding.map { Data($0.utf8) }
        }
    }

    // MARK: Markdown

    /// `files` gives the name under which each picture or file is written beside it.
    static func markdown(_ body: NoteBody, files: Source = { _, a in a.name.isEmpty ? nil : a.name }) -> String {
        let t = body.text, units = Array(t.string.utf16), ranges = t.paragraphRanges
        var lines: [String] = [], numbers = [Int](repeating: 0, count: RichText.Paragraph.deepest + 1), inCode = false
        func inline(_ r: Range<Int>) -> String {
            var s = ""
            for run in t.runs(in: r) {
                if let id = run.style.attachment, let a = body.attachments[id] {
                    switch a.kind {
                    case .picture: s += files(id, a).map { "![\(a.name)](\(link($0)))" } ?? ""
                    case .file: s += files(id, a).map { "[\(a.name)](\(link($0)))" } ?? ""
                    case .table: s += "\n" + table(a.cells ?? []) + "\n"
                    }
                    continue
                }
                var text = String(utf16CodeUnits: Array(units[run.range]), count: run.range.count)
                text = markdownEscape(text)
                let lead = String(text.prefix { $0 == " " }), trail = String(text.reversed().prefix { $0 == " " }), core = text.trimmingCharacters(in: .whitespaces)
                guard !core.isEmpty else { s += text; continue }
                var piece = core
                if run.style.isBold { piece = "**\(piece)**" }
                if run.style.isItalic { piece = "*\(piece)*" }
                if run.style.isStruck { piece = "~~\(piece)~~" }
                if run.style.isUnderlined { piece = "<u>\(piece)</u>" }
                if let l = run.style.link { piece = "[\(piece)](\(link(l)))" }
                s += lead + piece + trail
            }
            return s
        }
        for (i, r) in ranges.enumerated() {
            let p = t.paragraphs[i], pad = String(repeating: "    ", count: p.indent)
            if p.kind == .mono {
                if !inCode { lines.append("```"); inCode = true }
                lines.append(String(utf16CodeUnits: Array(units[r]), count: r.count))
                continue
            }
            if inCode { lines.append("```"); inCode = false }
            if p.kind == .number { numbers[p.indent] += 1; for d in (p.indent + 1)..<numbers.count { numbers[d] = 0 } } else if !p.kind.isList { numbers = numbers.map { _ in 0 } }
            var line: String
            switch p.kind {
            case .title: line = "# " + inline(r)
            case .heading: line = "## " + inline(r)
            case .subheading: line = "### " + inline(r)
            case .bullet: line = pad + "* " + inline(r)
            case .dash: line = pad + "- " + inline(r)
            case .number: line = pad + "\(numbers[p.indent]). " + inline(r)
            case .checklist: line = pad + (p.isChecked ? "- [x] " : "- [ ] ") + inline(r)
            default: line = (p.kind == .body && p.indent > 0 ? pad : "") + inline(r)
            }
            if p.isQuote { line = "> " + line }
            // Between paragraphs of text a blank line, as Markdown wants.
            let next = i + 1 < ranges.count ? t.paragraphs[i + 1] : nil
            lines.append(line)
            if let next, !(p.kind.isList && next.kind.isList), !(p.isQuote && next.isQuote), !r.isEmpty, !line.isEmpty { lines.append(p.isQuote ? ">" : "") }
        }
        if inCode { lines.append("```") }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }
    private static func link(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: ")", with: "%29") }
    private static func markdownEscape(_ s: String) -> String {
        var out = ""
        for c in s { if "\\*_`[]~".contains(c) { out.append("\\") }; out.append(c) }
        return out
    }
    private static func table(_ rows: [[String]]) -> String {
        guard let first = rows.first else { return "" }
        func row(_ r: [String]) -> String { "| " + r.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |" }
        return ([row(first), "|" + String(repeating: " --- |", count: first.count)] + rows.dropFirst().map(row)).joined(separator: "\n")
    }

    /// A note from Markdown. `file` reads what a picture or link points to, beside the file.
    static func read(markdown: String, file: (String) -> Data? = { _ in nil }) -> NoteBody {
        var parts: [RichText] = [], attachments: [String: Attachment] = [:]
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var i = 0, wasBlank = true
        func add(_ text: RichText, _ p: RichText.Paragraph) { var t = text; t.setParagraph(0, p); parts.append(t) }
        while i < lines.count {
            var line = lines[i]
            // Code between fences.
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { add(RichText(lines[i]), RichText.Paragraph(.mono)); i += 1 }
                i += 1; wasBlank = false
                continue
            }
            // A table: a row of cells, then one of dashes.
            if line.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].replacingOccurrences(of: " ", with: "").allSatisfy({ "|-:".contains($0) }), lines[i + 1].contains("-") {
                var rows: [[String]] = [cells(line)]
                i += 2
                while i < lines.count, lines[i].hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                let width = rows.map(\.count).max() ?? 1, id = UUID().uuidString
                attachments[id] = Attachment(kind: .table, cells: rows.map { $0 + Array(repeating: "", count: width - $0.count) })
                var s = RichText.Style(); s.attachment = id
                add(RichText("\u{FFFC}", style: s), RichText.Paragraph())
                continue
            }
            i += 1
            if line.trimmingCharacters(in: .whitespaces).isEmpty { wasBlank = true; continue }
            var p = RichText.Paragraph()
            if line.hasPrefix(">") { p.isQuote = true; line = String(line.dropFirst()); if line.hasPrefix(" ") { line.removeFirst() }; if line.isEmpty { wasBlank = true; continue } }
            let spaces = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            var rest = String(line.drop { $0 == " " || $0 == "\t" })
            // Two or four spaces a step, as written either way.
            p.indent = min(RichText.Paragraph.deepest, spaces >= 4 ? spaces / 4 : spaces / 2)
            func take(_ prefix: String) -> Bool { if rest.hasPrefix(prefix) { rest.removeFirst(prefix.count); return true }; return false }
            // A line across is no text.
            if rest.count >= 3, Set(rest.filter { $0 != " " }).count == 1, rest.allSatisfy({ "-*_ ".contains($0) }) { wasBlank = true; continue }
            if take("### ") || take("#### ") || take("##### ") || take("###### ") { p.kind = .subheading; p.indent = 0 }
            else if take("## ") { p.kind = .heading; p.indent = 0 }
            else if take("# ") { p.kind = .title; p.indent = 0 }
            else if take("- [ ] ") || take("* [ ] ") { p.kind = .checklist }
            else if take("- [x] ") || take("- [X] ") || take("* [x] ") { p.kind = .checklist; p.isChecked = true }
            else if take("- ") { p.kind = .dash }
            else if take("* ") || take("+ ") { p.kind = .bullet }
            else if let dot = rest.firstIndex(where: { $0 == "." || $0 == ")" }), dot > rest.startIndex, rest[..<dot].allSatisfy(\.isNumber), rest[rest.index(after: dot)...].hasPrefix(" ") {
                p.kind = .number; rest = String(rest[rest.index(dot, offsetBy: 2)...])
            }
            // Lines of one paragraph that follow each other join, as Markdown has it.
            if p.kind == .body, !wasBlank, let last = parts.last, last.paragraphs[0].kind == .body, last.paragraphs[0].isQuote == p.isQuote, last.paragraphs[0].indent == 0 {
                var joined = last
                joined.insert(RichText(" "), at: joined.length)
                joined.insert(inline(rest, &attachments, file), at: joined.length)
                parts[parts.count - 1] = joined
                continue
            }
            add(inline(rest, &attachments, file), p)
            wasBlank = false
        }
        return NoteBody(text: parts.isEmpty ? RichText() : RichText.joined(parts), attachments: attachments)
    }
    private static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.replacingOccurrences(of: "\\|", with: "\u{1}").split(separator: "|", omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
    /// Bold, italic, struck out, links and pictures within a line.
    static func inline(_ s: String, _ attachments: inout [String: Attachment], _ file: (String) -> Data?) -> RichText {
        var out = RichText(), style = RichText.Style(), plain = ""
        let chars = Array(s)
        var i = 0
        func flush() { if !plain.isEmpty { out.insert(RichText(plain, style: style), at: out.length); plain = "" } }
        func closing(_ marker: String, from k: Int) -> Int? {
            let m = Array(marker)
            var j = k
            while j + m.count <= chars.count { if Array(chars[j..<j + m.count]) == m { return j }; if chars[j] == "\\" { j += 1 }; j += 1 }
            return nil
        }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count { plain.append(chars[i + 1]); i += 2; continue }
            // Pictures and links.
            if (c == "!" && i + 1 < chars.count && chars[i + 1] == "[") || c == "[" {
                let isPicture = c == "!", start = isPicture ? i + 2 : i + 1
                if let close = closing("](", from: start), let end = closing(")", from: close + 2) {
                    let label = String(chars[start..<close]), target = String(chars[(close + 2)..<end]).removingPercentEncoding ?? String(chars[(close + 2)..<end])
                    flush()
                    if isPicture, let data = file(target) {
                        let id = Library.shared.keep(data), size = Image(data: data, fitting: 4096, 4096).map { (Double($0.width), Double($0.height)) }
                        attachments[id] = Attachment(kind: .picture, name: label.isEmpty ? (target as NSString).lastPathComponent : label, type: "image", width: size?.0, height: size?.1)
                        var st = RichText.Style(); st.attachment = id
                        out.insert(RichText("\u{FFFC}", style: st), at: out.length)
                    } else if !isPicture, !target.contains("://"), !target.hasPrefix("mailto:"), let data = file(target) {
                        let id = Library.shared.keep(data)
                        attachments[id] = Attachment(kind: .file, name: (target as NSString).lastPathComponent, type: "")
                        var st = RichText.Style(); st.attachment = id
                        out.insert(RichText("\u{FFFC}", style: st), at: out.length)
                    } else {
                        let base = style
                        out.insert(inline(label, &attachments, file).restyled { s in
                            (s.isBold, s.isItalic, s.isStruck) = (s.isBold || base.isBold, s.isItalic || base.isItalic, s.isStruck || base.isStruck)
                            s.link = target
                        }, at: out.length)
                    }
                    i = end + 1
                    continue
                }
            }
            // Emphasis, by pairs of markers; one that opens or closes nothing stays as written.
            var handled = false
            for (marker, key) in [("**", \RichText.Style.isBold), ("__", \RichText.Style.isBold), ("~~", \RichText.Style.isStruck), ("*", \RichText.Style.isItalic), ("_", \RichText.Style.isItalic)] as [(String, WritableKeyPath<RichText.Style, Bool>)] {
                let m = Array(marker)
                guard i + m.count <= chars.count, Array(chars[i..<i + m.count]) == m else { continue }
                if style[keyPath: key] { flush(); style[keyPath: key] = false; i += m.count; handled = true; break }
                // An underscore inside a word is just that.
                if marker.hasPrefix("_"), i > 0, chars[i - 1].isLetter || chars[i - 1].isNumber { break }
                if i + m.count < chars.count, !chars[i + m.count].isWhitespace, closing(marker, from: i + m.count + 1) != nil {
                    flush(); style[keyPath: key] = true; i += m.count; handled = true
                }
                break
            }
            if !handled { plain.append(c); i += 1 }
        }
        flush()
        // <u> is how underlining is written.
        return out.replacingTag("u")
    }

    // MARK: Plain text

    static func plain(_ body: NoteBody) -> String {
        let t = body.text, units = Array(t.string.utf16)
        var numbers = [Int](repeating: 0, count: RichText.Paragraph.deepest + 1)
        return t.paragraphRanges.enumerated().map { i, r in
            let p = t.paragraphs[i], pad = String(repeating: "\t", count: p.indent)
            var text = ""
            for run in t.runs(in: r) {
                if let id = run.style.attachment, let a = body.attachments[id] {
                    text += a.kind == .table ? "\n" + (a.cells ?? []).map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n" : "[\(a.name)]"
                } else { text += String(utf16CodeUnits: Array(units[run.range]), count: run.range.count) }
            }
            if p.kind == .number { numbers[p.indent] += 1 } else if !p.kind.isList { numbers = numbers.map { _ in 0 } }
            switch p.kind {
            case .bullet: return pad + "• " + text
            case .dash: return pad + "– " + text
            case .number: return pad + "\(numbers[p.indent]). " + text
            case .checklist: return pad + (p.isChecked ? "☑ " : "☐ ") + text
            default: return (p.isQuote ? "> " : "") + text
            }
        }.joined(separator: "\n")
    }
    /// A note from text: its first line is the title.
    static func read(plain: String) -> NoteBody {
        var t = RichText(plain.replacingOccurrences(of: "\u{FFFC}", with: ""))
        if t.length > 0 { t.setParagraphs(0...0) { $0.kind = .title } }
        return NoteBody(text: t)
    }
}

extension RichText.Highlight {
    /// As on a light page.
    var lightColor: Color {
        switch self { case .purple: Color(hex: 0x8E44D6); case .pink: Color(hex: 0xD6336C); case .orange: Color(hex: 0xC2570C); case .mint: Color(hex: 0x0B8A6A); case .blue: Color(hex: 0x1F6FD6) }
    }
}

extension RichText {
    /// The same, with every style changed.
    func restyled(_ change: (inout Style) -> Void) -> RichText { var t = self; t.setStyle(0..<length, change); return t }
    /// Underlining written as <u>…</u> in Markdown.
    func replacingTag(_ tag: String) -> RichText {
        var t = self
        while let open = t.string.range(of: "<\(tag)>"), let close = t.string.range(of: "</\(tag)>", range: open.upperBound..<t.string.endIndex) {
            let a = open.lowerBound.utf16Offset(in: t.string), b = open.upperBound.utf16Offset(in: t.string), c = close.lowerBound.utf16Offset(in: t.string), d = close.upperBound.utf16Offset(in: t.string)
            t.setStyle(b..<c) { $0.isUnderlined = true }
            t.replace(c..<d, with: RichText())
            t.replace(a..<b, with: RichText())
        }
        return t
    }
}
