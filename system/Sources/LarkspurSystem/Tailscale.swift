import Foundation
@_spi(Shell) import LarkspurKit

/// Tailscale, which joins this computer to the user's own private network of their devices, the
/// tailnet. Larkspur comes with it, off. Settings turns it on, which asks for an administrator once;
/// from then on whoever turned it on signs in, connects and chooses without a password. Both
/// Settings and the menu bar use this, through Tailscale's own `tailscale` command.
public final class Tailscale {
    public static let shared = Tailscale()

    public struct Device: Equatable, Sendable {
        /// Tailscale's own name for it, which does not change when it is renamed.
        public var id = ""
        public var name = ""
        /// Its full name in the tailnet, such as laptop.tail1234.ts.net.
        public var dnsName = ""
        /// Its IPv4 address first.
        public var addresses: [String] = []
        public var system = ""
        public var isOnline = false
        /// It lets others send all their traffic through it.
        public var offersExitNode = false
        /// Networks it lets others reach, such as a home network.
        public var routes: [String] = []
        public var address: String { addresses.first ?? "" }
        public init() {}
    }

    public enum State: Equatable, Sendable {
        /// Turned off in Settings, or not part of this system.
        case off
        /// Turned on, but its service does not answer yet.
        case starting
        /// Nobody is signed in.
        case signedOut
        /// Signed in; the tailnet's administrator still has to approve this computer.
        case waitingForApproval
        case disconnected
        case connecting
        case connected
    }

    private var now = Reading()
    public var state: State { now.state }
    /// This computer, as the tailnet knows it.
    public var me: Device? { now.me }
    /// The others, the ones online first.
    public var devices: [Device] { now.devices }
    /// Who is signed in, such as their e-mail address.
    public var account: String { now.account }
    public var tailnet: String { now.tailnet }
    /// Networks that devices of the tailnet offer are reached through them.
    public var usesSubnets: Bool { now.usesSubnets }
    /// The device that all traffic goes through, if any.
    public var exitNode: Device? { now.exitNode }
    /// With an exit node, the network the computer is on is still reached directly.
    public var allowsLocalNetwork: Bool { now.allowsLocalNetwork }
    /// Signing in has begun, and waits for the browser.
    public private(set) var isSigningIn = false

    /// The state in a few words, as the menu bar says it.
    public var summary: String {
        switch state {
        case .off: tr("Off")
        case .starting: tr("Starting…")
        case .signedOut: tr("Not signed in")
        case .waitingForApproval: tr("Waiting for approval")
        case .disconnected: tr("Not connected")
        case .connecting: tr("Connecting…")
        case .connected: tr("Connected")
        }
    }

    /// Those who show it all the time, such as the menu bar, and those who show it in full while open.
    private let observers = Observers(), closely = Observers()
    private var timer: EventLoop.Timer?, ticks = 0, isReading = false, readAgain = false, isReadingSoon = false, wasOn = false
    private var watcher: Process?
    private var signIn: Process?

    private init() {}

    private static var program: String { ProcessInfo.processInfo.environment["LARKSPUR_TAILSCALE"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin/tailscale" }
    /// This system has Tailscale.
    public var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: Self.program) }
    /// Its service starts with the computer.
    public var isTurnedOn: Bool {
        let file = ProcessInfo.processInfo.environment["LARKSPUR_TAILSCALE_SERVICE"].flatMap { $0.isEmpty ? nil : $0 } ?? "/etc/systemd/system/multi-user.target.wants/tailscaled.service"
        return isInstalled && FileManager.default.fileExists(atPath: file)
    }

    /// While anybody observes, what Tailscale says is read again whenever it tells of a change,
    /// and every few seconds for those who follow `closely`, such as an open panel.
    public func observe(closely: Bool = true, _ change: @escaping () -> Void) -> Observation {
        let observation = (closely ? self.closely : observers).add(change)
        read()
        if timer == nil {
            wasOn = isTurnedOn
            timer = Application.shared.loop.schedule(after: 3, every: 3) { [weak self] in self?.tick() }
        }
        follow()
        return observation
    }
    private func tick() {
        ticks += 1
        guard !observers.isEmpty || !closely.isEmpty else {
            timer?.cancel(); timer = nil
            watcher?.terminate()
            return
        }
        // Settings may have turned it on or off.
        let isOn = isTurnedOn
        if isOn != wasOn { wasOn = isOn; read(); follow() }
        else if !closely.isEmpty || (watcher == nil && ticks % 10 == 0) { read() }
        if ticks % 10 == 0 { follow() }
    }
    /// Listens to what Tailscale tells of its changes, while it is on.
    private func follow() {
        guard watcher == nil, isTurnedOn else { return }
        let process = Process(), output = Pipe(), loop = Application.shared.loop
        process.executableURL = URL(fileURLWithPath: Self.program)
        process.arguments = ["debug", "watch-ipn"]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, FileHandle.nullDevice)
        loop.acceptPosts()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil; return }
            loop.post { self?.readSoon() }
        }
        process.terminationHandler = { [weak self] _ in loop.post { self?.watcher = nil } }
        do { try process.run(); watcher = process } catch {}
    }
    /// Several changes come at once.
    private func readSoon() {
        guard !isReadingSoon else { return }
        isReadingSoon = true
        _ = Application.shared.loop.schedule(after: 0.25) { [weak self] in self?.isReadingSoon = false; self?.read() }
    }
    private func tell() { observers.tell(); closely.tell() }

    /// Reads what Tailscale says now, and tells the observers if anything changed.
    public func read() {
        guard !isReading else { readAgain = true; return }
        guard isTurnedOn else { return apply(Reading()) }
        isReading = true
        Application.shared.loop.inBackground({ Reading.now() }, then: { [weak self] reading in
            guard let self else { return }
            isReading = false
            apply(reading)
            if readAgain { readAgain = false; read() }
        })
    }

    private func apply(_ reading: Reading) {
        var new = reading
        if !isTurnedOn { new = Reading() }
        guard new != now else { return }
        now = new
        tell()
    }

    // MARK: - What can be done

    /// Turns its service on for the one who asks, or off. An administrator is asked first.
    /// `done` gets what went wrong, or "" if they changed their mind.
    public func turn(on: Bool, _ done: @escaping (String?) -> Void) {
        let helper = ProcessInfo.processInfo.environment["LARKSPUR_TAILSCALE_HELPER"].flatMap { $0.isEmpty ? nil : $0 }
        let command = helper.map { [$0] } ?? ["/usr/bin/pkexec", "/usr/lib/larkspur/bin/larkspur-tailscale"]
        Application.shared.loop.inBackground({ () -> String? in
            let (status, text) = Self.run(command + [on ? "on" : "off"], timeout: 120)
            switch status {
            case 0: return nil
            case 126 where helper == nil: return "" // The password was not given.
            default: return text.isEmpty ? tr("The system refused.") : text
            }
        }, then: { [weak self] problem in
            if !on { self?.stopSigningIn(); self?.watcher?.terminate() }
            self?.wasOn = self?.isTurnedOn ?? false
            self?.read()
            self?.follow()
            done(problem)
        })
    }

    /// Opens Tailscale's page to sign in, in the browser, and connects once that is done.
    /// `done` gets what went wrong, or nil.
    public func signIn(open: @escaping (String) -> Void, _ done: @escaping (String?) -> Void) {
        guard signIn == nil else { return }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: Self.program)
        process.arguments = ["up"]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, output)
        let printed = Printed(), loop = Application.shared.loop
        loop.acceptPosts()
        output.fileHandleForReading.readabilityHandler = { handle in
            if let address = printed.add(String(decoding: handle.availableData, as: UTF8.self)) { loop.post { open(address) } }
        }
        process.terminationHandler = { [weak self] ended in
            output.fileHandleForReading.readabilityHandler = nil
            let status = ended.terminationStatus, wasStopped = ended.terminationReason == .uncaughtSignal, all = printed.all
            loop.post { [weak self] in
                guard let self else { return }
                self.signIn = nil
                self.isSigningIn = false
                self.read()
                self.tell()
                done(status == 0 || wasStopped ? nil : Self.problem(all))
            }
        }
        do { try process.run() } catch { return done(tr("Tailscale cannot be started.")) }
        signIn = process
        isSigningIn = true
        tell()
    }
    /// Gives up waiting for the browser.
    public func stopSigningIn() {
        signIn?.terminate()
    }
    public func signOut(_ done: @escaping (String?) -> Void) { command(["logout"], done) }
    public func connect(_ done: @escaping (String?) -> Void) { command(["up"], done) }
    public func disconnect(_ done: @escaping (String?) -> Void) { command(["down"], done) }
    public func setUsesSubnets(_ on: Bool, _ done: @escaping (String?) -> Void) { command(["set", "--accept-routes=\(on)"], done) }
    /// All traffic goes through this device, or directly again for nil.
    public func setExitNode(_ device: Device?, _ done: @escaping (String?) -> Void) {
        if let device, !device.isOnline { return done(tr("\(device.name) is offline. Choose a device that is online as the exit node.")) }
        command(["set", "--exit-node=\(device?.address ?? "")"], done)
    }
    public func setAllowsLocalNetwork(_ on: Bool, _ done: @escaping (String?) -> Void) { command(["set", "--exit-node-allow-lan-access=\(on)"], done) }

    private func command(_ arguments: [String], _ done: @escaping (String?) -> Void) {
        Application.shared.loop.inBackground({ () -> String? in
            let (status, text) = Self.run([Self.program] + arguments, timeout: 30)
            return status == 0 ? nil : Self.problem(text)
        }, then: { [weak self] problem in
            self?.read()
            done(problem)
        })
    }

    // MARK: - Reading

    /// What Tailscale said at one moment.
    private struct Reading: Equatable {
        var state = State.off, me: Device?, devices: [Device] = [], account = "", tailnet = ""
        var usesSubnets = false, exitNode: Device?, allowsLocalNetwork = false

        static func now() -> Reading {
            var r = Reading()
            let (status, text) = Tailscale.run([Tailscale.program, "status", "--json"], timeout: 10)
            guard let data = text.data(using: .utf8), let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                // It has just been turned on, or its service has stopped.
                r.state = status == 127 ? .off : .starting
                return r
            }
            r.state = switch all["BackendState"] as? String ?? "" {
            case "Running": .connected
            case "Starting": .connecting
            case "Stopped": .disconnected
            case "NeedsMachineAuth": .waitingForApproval
            default: .signedOut
            }
            r.me = (all["Self"] as? [String: Any]).map(device)
            let peers = (all["Peer"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
            r.devices = peers.map(device).sorted { ($0.isOnline ? 0 : 1, $0.name.lowercased()) < ($1.isOnline ? 0 : 1, $1.name.lowercased()) }
            r.exitNode = peers.first { $0["ExitNode"] as? Bool == true }.map(device)
            if let id = (all["Self"] as? [String: Any])?["UserID"] as? NSNumber, let users = all["User"] as? [String: Any],
               let user = users[id.stringValue] as? [String: Any] {
                r.account = user["LoginName"] as? String ?? ""
            }
            r.tailnet = (all["CurrentTailnet"] as? [String: Any])?["Name"] as? String ?? ""
            let (_, prefsText) = Tailscale.run([Tailscale.program, "debug", "prefs"], timeout: 10)
            if let data = prefsText.data(using: .utf8), let prefs = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                r.usesSubnets = prefs["RouteAll"] as? Bool ?? false
                r.allowsLocalNetwork = prefs["ExitNodeAllowLANAccess"] as? Bool ?? false
            }
            return r
        }

        private static func device(_ d: [String: Any]) -> Device {
            var device = Device()
            device.id = d["ID"] as? String ?? ""
            device.name = d["HostName"] as? String ?? ""
            device.dnsName = (d["DNSName"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
            // The short name of the tailnet is what people know a device by; its host name may differ.
            if let short = device.dnsName.split(separator: ".").first, !short.isEmpty { device.name = String(short) }
            let addresses = d["TailscaleIPs"] as? [String] ?? []
            device.addresses = addresses.filter { !$0.contains(":") } + addresses.filter { $0.contains(":") }
            device.system = d["OS"] as? String ?? ""
            device.isOnline = d["Online"] as? Bool ?? false
            device.offersExitNode = d["ExitNodeOption"] as? Bool ?? false
            device.routes = (d["PrimaryRoutes"] as? [String] ?? []).filter { $0 != "0.0.0.0/0" && $0 != "::/0" }
            return device
        }
    }

    /// What a program prints while it runs, from the thread that reads it; the first web address
    /// in it is given once.
    private final class Printed: @unchecked Sendable {
        private let lock = NSLock()
        private var text = "", gave = false
        var all: String { lock.withLock { text } }
        func add(_ chunk: String) -> String? {
            lock.withLock {
                text += chunk
                guard !gave, let address = Tailscale.address(in: text) else { return nil }
                gave = true
                return address
            }
        }
    }

    /// The first web address in what Tailscale printed.
    static func address(in text: String) -> String? {
        guard let range = text.range(of: #"https://[^\s"]+"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }
    /// What went wrong, in Tailscale's own words, without its advice on commands to type.
    static func problem(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("tailscale ") }
        var first = lines.first ?? ""
        if first.isEmpty { return tr("Tailscale refused.") }
        if first.hasPrefix("error: ") { first.removeFirst(7) }
        // Its words start small and end without a stop.
        first = first.prefix(1).uppercased() + first.dropFirst()
        if let last = first.last, !".!?".contains(last) { first += "." }
        return first
    }

    /// Runs a program and gives its status and what it printed.
    private static func run(_ command: [String], timeout: Double) -> (Int32, String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, output, output)
        do { try process.run() } catch { return (127, "") }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
