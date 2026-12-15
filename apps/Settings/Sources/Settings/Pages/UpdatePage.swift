import Foundation
import InstallWork
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Newer versions of the system, and the way back to the one before.
final class UpdatePage: Page {
    private static let environment = ProcessInfo.processInfo.environment
    /// Tests have a program that only pretends, and a file that it writes to.
    private static let test = environment["LARKSPUR_UPDATE_TOOL"], testState = environment["LARKSPUR_UPDATE_STATE"]
    static let exists = test != nil || Updater.isPossible && FileManager.default.isExecutableFile(atPath: "/usr/lib/larkspur/bin/larkspur-update-change")

    private var card: Card!, news: Card!, newsTitle: Heading!, newsText = Label("", font: Font(size: 13), maxLines: 60)
    private var other: Card!, otherTitle: Heading!, otherNote: Note!
    private let daily = Switch(), automatic = Switch(), bar = ProgressBar(0)
    private lazy var working = Row("", note: " ", share: 0.4, bar)
    private var state = UpdateState(), settings = UpdateSettings(), isLooking = false, lookedAt = 0.0, isSaving = false

    override func build() {
        card = Card([])
        newsTitle = Heading(tr("What’s New"))
        news = Card([Stack(.vertical, insets: Insets(12), alignment: .fill, [newsText])])
        add(card, newsTitle, news)
        bar.accessibilityLabel = tr("Progress")
        daily.onChange = { [unowned self] in settings.checks = $0; save() }
        automatic.onChange = { [unowned self] in settings.installs = $0; save() }
        add(tr("By Itself"), [Row(tr("Look for updates every day"), daily), Row(tr("Install updates"), note: tr("They are used after the next restart, whenever that is."), automatic)])
        let folder = Button(tr("Choose…")) { [unowned self] in chooseFolder() }
        folder.accessibilityLabel = tr("Choose Folder with an Update")
        add(nil, [Row(tr("Update from a drive"), note: tr("For a computer without a network. Only genuine updates are taken."), folder)])
        let recovery = Button(tr("Restart to Recovery…")) { [unowned self] in recover() }
        add(tr("Recovery"), [Row(tr("Larkspur Recovery"), note: tr("A small system beside this one, for a forgotten password, a version that doesn’t start, or a damaged disk. Hold the space bar while the computer starts to get there without this button."), recovery)])
        otherTitle = Heading(tr("Version Before"))
        other = Card([])
        otherNote = Note(tr("Your files stay as they are. If a new version doesn’t start three times, the one before comes back by itself."))
        add(otherTitle, other, otherNote)
        read()
        every(1) { [unowned self] in read() }
    }
    private func read() {
        let new = Self.testState.flatMap { UpdateState.read($0) } ?? (Self.test == nil ? UpdateState.now : UpdateState())
        if isLooking, new.checked != lookedAt || !new.problem.isEmpty && new.problem != state.problem { isLooking = false } else if new == state, !isFirst { return }
        isFirst = false
        state = new
        if !isSaving, Self.test == nil { settings = UpdateSettings.now }
        refresh()
    }
    private var isFirst = true

    override func refresh() {
        (daily.isOn, automatic.isOn, automatic.isEnabled) = (settings.checks, settings.installs, settings.checks)
        let now = Self.test == nil ? Updater.version : "0.1.1"
        switch state.kind {
        case .current:
            let when = state.checked > 0 ? Self.words(state.checked) : tr("Nobody has looked yet.")
            let look = Button(isLooking ? tr("Looking…") : tr("Look Now")) { [unowned self] in look() }
            look.isEnabled = !isLooking
            card.show([Row(state.checked > 0 && state.problem.isEmpty ? tr("Larkspur is up to date.") : tr("Larkspur \(now)"), note: !state.problem.isEmpty ? Trouble.translated(state.problem) : state.checked > 0 ? tr("Version \(now). \(when)") : when, icon: nil, look)])
        case .available:
            let button = Button(tr("Update Now"), style: .prominent) { [unowned self] in install(nil) }
            card.show([Row(tr("Larkspur \(state.version) is available."), note: state.problem.isEmpty ? tr("\(Self.size(state.size)). You can go on working while it is installed.") : Trouble.translated(state.problem), button)])
        case .working:
            bar.value = state.part
            working.title = state.version.isEmpty ? tr("Preparing the update…") : tr("Installing Larkspur \(state.version)…")
            working.setNote("\(Int(state.part * 100))%. You can go on working.")
            card.show([working])
        case .ready:
            let button = Button(tr("Restart…"), style: .prominent) { [unowned self] in restart() }
            card.show([Row(tr("Larkspur \(state.version) is installed."), note: tr("It is used after a restart."), button)])
        }
        let hasNews = !state.notes.isEmpty && state.kind != .current
        (newsTitle.isHidden, news.isHidden, newsText.text) = (!hasNews, !hasNews, state.notes)
        for v in [other, otherTitle, otherNote] as [View] { v.isHidden = state.other.isEmpty && state.returned.isEmpty }
        if !state.returned.isEmpty {
            otherTitle.text = tr("The Update Didn’t Work")
            other.show([Row(tr("Larkspur \(state.returned) did not start."), note: tr("Larkspur \(now) came back, and nothing of yours was lost. The next version is offered as usual."), [])])
        } else if !state.other.isEmpty {
            otherTitle.text = tr("Version Before")
            let back = Button(tr("Go Back…")) { [unowned self] in goBack() }
            other.show([Row(tr("Larkspur \(state.other)"), note: tr("Still on this computer until the next update."), back)])
        }
        setNeedsLayout()
    }

    // MARK: What is asked for

    private func look() {
        (isLooking, lookedAt) = (true, state.checked)
        refresh()
        Self.run("larkspur-update-look", nil) { [weak self] problem in
            guard let self, let problem else { return }
            isLooking = false
            refresh()
            report(tr("Updates can’t be looked for."), problem)
        }
    }
    private func install(_ folder: String?) { Self.run("larkspur-update-change", .install(folder: folder)) { [weak self] in self?.report(tr("The update can’t be installed."), $0); self?.read() } }
    private func chooseFolder() {
        FileDialog.openFolder(tr("Choose the folder with the update"), on: owner.window) { [weak self] in self?.install($0) }
    }
    private func save() {
        isSaving = true
        Self.run("larkspur-update-change", .settings(settings)) { [weak self] problem in
            guard let self else { return }
            isSaving = false
            if problem != nil, Self.test == nil { settings = UpdateSettings.now }
            refresh()
            report(tr("That can’t be changed."), problem)
        }
        refresh()
    }
    private func goBack() {
        let alert = Alert(tr("Go back to Larkspur \(state.other)?"), message: tr("The computer uses it from the next start on. Your files stay as they are."))
        alert.button(tr("Go Back")) { [unowned self] in
            Self.run("larkspur-update-change", .goBack) { [weak self] problem in
                if let problem { self?.report(tr("The version before can’t be used."), problem) } else { self?.restart() }
            }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window)
    }
    private func recover() {
        Self.run("larkspur-update-change", .recover) { [weak self] problem in
            if let problem { self?.report(tr("Recovery can’t be started."), problem) } else { self?.restart() }
        }
    }
    /// The menu bar asks first, and lets all apps quit.
    private func restart() {
        Bus.session.call("org.larkspur.Shell", "/org/larkspur/Shell", "org.larkspur.Shell", "AskToRestart") { [weak self] in
            if case .failure(let error) = $0 { self?.report(tr("The computer can’t be restarted from here."), error.message) }
        }
    }
    /// `done` gets what went wrong, or "" if the user changed their mind.
    private static func run(_ name: String, _ request: UpdateRequest?, _ done: @escaping (String?) -> Void) {
        Application.shared.loop.inBackground({ () -> String? in
            let process = Process(), input = Pipe(), errors = Pipe()
            let words = test.map { [$0, name] } ?? ["/usr/bin/pkexec", "/usr/lib/larkspur/bin/" + name]
            (process.executableURL, process.arguments) = (URL(fileURLWithPath: words[0]), Array(words.dropFirst()))
            (process.standardInput, process.standardOutput, process.standardError) = (input, FileHandle.nullDevice, errors)
            do {
                try process.run()
                if let request { try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request)) }
                try input.fileHandleForWriting.close()
            } catch { return tr("This computer has no program for it.") }
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            process.waitUntilExit()
            switch process.terminationStatus {
            case 0: return nil
            case 126: return ""
            default: return text.isEmpty ? tr("The system did not answer.") : Trouble.translated(text)
            }
        }, then: done)
    }

    private static func size(_ bytes: Int64) -> String {
        let locale = Locale(identifier: Language.code)
        if bytes < 1_000_000_000 { let number = max(1, bytes / 1_000_000).formatted(.number.locale(locale)); return tr("\(number) MB") }
        let number = (Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(1)).locale(locale))
        return tr("\(number) GB")
    }
    private static func words(_ seconds: Double) -> String {
        let date = Date(timeIntervalSince1970: seconds), format = DateFormatter()
        (format.timeStyle, format.dateStyle) = (.short, .none)
        let time = format.string(from: date)
        if Calendar.current.isDateInToday(date) { return tr("Last looked today at \(time).") }
        if Calendar.current.isDateInYesterday(date) { return tr("Last looked yesterday at \(time).") }
        format.dateStyle = .medium
        let day = format.string(from: date)
        return tr("Last looked on \(day).")
    }
}
