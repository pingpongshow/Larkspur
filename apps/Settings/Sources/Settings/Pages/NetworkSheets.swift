import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A sheet with a title, a card of rows that can change, and buttons, that grows and shrinks with its rows.
private final class FormSheet {
    let window: Window
    let card = Card([])
    private let stack: Stack
    let problem = Label("", font: Font(size: 11.5), isSecondary: true, maxLines: 3)
    let done: Button

    init(_ title: String, heading: String, action: String, on parent: Window) {
        let label = Label(heading, font: Font(size: 13, weight: 700), maxLines: 2)
        label.isHeading = true
        done = Button(action, style: .prominent) {}
        let cancel = Button(tr("Cancel")) {}
        (done.isDefault, cancel.isCancel) = (true, true)
        stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [label, card, problem, Stack(.horizontal, spacing: 8, [Spacer(), cancel, done])])
        window = Window(title: title, size: Size(480, 200), minimumSize: Size(480, 200), kind: .sheet(on: parent))
        window.content.addSubview(Filling(stack))
        cancel.action = { [unowned window] in window.close() }
    }
    func show(_ rows: [View]) {
        card.show(rows)
        let size = Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up))
        window.resizeContent(to: size)
    }
    func say(_ text: String) {
        problem.text = text
        show(card.rows)
    }
}

/// Signs in to a network of a company or a school, with a name and a password, or a certificate.
final class EnterpriseSheet {
    private static var open: EnterpriseSheet?
    private var signIn = Network.SignIn()
    private let sheet: FormSheet
    private let method = PopUpButton(Network.SignIn.Method.allCases.map(\.title))
    private let name = TextField(placeholder: tr("Name")), password = TextField(placeholder: tr("Password"), isSecure: true)
    private let outer = TextField(placeholder: tr("Optional")), domain = TextField(placeholder: tr("Such as example.edu"))
    private let keyPassword = TextField(placeholder: tr("If it has one"), isSecure: true)
    private let authority = Button(tr("Choose…")) {}, certificate = Button(tr("Choose…")) {}
    private let wiFi: Network.WiFi, then: (Network.SignIn) -> Void

    static func show(_ wiFi: Network.WiFi, problem: String = "", on window: Window, _ then: @escaping (Network.SignIn) -> Void) {
        open = EnterpriseSheet(wiFi, problem, window, then)
    }
    private init(_ wiFi: Network.WiFi, _ problem: String, _ window: Window, _ then: @escaping (Network.SignIn) -> Void) {
        (self.wiFi, self.then) = (wiFi, then)
        sheet = FormSheet(tr("Join"), heading: tr("Sign in to “\(wiFi.name)”"), action: tr("Join"), on: window)
        (method.accessibilityLabel, name.accessibilityLabel, password.accessibilityLabel, outer.accessibilityLabel) = (tr("Security"), tr("User name"), tr("Password"), tr("Anonymous name"))
        (domain.accessibilityLabel, keyPassword.accessibilityLabel, authority.accessibilityLabel, certificate.accessibilityLabel) = (tr("Domain"), tr("Certificate password"), tr("Network certificate"), tr("Your certificate"))
        method.onChange = { [unowned self] in signIn.method = Network.SignIn.Method.allCases[$0]; rows() }
        authority.action = { [unowned self] in
            choose(tr("The Network’s Certificate"), ["pem", "crt", "cer", "der"]) { [unowned self] in signIn.authority = $0; rows() }
        }
        certificate.action = { [unowned self] in
            choose(tr("Your Certificate"), ["p12", "pfx", "pem", "crt", "key"], several: true) { [unowned self] paths in
                // A .p12 holds both; otherwise the key is the file that is not the certificate.
                let keys = paths.filter { $0.lowercased().hasSuffix(".key") }
                signIn.certificate = paths.first { !keys.contains($0) } ?? paths.first
                signIn.key = keys.first
                rows()
            }
        }
        sheet.done.action = { [unowned self] in join() }
        sheet.window.onClose = { if Self.open === self { Self.open = nil } }
        sheet.problem.text = problem
        rows()
        sheet.window.activate()
        sheet.window.focus(name)
    }
    private func choose(_ title: String, _ endings: [String], several: Bool = false, _ done: @escaping ([String]) -> Void) {
        FileDialog.open(title, kinds: tr("Certificates"), endings: endings, several: several, on: sheet.window) { if !$0.isEmpty { done($0) } }
    }
    private func choose(_ title: String, _ endings: [String], _ done: @escaping (String) -> Void) {
        choose(title, endings, several: false) { done($0[0]) }
    }
    private func rows() {
        let isTLS = signIn.method == .tls
        var rows: [View] = [Row(tr("Security"), method), Row(tr("User name"), share: 0.6, name)]
        if isTLS {
            let names = [signIn.certificate, signIn.key].compactMap { $0 }.map { ($0 as NSString).lastPathComponent }
            rows += [Row(tr("Your certificate"), note: names.isEmpty ? tr("A .p12 file, or a certificate and its key") : names.joined(separator: ", "), certificate),
                     Row(tr("Its password"), share: 0.6, keyPassword)]
        } else {
            rows += [Row(tr("Password"), share: 0.6, password), Row(tr("Anonymous name"), note: tr("If the network asks for one"), share: 0.6, outer)]
        }
        rows += [Row(tr("Network certificate"), note: signIn.authority.map { ($0 as NSString).lastPathComponent } ?? tr("Those this computer trusts"), authority),
                 Row(tr("Domain"), note: tr("Its certificate must be for it"), share: 0.6, domain)]
        sheet.show(rows)
    }
    private func join() {
        (signIn.name, signIn.password, signIn.outerName, signIn.domain, signIn.keyPassword) = (name.text, password.text, outer.text, domain.text, keyPassword.text)
        if let problem = signIn.problem { return sheet.say(problem) }
        let signIn = signIn
        sheet.window.close()
        then(signIn)
    }
}

/// How a link gets its IPv4 address and which servers it asks for names.
final class AddressesSheet {
    private static var open: AddressesSheet?
    private let sheet: FormSheet
    private let how = PopUpButton([tr("Using DHCP"), tr("Manually")])
    private let address = TextField(), mask = TextField(), router = TextField(), names = TextField(placeholder: tr("Those of the network"))
    private let link: Network.Link, page: NetworkPage

    static func show(_ link: Network.Link, _ now: Network.Addresses, on window: Window, page: NetworkPage) {
        open = AddressesSheet(link, now, window, page)
    }
    private init(_ link: Network.Link, _ now: Network.Addresses, _ window: Window, _ page: NetworkPage) {
        (self.link, self.page) = (link, page)
        sheet = FormSheet(tr("Addresses"), heading: tr("Addresses of \(link.title)"), action: tr("OK"), on: window)
        (how.accessibilityLabel, address.accessibilityLabel, mask.accessibilityLabel, router.accessibilityLabel, names.accessibilityLabel) = (tr("Configure IPv4"), tr("IP address"), tr("Subnet mask"), tr("Router"), tr("DNS servers"))
        how.selected = now.isManual ? 1 : 0
        // What the network gave is where one starts from by hand.
        address.text = now.isManual ? now.address : link.address
        mask.text = now.isManual ? now.mask : link.prefix > 0 ? Network.mask(link.prefix) : now.mask
        router.text = now.isManual ? now.router : link.router
        names.text = now.names.joined(separator: ", ")
        how.onChange = { [unowned self] _ in fields() }
        sheet.done.action = { [unowned self] in save() }
        sheet.window.onClose = { if Self.open === self { Self.open = nil } }
        sheet.show([Row(tr("Configure IPv4"), how), Row(tr("IP address"), share: 0.5, address), Row(tr("Subnet mask"), share: 0.5, mask), Row(tr("Router"), share: 0.5, router),
                    Row(tr("DNS servers"), note: tr("Separated by commas; IPv4 or IPv6"), share: 0.5, names)])
        fields()
        sheet.window.activate()
    }
    private func fields() {
        let isManual = how.selected == 1
        for field in [address, mask, router] { field.isEnabled = isManual }
        if isManual { sheet.window.focus(address) }
    }
    private func save() {
        var new = Network.Addresses()
        new.isManual = how.selected == 1
        new.names = names.text.split { $0 == "," || $0 == " " }.map(String.init)
        if let wrong = new.names.first(where: { !Network.isAddress($0) }) { return sheet.say("“\(wrong)” is not the address of a server.") }
        if new.isManual {
            (new.address, new.mask, new.router) = (address.text.trimmingCharacters(in: .whitespaces), mask.text.trimmingCharacters(in: .whitespaces), router.text.trimmingCharacters(in: .whitespaces))
            guard Network.isIPv4(new.address) else { return sheet.say("The IP address is four numbers from 0 to 255, such as 192.168.1.20.") }
            guard let prefix = Network.prefix(new.mask), (1...32).contains(prefix) else { return sheet.say("The subnet mask is such as 255.255.255.0.") }
            guard new.router.isEmpty || Network.isIPv4(new.router) else { return sheet.say("The router’s address is four numbers from 0 to 255, such as 192.168.1.1.") }
            new.mask = Network.mask(prefix)
        }
        sheet.done.isEnabled = false
        Network.shared.set(new, for: link) { [weak self] problem in
            guard let self else { return }
            sheet.done.isEnabled = true
            if let problem { return sheet.say(problem) }
            sheet.window.close()
            page.refresh()
        }
    }
}
