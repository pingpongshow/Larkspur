import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct AppBundleTests {
    let folder: String = {
        let path = NSTemporaryDirectory() + "bundles-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }()
    @discardableResult
    private func make(_ name: String, _ info: [String: Any], program: String? = "Linux-\(AppBundle.processor)/run", in place: String = "") throws -> String {
        let app = folder + "/" + place + name + ".app", files = FileManager.default
        try files.createDirectory(atPath: app + "/Contents/Resources", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
        if let program {
            let path = app + "/Contents/" + program
            try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            files.createFile(atPath: path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        }
        return app
    }

    @Test func whatIsInIt() throws {
        let path = try make("Notes & More", ["CFBundleIdentifier": "com.example.notes", "CFBundleName": "Notes", "CFBundleExecutable": "run", "CFBundleShortVersionString": "2.1",
                                             "CFBundleDocumentTypes": [["CFBundleTypeName": "Note", "CFBundleTypeExtensions": ["note"]], ["CFBundleTypeMIMETypes": ["text/plain"]]],
                                             "CFBundleURLTypes": [["CFBundleURLSchemes": ["notes"]]]])
        FileManager.default.createFile(atPath: path + "/Contents/Resources/Icon.svg", contents: Data())
        let app = try #require(AppBundle(path)), entry = try #require(app.entry)
        #expect((app.id, app.name, app.version) == ("com.example.notes", "Notes", "2.1"))
        #expect(app.icon == path + "/Contents/Resources/Icon.svg")
        #expect(app.kinds { $0 == "a.txt" ? "text/plain" : nil } == ["application/x-com-example-notes-note", "text/plain", "x-scheme-handler/notes"])
        #expect(entry.arguments(files: ["/a b"]) == ["\(path)/Contents/Linux-\(AppBundle.processor)/run", "file:///a%20b"])
        #expect((entry.bundle, entry.windowClass, app.trouble) == (path, "run", nil))
        let file = try #require(FileEntry(path))
        #expect((file.isApp, file.isFolder, file.title, file.kind) == (true, false, "Notes & More", "App"))
        // Any other folder is just that.
        try FileManager.default.createDirectory(atPath: folder + "/Empty.app", withIntermediateDirectories: true)
        #expect(FileEntry(folder + "/Empty.app")?.isFolder == true)
    }
    /// What a stranger writes must not become a command or a line of its own.
    @Test func hostileDescriptions() throws {
        let path = try make("a\"`$x%f b", ["CFBundleIdentifier": "../../evil", "CFBundleName": "Nice\nExec=rm -rf /\n\u{202E}gpj", "CFBundleExecutable": "run",
                                          "CFBundleDocumentTypes": [["CFBundleTypeExtensions": ["a;b", "x/y", "ok"], "CFBundleTypeMIMETypes": ["text/plain;\nExec=no", "a/b"]]]])
        let app = try #require(AppBundle(path)), entry = try #require(app.entry)
        #expect(!app.id.contains("/") && !app.id.hasPrefix("."))
        #expect(entry.name == "Nice Exec=rm -rf /  gpj")
        #expect(entry.arguments() == ["\(path)/Contents/Linux-\(AppBundle.processor)/run"])
        #expect(app.documents == [.init(name: "", endings: ["ok"], kinds: ["a/b"])])
        // The program cannot be outside either.
        let outside = try make("Outside", ["CFBundleExecutable": "../../../bin/sh"])
        #expect(AppBundle(outside)?.program == .failure(.noProgram))
    }
    @Test func whyItCannotRun() throws {
        // Where Darling opens it, it opens; elsewhere it is said why not.
        let darwin = try #require(AppBundle(try make("Darwin", ["CFBundleExecutable": "run"], program: "MacOS/run")))
        if let opener = AppBundle.darwinOpener {
            #expect(darwin.program == .success(opener) && darwin.trouble == nil)
            #expect(darwin.entry?.arguments() == [opener, "--executable", "run", folder + "/Darwin.app"])
        } else {
            #expect(darwin.trouble?.contains("another system") == true && darwin.darwinProgram == nil)
        }
        #expect(AppBundle(try make("Other", ["CFBundleExecutable": "run"], program: "Linux-m68k/run"))?.trouble?.contains("processor") == true)
        #expect(AppBundle(try make("None", [:], program: nil))?.trouble?.contains("damaged") == true)
        try Data("nonsense".utf8).write(to: URL(fileURLWithPath: try make("Broken", [:]) + "/Contents/Info.plist"))
        #expect(AppBundle(folder + "/Broken.app") == nil)
    }
    @Test func registering() throws {
        try make("One", ["CFBundleIdentifier": "com.example.one", "CFBundleExecutable": "run", "CFBundleDocumentTypes": [["CFBundleTypeName": "One <document>", "CFBundleTypeExtensions": ["onedoc"]]]], in: "Apps/")
        try make("Copy", ["CFBundleIdentifier": "com.example.one", "CFBundleExecutable": "run"], in: "Own/")
        let target = folder + "/apps"
        let found = LaunchService.find([], in: [folder + "/Apps", folder + "/Own", folder + "/None"])
        #expect(found.apps.map(\.name) == ["One"] && !found.isWaiting)
        #expect(LaunchService.write(found.apps, to: target))
        #expect(!LaunchService.write(found.apps, to: target)) // Nothing new.
        let entry = try #require(DesktopEntry(contentsOf: target + "/applications/com.example.one.desktop"))
        #expect(entry.name == "One")
        #expect(try String(contentsOfFile: target + "/applications/mimeinfo.cache", encoding: .utf8).contains("application/x-com-example-one-onedoc=com.example.one.desktop;"))
        let kinds = FileKinds(roots: [target + "/mime"])
        #expect(kinds.kind(ofFileNamed: "x.onedoc") == "application/x-com-example-one-onedoc")
        #expect(kinds.description(ofFileNamed: "x.onedoc") == "One <document>")
        // It goes, and so does all that was known of it.
        #expect(LaunchService.write([], to: target))
        #expect(DesktopEntry(contentsOf: target + "/applications/com.example.one.desktop") == nil)
        #expect(FileKinds(roots: [target + "/mime"]).kind(ofFileNamed: "x.onedoc") == nil)
    }
    @Test func whatIsNew() throws {
        let path = try make("New", ["CFBundleIdentifier": "com.example.new", "CFBundleExecutable": "run"]), app = try #require(AppBundle(path))
        let entry = try #require(app.entry), before = try #require(KnownApps.stranger(entry))
        try FileManager.default.moveItem(atPath: path, toPath: folder + "/Moved.app")
        let moved = try #require(AppBundle(folder + "/Moved.app"))
        #expect(moved.fingerprint == before)
        usleep(20000) // The clock of a disk is not that exact.
        // Another program, even one of the same size and date.
        let program = try moved.program.get(), date = try FileManager.default.attributesOfItem(atPath: program)[.modificationDate] as! Date
        try Data("#!/bin/ls\n".utf8).write(to: URL(fileURLWithPath: program))
        try FileManager.default.setAttributes([.modificationDate: date, .posixPermissions: 0o755], ofItemAtPath: program)
        #expect(moved.fingerprint != before)
    }
    @Test func whereAppsAre() throws {
        func entry(_ more: String) throws -> DesktopEntry { try #require(DesktopEntry.parse("[Desktop Entry]\nName=A\nExec=a\n" + more, id: "a", languages: [])) }
        #expect(AppsFolder.place(of: try entry("Categories=Network;WebBrowser;\n")) == AppsFolder.path)
        #expect(AppsFolder.place(of: try entry("Categories=System;TerminalEmulator;\n")) == AppsFolder.utilities)
        #expect(AppsFolder.place(of: try entry("X-Larkspur-Folder=Utilities\n")) == AppsFolder.utilities)
        #expect(try entry("OnlyShowIn=GNOME;\n").isHidden)
        #expect(try !entry("OnlyShowIn=GNOME;Larkspur;\n").isHidden)
    }
}
