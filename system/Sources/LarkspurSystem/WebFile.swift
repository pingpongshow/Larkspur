import Foundation
@_spi(Shell) import LarkspurKit

/// Gets a small file from the internet, and waits for it: not for the main thread.
public enum WebFile {
    /// A program of its own talks to the internet. `instead` names a variable with
    /// which tests put a server of their own in place of the real one.
    public static func load(_ address: String, instead: String = "LARKSPUR_WEATHER") -> Data? {
        guard let program = Launcher.find("curl") else { return nil }
        let process = Process(), output = Pipe(), pretended = ProcessInfo.processInfo.environment[instead].flatMap { $0.isEmpty ? nil : $0 }
        let address = pretended.map { $0 + "/" + address.dropFirst(8) } ?? address
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["-q", "-sS", "--fail", "--proto", pretended == nil ? "=https" : "=http", "--max-time", "20", "--max-filesize", "2000000", "--compressed", "-A", "Larkspur", "--", address]
        (process.standardOutput, process.standardError, process.standardInput) = (output, FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 && !data.isEmpty ? data : nil
    }
}
