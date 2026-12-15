import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PrintersPage: Page {
    private let printers = Printers.shared
    private var mine: Card!, found: Card!, foundTitle: Heading!, foundNote: Note!, jobs: Card!, jobsTitle: Heading!, shown: ([Printers.Printer], [Printers.Job], Set<String>)?
    private var adding: Set<String> = []
    private let status = Row("")
    private lazy var addRow = LinkRow(tr("Add by address…")) { [unowned self] in askForAddress() }

    override func build() {
        mine = add(tr("Printers"), [status])
        foundTitle = Heading(tr("In This Network"))
        add(foundTitle)
        found = add(nil, [])
        foundNote = Note(tr("These can be used at once, without adding them. One that was added stays in the list when it is away."))
        add(foundNote)
        jobsTitle = Heading(tr("Waiting to Be Printed"))
        add(jobsTitle)
        jobs = add(nil, [])
        watch(printers.observe { [unowned self] in refresh() })
        printers.read()
        every(4) { [unowned self] in printers.read() }
    }
    override func refresh() {
        status.title = printers.hasLooked ? tr("No printer has been added") : tr("Looking for printers…")
        guard shown == nil || shown! != (printers.all, printers.jobs, adding) else { return }
        shown = (printers.all, printers.jobs, adding)
        let added = printers.all.filter(\.isAdded), others = printers.all.filter { !$0.isAdded }
        mine.show((added.isEmpty ? [status] : added.map(row)) + [addRow])
        found.show(others.map(row))
        for view in [foundTitle, found, foundNote] as [View] { view.isHidden = others.isEmpty }
        jobs.show(printers.jobs.map(row))
        for view in [jobsTitle, jobs] as [View] { view.isHidden = printers.jobs.isEmpty }
    }
    private func row(_ printer: Printers.Printer) -> View {
        let state = printer.problem ?? (printer.isStopped ? tr("Paused") : printer.isPrinting ? tr("Printing") : tr("Ready"))
        var controls: [View] = []
        if printer.isUsual { controls.append(Label(tr("Default"), font: Font(size: 13), isSecondary: true)) }
        if printer.isStopped {
            let button = Button(tr("Resume")) { [unowned self] in printers.resume(printer) { [weak self] in self?.report(tr("The printer cannot be resumed."), $0) } }
            button.accessibilityLabel = tr("Resume \(printer.title)")
            controls.append(button)
        }
        if !printer.isAdded, !printer.uri.isEmpty {
            let isBusy = adding.contains(printer.uri), button = Button(isBusy ? tr("Adding…") : tr("Add")) { [unowned self] in add(printer.uri, printer.title) }
            button.isEnabled = !isBusy
            button.accessibilityLabel = tr("Add \(printer.title)")
            controls.append(button)
        }
        controls.append(MoreButton(tr("Options for \(printer.title)")) { [unowned self] in
            var items = [
                MenuItem(tr("Use as Default"), isEnabled: !printer.isUsual) { [unowned self] in printers.makeUsual(printer) { [weak self] in self?.report(tr("This cannot be changed."), $0) } },
                MenuItem(tr("Print Test Page")) { [unowned self] in printers.printTestPage(printer) { [weak self] in self?.report(tr("The page cannot be printed."), $0) } },
            ]
            if printer.isAdded {
                items += [MenuItem(tr("Rename…")) { [unowned self] in askForName(printer) }, .separator, MenuItem(tr("Remove Printer…")) { [unowned self] in askToRemove(printer) }]
            }
            return Menu(items)
        })
        return Row(printer.title, note: [state, printer.place, printer.model == printer.title ? "" : printer.model].filter { !$0.isEmpty }.joined(separator: " — "), icon: Mark(.printer, isOn: printer.isUsual), controls)
    }
    private func row(_ job: Printers.Job) -> View {
        let button = Button(tr("Cancel")) { [unowned self] in printers.cancel(job) { [weak self] in self?.report(tr("It cannot be cancelled."), $0) } }
        let printer = printers.all.first { $0.id == job.printer }?.title ?? job.printer, title = job.title.isEmpty ? tr("Document") : job.title
        button.accessibilityLabel = tr("Cancel \(title)")
        return Row(title, note: job.isHeld ? tr("\(printer) — held") : job.isPrinting ? tr("\(printer) — printing") : tr("\(printer) — waiting"), icon: Mark(.document), button)
    }

    private func add(_ uri: String, _ title: String) {
        adding.insert(uri)
        refresh()
        printers.add(uri: uri, title: title) { [weak self] problem in
            guard let self else { return }
            adding.remove(uri)
            refresh()
            report(tr("“\(title)” cannot be added."), problem)
        }
    }
    private func askForAddress(_ text: String = "", _ name: String = "", _ problem: String = tr("Most modern printers can be added with their address. It is usually shown in the printer’s own settings.")) {
        let address = TextField(text, placeholder: tr("192.168.1.20 or printer.local")), title = TextField(name, placeholder: tr("Name"))
        (address.accessibilityLabel, title.accessibilityLabel) = (tr("Address"), tr("Name"))
        let alert = Alert(tr("Add a printer."), message: problem)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [address, title])
        alert.button(tr("Add")) { [unowned self] in
            guard let uri = Printers.uri(for: address.text) else { return askForAddress(address.text, title.text, tr("This is not the address of a printer.")) }
            let name = title.text.trimmingCharacters(in: .whitespaces)
            add(uri, name.isEmpty ? URL(string: uri)?.host ?? tr("Printer") : name)
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(address)
    }
    private func askForName(_ printer: Printers.Printer) {
        let field = TextField(printer.title, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("What should the printer be called?"))
        alert.extra = field
        alert.button(tr("Rename")) { [unowned self] in
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != printer.title else { return }
            printers.rename(printer, name) { [weak self] in self?.report(tr("The name cannot be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(field)
    }
    private func askToRemove(_ printer: Printers.Printer) {
        Alert(tr("Remove “\(printer.title)”?"), message: tr("What still waits to be printed there is canceled."))
            .button(tr("Remove")) { [unowned self] in printers.remove(printer) { [weak self] in self?.report(tr("The printer cannot be removed."), $0) } }
            .button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
}
