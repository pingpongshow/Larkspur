// For development: page-picture FILE.html OUT.png [WIDTH] [HEIGHT] draws the top of a page.
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurPages

let a = CommandLine.arguments
guard a.count > 2, let data = FileManager.default.contents(atPath: a[1]) else { fatalError("page-picture FILE.html OUT.png [WIDTH] [HEIGHT]") }
var options = Page.Options()
options.width = a.count > 3 ? Double(a[3])! : 700
let start = Date(), page = Page(html: Charset.decode(data), options: options)
let took = Date().timeIntervalSince(start), h = min(page.height, a.count > 4 ? Double(a[4])! : 1200)
print("\(Int(page.width)) x \(Int(page.height)), \(page.length) characters, \(Int(took * 1000)) ms, \(page.pages(height: 700).count) pages")
let w = Int(max(page.width, options.width)), size = (w * 2, Int(h) * 2)
if let image = Image(width: size.0, height: size.1, scale: 2, { c in c.fill(Rect(0, 0, 1e5, 1e5), Color(1, 1, 1)); page.draw(c, in: Rect(0, 0, 1e5, h)) }) { _ = image.save(to: a[2]) }
