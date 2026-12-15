import Foundation
import LarkspurLanguage
import InstallWork

// The part of the installer with the administrator's rights. It reads one order
// from its input, as JSON, and tells how it goes in lines of JSON.
//   larkspur-install --disks    only lists the disks, with what is on them
//   larkspur-install --repair   reads a RepairRequest, for a Larkspur that is on a disk already
//   larkspur-install --list     the same for the window, as JSON
signal(SIGPIPE, SIG_IGN)
// The app that shows what this says translates it (Trouble.translated).
Language.use("en")
setvbuf(stdout, nil, _IOLBF, 0)
if CommandLine.arguments.dropFirst().first == "--disks" {
    for disk in try Disk.all() {
        print("\(disk.path)\t\(disk.size)\t\(disk.title)\t\(disk.systems.joined(separator: ", "))\t\(disk.trouble ?? "can be used")")
        print("\tfingerprint: \(disk.fingerprint)")
    }
    exit(0)
}
let encoder = JSONEncoder()
if CommandLine.arguments.dropFirst().first == "--list" {
    print(String(decoding: try encoder.encode(try Disk.all()), as: UTF8.self))
    exit(0)
}
if CommandLine.arguments.dropFirst().first == "--repair" {
    guard let request = try? JSONDecoder().decode(RepairRequest.self, from: FileHandle.standardInput.readDataToEndOfFile()) else { exit(2) }
    let state = Repair().answer(request)
    print(String(decoding: try encoder.encode(state), as: UTF8.self))
    exit(state.trouble == nil ? 0 : 1)
}
func tell(_ news: News) { if let line = try? encoder.encode(news) { print(String(decoding: line, as: UTF8.self)) } }
guard let order = try? JSONDecoder().decode(Order.self, from: FileHandle.standardInput.readDataToEndOfFile()) else {
    tell(News(trouble: tr("The order could not be read.")))
    exit(2)
}
var hasFailed = false
Work(order) { news in if news.trouble != nil { hasFailed = true }; tell(news) }.run()
exit(hasFailed ? 1 : 0)
