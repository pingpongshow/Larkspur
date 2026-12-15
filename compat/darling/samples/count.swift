import Foundation
// Counts words in standard input, the way `wc -w` would, with Foundation.
let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
let words = text.split(whereSeparator: { $0.isWhitespace })
let counts = Dictionary(grouping: words.map { $0.lowercased() }, by: { $0 }).mapValues(\.count)
for (w, n) in counts.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(3) { print(n, w) }
print("total", words.count, ProcessInfo.processInfo.operatingSystemVersionString)
