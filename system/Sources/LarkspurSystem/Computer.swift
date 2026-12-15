import Foundation
@_spi(Shell) import LarkspurKit

/// What this computer is made of.
public struct Computer {
    public private(set) var system = "", parts: [(String, String)] = []

    public init() {
        func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
        func value(_ text: String, _ key: String, _ separator: Character) -> String? {
            for line in text.split(separator: "\n") where line.hasPrefix(key) {
                guard let at = line.firstIndex(of: separator), line[..<at].trimmingCharacters(in: .whitespaces) == key else { continue }
                return line[line.index(after: at)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"\t"))
            }
            return nil
        }
        system = value(read("/etc/os-release"), "PRETTY_NAME", "=").map { tr("Based on \($0)") } ?? ""
        let vendor = read("/sys/class/dmi/id/sys_vendor").trimmingCharacters(in: .whitespacesAndNewlines)
        let product = read("/sys/class/dmi/id/product_name").trimmingCharacters(in: .whitespacesAndNewlines)
        if !product.isEmpty { parts.append((tr("Model"), product.hasPrefix(vendor) ? product : "\(vendor) \(product)")) }
        let cores = ProcessInfo.processInfo.processorCount
        let processor = value(read("/proc/cpuinfo"), "model name", ":")
        parts.append((tr("Processor"), processor ?? tr("\(cores) cores", one: "\(cores) core", count: cores)))
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / Double(1 << 30)
        // The kernel keeps some for itself; memory is sold in even numbers.
        let gigabytes = Int((memory / 2).rounded(.up)) * 2
        parts.append((tr("Memory"), tr("\(gigabytes) GB")))
        parts.append((tr("Graphics"), Application.shared.rendererName))
        if let disk = try? FileManager.default.attributesOfFileSystem(forPath: "/"), let size = (disk[.systemSize] as? NSNumber)?.doubleValue,
           let free = (disk[.systemFreeSize] as? NSNumber)?.doubleValue {
            let (left, all) = (Int(free / 1e9), Int(size / 1e9))
            parts.append((tr("Storage"), tr("\(left) GB free of \(all) GB")))
        }
    }
}

extension Symbol {
    /// The flower that gives the system its name.
    public static let larkspur = Symbol(path: "M10 10.2 C7.4 8.6 7.2 4.6 10 2.4 C12.8 4.6 12.6 8.6 10 10.2 Z "
        + "M10 10.2 C11 7.4 14.7 5.9 17.5 7.6 C16.3 11 12.7 12.2 10 10.2 Z M10 10.2 C13 10.3 15.5 13.3 14.6 16.6 C11.1 16.4 9.1 13.2 10 10.2 Z "
        + "M10 10.2 C10.9 13.2 8.9 16.4 5.4 16.6 C4.5 13.3 7 10.3 10 10.2 Z M10 10.2 C7.3 12.2 3.7 11 2.5 7.6 C5.3 5.9 9 7.4 10 10.2 Z")
}
