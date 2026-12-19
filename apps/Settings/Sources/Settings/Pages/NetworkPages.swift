import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class WiFiPage: Page {
    private let network = Network.shared
    private lazy var toggle = Switch { [unowned self] in network.setWiFi(on: $0) }
    private lazy var toggleRow = Row(tr("Wi-Fi"), icon: Mark(.wiFi, isOn: true), toggle)
    private var known: Card!, others: Card!, knownTitle: Heading!, shown: String?
    private let status = Row(""), otherRow = LinkRow(tr("Other Network…")) {}
    private var joining: String?

    override func build() {
        add(nil, [toggleRow])
        knownTitle = Heading(tr("Known Networks"))
        add(knownTitle)
        known = add(nil, [])
        others = add(tr("Other Networks"), [])
        watch(network.observe { [unowned self] in refresh() })
        network.scan()
        every(12) { [unowned self] in network.scan() }
    }
    override func refresh() {
        toggle.isOn = network.isWiFiOn
        toggle.isEnabled = !network.isWiFiBlocked
        toggleRow.setNote(network.isWiFiBlocked ? tr("A switch at this computer turns it off.") : network.needsSignIn && network.wiFiState == .connected ? tr("This network wants you to sign in. Open any page in a web browser.") : "")
        let all = network.isWiFiOn ? network.wiFis : []
        // How strong they are varies all the time; what is drawn has four steps.
        let now = all.map { "\($0.name)|\(WiFiGlyph.bars($0.strength))|\($0.isKnown)|\($0.isCurrent)|\($0.security)" }.joined(separator: "\n") + "\(network.isWiFiOn) \(network.wiFiState) \(joining ?? "")"
        guard now != shown else { return }
        shown = now
        let (mine, rest) = (all.filter { $0.isKnown || $0.isCurrent }, all.filter { !$0.isKnown && !$0.isCurrent })
        known.show(mine.map(row))
        known.isHidden = mine.isEmpty
        knownTitle.isHidden = mine.isEmpty
        status.title = network.isWiFiOn ? tr("Looking for networks…") : tr("Wi-Fi is off")
        let other = LinkRow(tr("Other Network…")) { [unowned self] in askForName() }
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
        if isBusy || isOn { controls.append(Label(isBusy ? tr("Connecting…") : tr("Connected"), font: Font(size: 13), isSecondary: true)) }
        else {
            let button = Button(tr("Join")) { [unowned self] in join(wiFi) }
            button.accessibilityLabel = tr("Join \(wiFi.name)")
            controls.append(button)
        }
        if wiFi.isKnown {
            controls.append(MoreButton(tr("Options for \(wiFi.name)")) { [unowned self] in
                Menu((wiFi.isCurrent ? [MenuItem(tr("Disconnect")) { [unowned self] in network.leave() }] : []) + [MenuItem(tr("Forget This Network…")) { [unowned self] in forget(wiFi) }])
            })
        }
        return Row(wiFi.name, icon: mark, controls)
    }
    private final class Lock: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(16, 20) }
        override func draw(_ canvas: Canvas) { canvas.draw(.lock, in: bounds, size: 14, weight: 1.3, theme.secondaryText) }
        override var accessibility: Accessibility? { Accessibility(.image, label: tr("Needs a password")) }
    }

    private func forget(_ wiFi: Network.WiFi) {
        Alert(tr("Forget “\(wiFi.name)”?"), message: tr("This computer will not join it by itself any more, and the password is removed."))
            .button(tr("Forget")) { [unowned self] in network.forget(wiFi) }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    private func join(_ wiFi: Network.WiFi) {
        if wiFi.security == .enterprise, !wiFi.isKnown { signIn(wiFi, "") } else if wiFi.isKnown || wiFi.security == .open { attempt(wiFi, nil) } else { ask(wiFi, "") }
    }
    private func ask(_ wiFi: Network.WiFi, _ problem: String) {
        let field = TextField(placeholder: tr("Password"), isSecure: true)
        field.accessibilityLabel = tr("Password")
        let alert = Alert(tr("Enter the password for “\(wiFi.name)”."), message: problem)
        alert.extra = field
        alert.button(tr("Join")) { [unowned self] in if (8...64).contains(field.text.utf8.count) { attempt(wiFi, field.text) } else { ask(wiFi, tr("A password has at least 8 characters.")) } }
        alert.button(tr("Cancel"), role: .cancel)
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
        case .password: if isEnterprise { signIn(wiFi, tr("The name or the password is not right, or the network did not accept the certificate.")) } else { ask(wiFi, tr("The password is not right.")) }
        case .other(let text): Alert("“\(wiFi.name)” cannot be joined.", message: text, style: .warning).show(on: owner.window)
        }
    }
    private func attempt(_ wiFi: Network.WiFi, _ password: String?) {
        joining = wiFi.name
        refresh()
        network.join(wiFi, password: password) { [weak self] failure in self?.joined(wiFi, failure) }
    }
    private func askForName() {
        let name = TextField(placeholder: tr("Name")), password = TextField(placeholder: tr("Password, if it has one"), isSecure: true)
        (name.accessibilityLabel, password.accessibilityLabel) = (tr("Name"), tr("Password"))
        let alert = Alert(tr("Join a network that does not show its name."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, password])
        alert.button(tr("Join")) { [unowned self] in
            guard !name.text.isEmpty else { return }
            let title = name.text
            network.joinHidden(title, password: password.text.isEmpty ? nil : password.text) { [weak self] failure in
                guard let self, let failure else { return }
                let text = if case .other(let text) = failure { text } else { tr("The password is not right.") }
                Alert(tr("“\(title)” cannot be joined."), message: text, style: .warning).show(on: owner.window)
            }
        }
        alert.button(tr("Cancel"), role: .cancel)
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
    private lazy var blockAllRow = Row(tr("Block all incoming connections"), note: tr("Not even printers and other computers can find this one."), blockAll)
    private lazy var stealthRow = Row(tr("Stealth mode"), note: tr("It does not answer pings, nor tell that nothing is there."), stealth)
    private lazy var remoteRow = Row(tr("Allow remote login (SSH)"), note: tr("Only where remote login is turned on."), remoteLogin)
    private var links: [Network.Link]?, card: Card!, vpns: Card!, vpnRows: [(vpn: Network.VPN, toggle: Switch, row: Row)] = []
    private let empty = Row(tr("No network is set up"))
    private var cards: [(title: Heading, card: Card)] = []
    // Tailscale, which this system comes with.
    private let tailscale = Tailscale.shared
    private var tailscaleCard: Card!, tailscaleHeading: Heading!, isTurning = false, exitChoices: [Tailscale.Device] = []
    private lazy var tailscaleOn = Switch { [unowned self] on in turnTailscale(on) }
    private lazy var tailscaleRow = Row(tr("Tailscale"), icon: Mark { canvas, r, theme in
        let isOn = Tailscale.shared.state == .connected
        canvas.fill(r, radius: r.width / 2, isOn ? theme.accent : theme.text.opacity(0.09))
        canvas.draw(.tailnet, in: r, size: 17, weight: 1.4, isOn ? theme.onAccent : theme.text)
    }, tailscaleOn)
    private lazy var signInButton = Button(tr("Sign In…")) { [unowned self] in signInOrStop() }
    private lazy var signOutButton = Button(tr("Sign Out…")) { [unowned self] in askToSignOut() }
    private lazy var accountRow = Row(tr("Account"), signInButton, signOutButton)
    private lazy var connected = Switch { [unowned self] on in tailscaleDo(on ? tailscale.connect : tailscale.disconnect) }
    private lazy var connectedRow = Row(tr("Connected"), connected)
    private lazy var subnets = Switch { [unowned self] on in tailscaleDo { self.tailscale.setUsesSubnets(on, $0) } }
    private lazy var subnetsRow = Row(tr("Use Tailscale subnets"), note: tr("Reach the networks that devices of your tailnet share, such as your home network. The network this computer is on is still reached directly."), subnets)
    private lazy var exitNode = PopUpButton([tr("None")]) { [unowned self] index in
        let node = index > 0 && exitChoices.indices.contains(index - 1) ? exitChoices[index - 1] : nil
        tailscaleDo { self.tailscale.setExitNode(node, $0) }
    }
    private lazy var exitRow = Row(tr("Exit node"), note: tr("All traffic goes through this device of your tailnet, as through a VPN."), exitNode)
    private lazy var localNetwork = Switch { [unowned self] on in tailscaleDo { self.tailscale.setAllowsLocalNetwork(on, $0) } }
    private lazy var localRow = Row(tr("Allow local network access"), note: tr("Printers and other devices next to this computer stay reachable while an exit node is used."), localNetwork)
    private lazy var addRow: View = {
        let button = Button(tr("Add VPN…")) { [unowned self] in
            FileDialog.open(tr("Add VPN"), kinds: tr("VPN Settings"), endings: ["conf", "ovpn"], several: false) { [weak self] files in
                self?.network.addVPN(files[0]) { [weak self] problem in
                    guard let self, let problem else { return }
                    Alert(tr("The VPN cannot be added."), message: problem, style: .warning).show(on: owner.window)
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
        tailscaleHeading = Heading(tr("Tailscale"))
        add(tailscaleHeading)
        tailscaleCard = add(nil, [tailscaleRow, accountRow, connectedRow, subnetsRow, exitRow, localRow],
                            note: tr("Tailscale joins this computer to your tailnet: a private network of your own devices, wherever they are. Turning it on asks for an administrator; you sign in to Tailscale in your browser."))
        (connected.accessibilityLabel, subnets.accessibilityLabel, exitNode.accessibilityLabel, localNetwork.accessibilityLabel, tailscaleOn.accessibilityLabel) =
            (tr("Connected"), tr("Use Tailscale subnets"), tr("Exit node"), tr("Allow local network access"), tr("Tailscale"))
        watch(tailscale.observe { [unowned self] in showTailscale() })
        showTailscale()
        vpns = add(tr("VPN"), [addRow], note: tr("A VPN is added with the file that its administrator or provider gives you, for WireGuard (.conf) or OpenVPN (.ovpn)."))
        (fireOn.accessibilityLabel, blockAll.accessibilityLabel, stealth.accessibilityLabel, remoteLogin.accessibilityLabel) = (tr("Firewall"), tr("Block all incoming connections"), tr("Stealth mode"), tr("Allow remote login"))
        firewallCard = add(tr("Firewall"), [Row(tr("Firewall"), icon: Mark(.lock), fireOn), blockAllRow, stealthRow, remoteRow],
                           note: tr("With the firewall on, only answers to what this computer asked for come in, and what is allowed here. Finding printers and other computers stays possible unless all is blocked."))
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
                        Alert(tr("“\(vpn.name)” cannot be used."), message: problem, style: .warning).show(on: owner.window)
                    }
                }
                let more = MoreButton(tr("Options for \(vpn.name)")) { Menu([MenuItem(tr("Remove…")) { [weak self] in
                    guard let self else { return }
                    Alert(tr("Remove “\(vpn.name)”?"), message: tr("To use it again, you need its file.")).button(tr("Remove"), role: .destructive) { self.network.remove(vpn) }
                        .button(tr("Cancel"), role: .cancel).show(on: owner.window)
                }]) }
                return (vpn, toggle, Row(vpn.name, note: vpn.kind, icon: Mark(.lock), toggle, more))
            }
            vpns.show(vpnRows.map(\.row) + [addRow])
        }
        for (vpn, toggle, row) in vpnRows {
            let state = network.state(of: vpn)
            toggle.isOn = state != .none
            let kind = vpn.kind
            row.setNote(state == .connecting ? tr("\(kind), connecting…") : state == .connected ? tr("\(kind), connected") : kind)
        }
    }
    private func showTailscale() {
        let state = tailscale.state, isOn = tailscale.isTurnedOn
        tailscaleHeading.isHidden = !tailscale.isInstalled
        tailscaleCard.isHidden = !tailscale.isInstalled
        if !isTurning { tailscaleOn.isOn = isOn }
        tailscaleOn.isEnabled = !isTurning
        let signedIn = [.connected, .connecting, .disconnected].contains(state)
        tailscaleRow.icon?.setNeedsDisplay()
        let note: String = switch state {
        case .off: ""
        case .starting: tr("Starting…")
        case .signedOut: tailscale.isSigningIn ? tr("Sign in to Tailscale in your browser.") : tr("Not signed in")
        case .waitingForApproval: tr("An administrator of your tailnet has to approve this computer first.")
        case .disconnected: tr("Not connected")
        case .connecting: tr("Connecting…")
        case .connected: tailscale.me.map { tr("Connected as \($0.name), \($0.address)") } ?? tr("Connected")
        }
        tailscaleRow.setNote(note)
        accountRow.isHidden = !isOn || state == .starting
        // A tailnet of one's own is named after one's account.
        let account = [tailscale.account, tailscale.tailnet].filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        accountRow.setNote(signedIn || state == .waitingForApproval ? account.joined(separator: " · ") : "")
        signInButton.title = tailscale.isSigningIn ? tr("Cancel") : tr("Sign In…")
        signInButton.isHidden = state != .signedOut
        signOutButton.isHidden = state == .signedOut
        for row in [connectedRow, subnetsRow] { row.isHidden = !isOn || !signedIn }
        connected.isOn = state == .connected || state == .connecting
        subnets.isOn = tailscale.usesSubnets
        exitChoices = tailscale.devices.filter(\.offersExitNode)
        exitNode.choices = [tr("None")] + exitChoices.map { $0.isOnline ? $0.name : tr("\($0.name) (offline)") }
        exitNode.selected = tailscale.exitNode.flatMap { node in exitChoices.firstIndex { $0.id == node.id }.map { $0 + 1 } } ?? 0
        exitRow.isHidden = !isOn || !signedIn || exitChoices.isEmpty
        localNetwork.isOn = tailscale.allowsLocalNetwork
        localRow.isHidden = exitRow.isHidden || tailscale.exitNode == nil
        setNeedsLayout()
    }
    private func turnTailscale(_ on: Bool) {
        isTurning = true
        showTailscale()
        tailscale.turn(on: on) { [weak self] problem in
            guard let self else { return }
            isTurning = false
            showTailscale()
            if let problem, !problem.isEmpty {
                Alert(on ? tr("Tailscale could not be turned on.") : tr("Tailscale could not be turned off."), message: problem, style: .warning).show(on: owner.window)
            }
        }
    }
    private func signInOrStop() {
        if tailscale.isSigningIn { return tailscale.stopSigningIn() }
        tailscale.signIn(open: { [weak self] address in
            FileApps.open([address]) { title, message in
                guard let self else { return }
                Alert(title, message: message, style: .warning).show(on: self.owner.window)
            }
        }) { [weak self] problem in
            guard let self, let problem else { return }
            Alert(tr("You could not be signed in to Tailscale."), message: problem, style: .warning).show(on: owner.window)
        }
    }
    private func askToSignOut() {
        Alert(tr("Sign out of Tailscale?"), message: tr("This computer leaves your tailnet until you sign in again."))
            .button(tr("Sign Out"), role: .destructive) { [weak self] in self?.tailscaleDo { self?.tailscale.signOut($0) } }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    /// Changes something of Tailscale, and says what went wrong.
    private func tailscaleDo(_ work: @escaping (@escaping (String?) -> Void) -> Void) {
        work { [weak self] problem in
            guard let self else { return }
            showTailscale()
            if let problem { Alert(tr("Tailscale refused the change."), message: problem, style: .warning).show(on: owner.window) }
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
            if let problem, !problem.isEmpty { Alert(tr("The firewall was not changed."), message: problem, style: .warning).show(on: owner.window) }
        }
    }
    private func addressesRow(_ link: Network.Link) -> View {
        let button = Button(tr("Configure…")) { [unowned self] in
            network.addresses(of: link) { [weak self] now in
                guard let self else { return }
                guard let now else { _ = Alert(tr("The addresses of \(link.title) can’t be set now."), style: .warning).show(on: owner.window); return }
                AddressesSheet.show(link, now, on: owner.window, page: self)
            }
        }
        button.accessibilityLabel = tr("Configure addresses of \(link.title)")
        return Row(tr("Addresses"), note: link.isManual ? tr("Set by hand") : tr("Given by the network (DHCP)"), button)
    }
    private func show(_ links: [Network.Link]) {
        for (i, (title, card)) in cards.enumerated() {
            let link = links.indices.contains(i) ? links[i] : nil, isEmpty = links.isEmpty && i == 0
            (title.isHidden, card.isHidden) = (link == nil, link == nil && !isEmpty)
            guard let link else { if isEmpty { card.show([empty]) }; continue }
            title.text = link.title
            func fact(_ title: String, _ value: String) -> View? { value.isEmpty ? nil : Row(title, Label(value, font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 3)) }
            let state = link.state == .connected ? tr("Connected") : link.state == .connecting ? tr("Connecting…") : link.isWiFi ? tr("Not connected") : tr("No cable is connected")
            card.show([Row(tr("Status"), icon: Mark(link.isWiFi ? .wiFi : .wired, isOn: link.state == .connected), Label(state, font: Font(size: 13), isSecondary: true))] + [
                fact(tr("IP address"), link.address), fact(tr("IPv6 address"), link.newAddress), fact(tr("Router"), link.router), fact(tr("DNS servers"), link.names.joined(separator: ", ")),
                fact(tr("Speed"), link.speed >= 1000 ? String(format: "%g Gbit/s", Double(link.speed) / 1000) : link.speed > 0 ? "\(link.speed) Mbit/s" : ""), fact(tr("Hardware address"), link.hardware),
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
        add(nil, [Row(tr("Bluetooth"), icon: Mark(.bluetooth, isOn: true), toggle)])
        mine = add(tr("My Devices"), [])
        others = add(tr("Nearby Devices"), [], note: tr("To find a device, make it ready to be paired. Many have a button for that."))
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
        mine.show(paired.isEmpty ? [Row(bluetooth.isOn ? tr("No devices are paired with this computer") : tr("Bluetooth is off"))] : paired.map(row))
        status.title = bluetooth.isOn ? tr("Looking for devices…") : tr("Bluetooth is off")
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
        let isBusy = bluetooth.busy.contains(device.path), percent = device.battery.map { Int(($0 * 100).rounded()) }
        let button = Button(isBusy ? tr("Connecting…") : !device.isPaired ? tr("Pair") : device.isConnected ? tr("Disconnect") : tr("Connect")) { [unowned self] in
            device.isPaired ? connect(device) : pair(device)
        }
        button.isEnabled = !isBusy
        button.accessibilityLabel = tr("\(button.title) \(device.name)", context: "action and device")
        var controls: [View] = [button]
        if device.isPaired {
            controls.append(MoreButton(tr("Options for \(device.name)")) { [unowned self] in Menu([MenuItem(tr("Forget This Device…")) { [unowned self] in forget(device) }]) })
        }
        return Row(device.name, note: !device.isConnected ? "" : percent.map { tr("Connected, battery \($0)%") } ?? tr("Connected"), icon: Mark(symbol, isOn: device.isConnected), controls)
    }
    private func fail(_ device: Bluetooth.Device, _ text: String) {
        Alert(tr("“\(device.name)” cannot be connected."), message: text, style: .warning).show(on: owner.window)
    }
    private func connect(_ device: Bluetooth.Device) {
        bluetooth.setConnected(!device.isConnected, device) { [weak self] error in if error != nil { self?.fail(device, tr("It did not answer. Make sure that it is turned on and near.")) } }
    }
    private func pair(_ device: Bluetooth.Device) {
        bluetooth.pair(device) { [weak self] error in if let error, !error.isEmpty { self?.fail(device, error) } }
    }
    private func forget(_ device: Bluetooth.Device) {
        Alert(tr("Forget “\(device.name)”?"), message: tr("To use it again, you need to pair it again.")).button(tr("Forget")) { [unowned self] in bluetooth.forget(device) }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    private func ask(_ device: String, _ what: Bluetooth.Question, _ answer: @escaping (String?) -> Void) {
        question?.close()
        let code = Label("", font: Font(size: 28, weight: 600), alignment: .center), field = TextField(placeholder: tr("Code"))
        let alert: Alert
        switch what {
        case .compare(let text):
            alert = Alert(tr("Does “\(device)” show this code?"), message: tr("If not, another device may pretend to be yours."))
            code.text = text
            alert.extra = code
            alert.button(tr("Pair")) { answer("yes") }
        case .type(let text):
            alert = Alert(tr("Type this code on “\(device)”."), message: tr("Then press Return on it."))
            code.text = text
            alert.extra = code
        case .enter:
            alert = Alert(tr("Enter the code of “\(device)”."), message: tr("It is on the device or in its manual. Often it is 0000 or 1234."))
            alert.extra = field
            alert.button(tr("Pair")) { answer(field.text) }
        case .allow:
            alert = Alert(tr("Pair with “\(device)”?"))
            alert.button(tr("Pair")) { answer("yes") }
        }
        alert.button(tr("Cancel"), role: .cancel) { answer(nil) }
        let window = alert.show(on: owner.window)
        if case .enter = what { window.focus(field) }
        question = window
    }
}
