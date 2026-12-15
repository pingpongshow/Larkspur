import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class WiFiPage: Page {
    private let network = Network.shared
    private lazy var toggle = Switch { [unowned self] in network.setWiFi(on: $0) }
    private lazy var toggleRow = Row("Wi-Fi", icon: Mark(.wiFi, isOn: true), toggle)
    private var known: Card!, others: Card!, knownTitle: Heading!, shown: String?
    private let status = Row(""), otherRow = LinkRow("Other Network…") {}
    private var joining: String?

    override func build() {
        add(nil, [toggleRow])
        knownTitle = Heading("Known Networks")
        add(knownTitle)
        known = add(nil, [])
        others = add("Other Networks", [])
        watch(network.observe { [unowned self] in refresh() })
        network.scan()
        every(12) { [unowned self] in network.scan() }
    }
    override func refresh() {
        toggle.isOn = network.isWiFiOn
        toggle.isEnabled = !network.isWiFiBlocked
        toggleRow.setNote(network.isWiFiBlocked ? "A switch at this computer turns it off." : network.needsSignIn && network.wiFiState == .connected ? "This network wants you to sign in. Open any page in a web browser." : "")
        let all = network.isWiFiOn ? network.wiFis : []
        // How strong they are varies all the time; what is drawn has four steps.
        let now = all.map { "\($0.name)|\(WiFiGlyph.bars($0.strength))|\($0.isKnown)|\($0.isCurrent)|\($0.security)" }.joined(separator: "\n") + "\(network.isWiFiOn) \(network.wiFiState) \(joining ?? "")"
        guard now != shown else { return }
        shown = now
        let (mine, rest) = (all.filter { $0.isKnown || $0.isCurrent }, all.filter { !$0.isKnown && !$0.isCurrent })
        known.show(mine.map(row))
        known.isHidden = mine.isEmpty
        knownTitle.isHidden = mine.isEmpty
        status.title = network.isWiFiOn ? "Looking for networks…" : "Wi-Fi is off"
        let other = LinkRow("Other Network…") { [unowned self] in askForName() }
        others.show((rest.isEmpty ? [status] : rest.map(row)) + (network.isWiFiOn ? [other] : []))
    }
    private func row(_ wiFi: Network.WiFi) -> View {
        let isBusy = joining == wiFi.name || wiFi.isCurrent && network.wiFiState == .connecting, isOn = wiFi.isCurrent && !isBusy
        let mark = Mark { canvas, r, theme in
            canvas.fill(r, radius: r.width / 2, isOn ? theme.accent : theme.text.opacity(0.09))
            WiFiGlyph.draw(canvas, r, strength: wiFi.strength, isOn ? theme.onAccent : theme.text)
        }
        var controls: [View] = []
        if wiFi.security != .open { controls.append(Lock()) }
        if isBusy || isOn { controls.append(Label(isBusy ? "Connecting…" : "Connected", font: Font(size: 13), isSecondary: true)) }
        else {
            let button = Button("Join") { [unowned self] in join(wiFi) }
            button.accessibilityLabel = "Join \(wiFi.name)"
            controls.append(button)
        }
        if wiFi.isKnown {
            controls.append(MoreButton("Options for \(wiFi.name)") { [unowned self] in
                Menu((wiFi.isCurrent ? [MenuItem("Disconnect") { [unowned self] in network.leave() }] : []) + [MenuItem("Forget This Network…") { [unowned self] in forget(wiFi) }])
            })
        }
        return Row(wiFi.name, icon: mark, controls)
    }
    private final class Lock: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(16, 20) }
        override func draw(_ canvas: Canvas) { canvas.draw(.lock, in: bounds, size: 14, weight: 1.3, theme.secondaryText) }
        override var accessibility: Accessibility? { Accessibility(.image, label: "Needs a password") }
    }

    private func forget(_ wiFi: Network.WiFi) {
        Alert("Forget “\(wiFi.name)”?", message: "This computer will not join it by itself any more, and the password is removed.")
            .button("Forget") { [unowned self] in network.forget(wiFi) }
            .button("Cancel", role: .cancel).show(on: owner.window)
    }
    private func join(_ wiFi: Network.WiFi) {
        if wiFi.security == .enterprise, !wiFi.isKnown { signIn(wiFi, "") } else if wiFi.isKnown || wiFi.security == .open { attempt(wiFi, nil) } else { ask(wiFi, "") }
    }
    private func ask(_ wiFi: Network.WiFi, _ problem: String) {
        let field = TextField(placeholder: "Password", isSecure: true)
        field.accessibilityLabel = "Password"
        let alert = Alert("Enter the password for “\(wiFi.name)”.", message: problem)
        alert.extra = field
        alert.button("Join") { [unowned self] in if (8...64).contains(field.text.utf8.count) { attempt(wiFi, field.text) } else { ask(wiFi, "A password has at least 8 characters.") } }
        alert.button("Cancel", role: .cancel)
        alert.show(on: owner.window).focus(field)
    }
    private func signIn(_ wiFi: Network.WiFi, _ problem: String) {
        EnterpriseSheet.show(wiFi, problem: problem, on: owner.window) { [weak self] signIn in
            guard let self else { return }
            joining = wiFi.name
            refresh()
            network.join(wiFi, signIn: signIn) { [weak self] failure in self?.joined(wiFi, failure, isEnterprise: true) }
        }
    }
    private func joined(_ wiFi: Network.WiFi, _ failure: Network.Failure?, isEnterprise: Bool = false) {
        joining = nil
        refresh()
        switch failure {
        case nil: break
        case .password: if isEnterprise { signIn(wiFi, "The name or the password is not right, or the network did not accept the certificate.") } else { ask(wiFi, "The password is not right.") }
        case .other(let text): Alert("“\(wiFi.name)” cannot be joined.", message: text, style: .warning).show(on: owner.window)
        }
    }
    private func attempt(_ wiFi: Network.WiFi, _ password: String?) {
        joining = wiFi.name
        refresh()
        network.join(wiFi, password: password) { [weak self] failure in self?.joined(wiFi, failure) }
    }
    private func askForName() {
        let name = TextField(placeholder: "Name"), password = TextField(placeholder: "Password, if it has one", isSecure: true)
        (name.accessibilityLabel, password.accessibilityLabel) = ("Name", "Password")
        let alert = Alert("Join a network that does not show its name.")
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, password])
        alert.button("Join") { [unowned self] in
            guard !name.text.isEmpty else { return }
            let title = name.text
            network.joinHidden(title, password: password.text.isEmpty ? nil : password.text) { [weak self] failure in
                guard let self, let failure else { return }
                let text = if case .other(let text) = failure { text } else { "The password is not right." }
                Alert("“\(title)” cannot be joined.", message: text, style: .warning).show(on: owner.window)
            }
        }
        alert.button("Cancel", role: .cancel)
        alert.show(on: owner.window).focus(name)
    }
}

final class NetworkPage: Page {
    private let network = Network.shared, firewall = Firewall.shared
    private var firewallCard: Card!, isChanging = false
    private lazy var fireOn = Switch { [unowned self] on in changeFirewall { $0.isOn = on } }
    private lazy var blockAll = Switch { [unowned self] on in changeFirewall { $0.blocksAll = on } }
    private lazy var stealth = Switch { [unowned self] on in changeFirewall { $0.isStealthy = on } }
    private lazy var remoteLogin = Switch { [unowned self] on in changeFirewall { $0.allowsRemoteLogin = on } }
    private lazy var blockAllRow = Row("Block all incoming connections", note: "Not even printers and other computers can find this one.", blockAll)
    private lazy var stealthRow = Row("Stealth mode", note: "It does not answer pings, nor tell that nothing is there.", stealth)
    private lazy var remoteRow = Row("Allow remote login (SSH)", note: "Only where remote login is turned on.", remoteLogin)
    private var links: [Network.Link]?, card: Card!, vpns: Card!, vpnRows: [(vpn: Network.VPN, toggle: Switch, row: Row)] = []
    private let empty = Row("No network is set up")
    private var cards: [(title: Heading, card: Card)] = []
    private lazy var addRow: View = {
        let button = Button("Add VPN…") { [unowned self] in
            FileDialog.open("Add VPN", kinds: "VPN Settings", endings: ["conf", "ovpn"], several: false) { [weak self] files in
                self?.network.addVPN(files[0]) { [weak self] problem in
                    guard let self, let problem else { return }
                    Alert("The VPN cannot be added.", message: problem, style: .warning).show(on: owner.window)
                }
            }
        }
        return Inset(Stack(.horizontal, [Spacer(), button]), Insets(top: 8, left: 12, bottom: 8, right: 12))
    }()

    override func build() {
        for _ in 0..<4 {
            let title = Heading("")
            add(title)
            cards.append((title, add(nil, [])))
        }
        vpns = add("VPN", [addRow], note: "A VPN is added with the file that its administrator or provider gives you, for WireGuard (.conf) or OpenVPN (.ovpn).")
        (fireOn.accessibilityLabel, blockAll.accessibilityLabel, stealth.accessibilityLabel, remoteLogin.accessibilityLabel) = ("Firewall", "Block all incoming connections", "Stealth mode", "Allow remote login")
        firewallCard = add("Firewall", [Row("Firewall", icon: Mark(.lock), fireOn), blockAllRow, stealthRow, remoteRow],
                           note: "With the firewall on, only answers to what this computer asked for come in, and what is allowed here. Finding printers and other computers stays possible unless all is blocked.")
        watch(network.observe { [unowned self] in refresh() })
        watch(firewall.observe { [unowned self] in showFirewall() })
        showFirewall()
    }
    override func refresh() {
        network.readLinks { [weak self] new in
            guard let self, new != links else { return }
            links = new
            show(new)
        }
        if network.vpns != vpnRows.map(\.vpn) {
            vpnRows = network.vpns.map { vpn in
                let toggle = Switch { [unowned self] on in
                    network.set(vpn, on: on) { [weak self] problem in
                        guard let self, let problem else { return }
                        refresh()
                        Alert("“\(vpn.name)” cannot be used.", message: problem, style: .warning).show(on: owner.window)
                    }
                }
                let more = MoreButton("Options for \(vpn.name)") { Menu([MenuItem("Remove…") { [weak self] in
                    guard let self else { return }
                    Alert("Remove “\(vpn.name)”?", message: "To use it again, you need its file.").button("Remove", role: .destructive) { self.network.remove(vpn) }
                        .button("Cancel", role: .cancel).show(on: owner.window)
                }]) }
                return (vpn, toggle, Row(vpn.name, note: vpn.kind, icon: Mark(.lock), toggle, more))
            }
            vpns.show(vpnRows.map(\.row) + [addRow])
        }
        for (vpn, toggle, row) in vpnRows {
            let state = network.state(of: vpn)
            toggle.isOn = state != .none
            row.setNote(vpn.kind + (state == .connecting ? ", connecting…" : state == .connected ? ", connected" : ""))
        }
    }
    private func showFirewall() {
        let now = firewall.choices
        firewallCard.isHidden = !firewall.exists
        guard !isChanging else { return }
        (fireOn.isOn, blockAll.isOn, stealth.isOn, remoteLogin.isOn) = (now.isOn, now.blocksAll, now.isStealthy, now.allowsRemoteLogin)
        for row in [blockAllRow, stealthRow, remoteRow] { row.isHidden = !now.isOn }
        remoteRow.isHidden = !now.isOn || now.blocksAll
        setNeedsLayout()
    }
    private func changeFirewall(_ edit: (inout Firewall.Choices) -> Void) {
        var new = firewall.choices
        edit(&new)
        isChanging = true
        firewall.set(new) { [weak self] problem in
            guard let self else { return }
            isChanging = false
            showFirewall()
            if let problem, !problem.isEmpty { Alert("The firewall was not changed.", message: problem, style: .warning).show(on: owner.window) }
        }
    }
    private func addressesRow(_ link: Network.Link) -> View {
        let button = Button("Configure…") { [unowned self] in
            network.addresses(of: link) { [weak self] now in
                guard let self else { return }
                guard let now else { _ = Alert("The addresses of \(link.title) can’t be set now.", style: .warning).show(on: owner.window); return }
                AddressesSheet.show(link, now, on: owner.window, page: self)
            }
        }
        button.accessibilityLabel = "Configure addresses of \(link.title)"
        return Row("Addresses", note: link.isManual ? "Set by hand" : "Given by the network (DHCP)", button)
    }
    private func show(_ links: [Network.Link]) {
        for (i, (title, card)) in cards.enumerated() {
            let link = links.indices.contains(i) ? links[i] : nil, isEmpty = links.isEmpty && i == 0
            (title.isHidden, card.isHidden) = (link == nil, link == nil && !isEmpty)
            guard let link else { if isEmpty { card.show([empty]) }; continue }
            title.text = link.title
            func fact(_ title: String, _ value: String) -> View? { value.isEmpty ? nil : Row(title, Label(value, font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 3)) }
            let state = link.state == .connected ? "Connected" : link.state == .connecting ? "Connecting…" : link.isWiFi ? "Not connected" : "No cable is connected"
            card.show([Row("Status", icon: Mark(link.isWiFi ? .wiFi : .wired, isOn: link.state == .connected), Label(state, font: Font(size: 13), isSecondary: true))] + [
                fact("IP address", link.address), fact("IPv6 address", link.newAddress), fact("Router", link.router), fact("DNS servers", link.names.joined(separator: ", ")),
                fact("Speed", link.speed >= 1000 ? String(format: "%g Gbit/s", Double(link.speed) / 1000) : link.speed > 0 ? "\(link.speed) Mbit/s" : ""), fact("Hardware address", link.hardware),
            ].compactMap { $0 } + (link.canBeSet ? [addressesRow(link)] : []))
        }
        setNeedsLayout()
    }
}

final class BluetoothPage: Page {
    private let bluetooth = Bluetooth.shared
    private lazy var toggle = Switch { [unowned self] in bluetooth.set(on: $0) }
    private var mine: Card!, others: Card!, shown: String?
    private weak var question: Window?
    private let status = Row("")
    deinit { bluetooth.search(false); bluetooth.onQuestion = nil }

    override func build() {
        add(nil, [Row("Bluetooth", icon: Mark(.bluetooth, isOn: true), toggle)])
        mine = add("My Devices", [])
        others = add("Nearby Devices", [], note: "To find a device, make it ready to be paired. Many have a button for that.")
        bluetooth.onQuestion = { [weak self] in self?.ask($0, $1, $2) }
        bluetooth.onQuestionEnd = { [weak self] in self?.question?.close(); self?.question = nil }
        watch(bluetooth.observe { [unowned self] in refresh() })
    }
    override func refresh() {
        toggle.isOn = bluetooth.isOn
        if bluetooth.isOn != bluetooth.isSearching { bluetooth.search(bluetooth.isOn) }
        let devices = bluetooth.isOn ? bluetooth.devices : []
        let now = "\(bluetooth.isOn)" + devices.map { "\($0)\(bluetooth.busy.contains($0.path))" }.joined()
        guard now != shown else { return }
        shown = now
        let paired = devices.filter(\.isPaired), new = devices.filter { !$0.isPaired }
        mine.show(paired.isEmpty ? [Row(bluetooth.isOn ? "No devices are paired with this computer" : "Bluetooth is off")] : paired.map(row))
        status.title = bluetooth.isOn ? "Looking for devices…" : "Bluetooth is off"
        others.show(new.isEmpty ? [status] : new.map(row))
    }
    private func row(_ device: Bluetooth.Device) -> View {
        let symbol: Symbol = switch device.kind {
        case .headphones: .headphones
        case .speaker: .speaker
        case .mouse: .mouse
        case .keyboard: .keyboard
        case .phone: .phone
        case .computer: .computer
        case .game: .game
        case .other: .bluetooth
        }
        let isBusy = bluetooth.busy.contains(device.path), charge = device.battery.map { "Battery \(Int(($0 * 100).rounded()))%" } ?? ""
        let button = Button(isBusy ? "Connecting…" : !device.isPaired ? "Pair" : device.isConnected ? "Disconnect" : "Connect") { [unowned self] in
            device.isPaired ? connect(device) : pair(device)
        }
        button.isEnabled = !isBusy
        button.accessibilityLabel = "\(button.title) \(device.name)"
        var controls: [View] = [button]
        if device.isPaired {
            controls.append(MoreButton("Options for \(device.name)") { [unowned self] in Menu([MenuItem("Forget This Device…") { [unowned self] in forget(device) }]) })
        }
        return Row(device.name, note: device.isConnected ? charge.isEmpty ? "Connected" : "Connected, \(charge.lowercased())" : "", icon: Mark(symbol, isOn: device.isConnected), controls)
    }
    private func fail(_ device: Bluetooth.Device, _ text: String) {
        Alert("“\(device.name)” cannot be connected.", message: text, style: .warning).show(on: owner.window)
    }
    private func connect(_ device: Bluetooth.Device) {
        bluetooth.setConnected(!device.isConnected, device) { [weak self] error in if error != nil { self?.fail(device, "It did not answer. Make sure that it is turned on and near.") } }
    }
    private func pair(_ device: Bluetooth.Device) {
        bluetooth.pair(device) { [weak self] error in if let error, !error.isEmpty { self?.fail(device, error) } }
    }
    private func forget(_ device: Bluetooth.Device) {
        Alert("Forget “\(device.name)”?", message: "To use it again, you need to pair it again.").button("Forget") { [unowned self] in bluetooth.forget(device) }
            .button("Cancel", role: .cancel).show(on: owner.window)
    }
    private func ask(_ device: String, _ what: Bluetooth.Question, _ answer: @escaping (String?) -> Void) {
        question?.close()
        let code = Label("", font: Font(size: 28, weight: 600), alignment: .center), field = TextField(placeholder: "Code")
        let alert: Alert
        switch what {
        case .compare(let text):
            alert = Alert("Does “\(device)” show this code?", message: "If not, another device may pretend to be yours.")
            code.text = text
            alert.extra = code
            alert.button("Pair") { answer("yes") }
        case .type(let text):
            alert = Alert("Type this code on “\(device)”.", message: "Then press Return on it.")
            code.text = text
            alert.extra = code
        case .enter:
            alert = Alert("Enter the code of “\(device)”.", message: "It is on the device or in its manual. Often it is 0000 or 1234.")
            alert.extra = field
            alert.button("Pair") { answer(field.text) }
        case .allow:
            alert = Alert("Pair with “\(device)”?")
            alert.button("Pair") { answer("yes") }
        }
        alert.button("Cancel", role: .cancel) { answer(nil) }
        let window = alert.show(on: owner.window)
        if case .enter = what { window.focus(field) }
        question = window
    }
}
