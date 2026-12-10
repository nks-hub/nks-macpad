import AppKit
import XCTest

final class UsabilityTests: XCTestCase {
    private var application: AppDelegate?
    private var directory: URL?

    @MainActor
    private func makeApp() -> AppDelegate {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.directory = directory
        let app = AppDelegate(sessionDirectory: directory)
        application = app
        return app
    }

    @MainActor
    private func finish() {
        application?.editors.forEach { $0.searchWork?.cancel(); $0.window?.orderOut(nil) }
        application = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    @MainActor
    private func note(_ text: String, pinned: Bool = false) -> TextDocument {
        let note = TextDocument()
        note.text = text
        note.savedText = text
        note.savedFormat = note.format
        note.pinned = pinned
        return note
    }

    @MainActor
    func testClosingActiveTabSelectsNeighbourInVisibleTabOrder() async throws {
        let app = makeApp()
        defer { finish() }
        let editor = app.makeWindow()
        let notes = ["one", "two", "three", "four"].map { note($0) }
        let pinned = note("pinned", pinned: true)
        (notes + [pinned]).forEach { editor.addNote($0) }
        editor.select(notes[2].id)
        editor.closeNote(nil)
        await waitUntil { !editor.busyClosing }
        XCTAssertEqual(editor.activeID, notes[3].id)
        editor.closeNote(nil)
        await waitUntil { !editor.busyClosing }
        XCTAssertEqual(editor.activeID, notes[1].id, "Closing the last tab selects the one before it")
        editor.select(pinned.id)
        editor.closeNote(nil)
        await waitUntil { !editor.busyClosing }
        XCTAssertEqual(editor.activeID, notes[0].id, "Pinned tabs come first in tab order")
    }

    @MainActor
    func testArrowKeysAndReturnOpenSearchResultFromField() async throws {
        let app = makeApp()
        defer { finish() }
        let editor = app.makeWindow()
        editor.addNote(note("first needle\nsecond needle"))
        editor.showWindow(nil)
        editor.findAll.stringValue = "needle"
        editor.showSearchAll(nil)
        await waitUntil { editor.results.arrangedSubviews.contains { $0 is NSTextField } }
        let field = try XCTUnwrap(editor.findAll.currentEditor() as? NSTextView)
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(editor.textView?.selectedRange(), NSRange(location: 20, length: 6))
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertTrue(editor.control(editor.findAll, textView: field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(editor.textView?.selectedRange(), NSRange(location: 6, length: 6))
        XCTAssertEqual(editor.results.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }.last,
                       plural(2, cs: ("výsledek", "výsledky", "výsledků"), en: ("result", "results")))
    }

    @MainActor
    func testFileMenuCommandsAreDisabledWhenTheyCannotAct() async throws {
        let app = makeApp()
        defer { finish() }
        let editor = app.makeWindow()
        let draft = note("saved")
        editor.addNote(draft)
        func enabled(_ action: Selector) -> Bool { app.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        XCTAssertFalse(enabled(#selector(AppDelegate.cancelOpening(_:))))
        XCTAssertFalse(enabled(#selector(AppDelegate.reopenClosed(_:))))
        XCTAssertFalse(enabled(#selector(AppDelegate.saveAll(_:))))
        XCTAssertFalse(enabled(#selector(AppDelegate.reopenClosedWindow(_:))))
        draft.changed(to: "edited")
        XCTAssertTrue(enabled(#selector(AppDelegate.saveAll(_:))))
        app.closedFiles.append((URL(fileURLWithPath: "/tmp/closed.txt"), NSRange(location: 0, length: 0)))
        XCTAssertTrue(enabled(#selector(AppDelegate.reopenClosed(_:))))

        let oldRestore = UserDefaults.standard.object(forKey: "restore")
        Preferences.restore = true
        defer { UserDefaults.standard.set(oldRestore, forKey: "restore") }
        editor.showWindow(nil)
        _ = editor.windowShouldClose(try XCTUnwrap(editor.window))
        await waitUntil { !editor.busyClosing }
        XCTAssertEqual(editor.window?.isVisible, false)
        XCTAssertTrue(app.closedWindow === editor)
        XCTAssertTrue(enabled(#selector(AppDelegate.reopenClosedWindow(_:))))
        app.reopenClosedWindow(nil)
        XCTAssertEqual(editor.window?.isVisible, true)
        XCTAssertNil(app.closedWindow)
    }

    @MainActor
    func testCzechCountsUseThreePluralForms() {
        let previous = UserDefaults.standard.object(forKey: "language")
        defer { UserDefaults.standard.set(previous, forKey: "language") }
        UserDefaults.standard.set("cs", forKey: "language")
        let forms = ("znak", "znaky", "znaků")
        XCTAssertEqual([0, 1, 2, 4, 5, 22].map { plural($0, cs: forms, en: ("character", "characters")) },
                       ["0 znaků", "1 znak", "2 znaky", "4 znaky", "5 znaků", "22 znaků"])
        UserDefaults.standard.set("en", forKey: "language")
        XCTAssertEqual(plural(1, cs: forms, en: ("character", "characters")), "1 character")
        XCTAssertEqual(plural(3, cs: forms, en: ("character", "characters")), "3 characters")
    }

    @MainActor
    func testCtrlShortcutsCanBeTurnedOffForMacTextKeys() throws {
        let app = makeApp()
        defer { finish(); UserDefaults.standard.removeObject(forKey: "windowsShortcuts") }
        let editor = app.makeWindow()
        editor.addNote(note("line one"))
        editor.showWindow(nil)
        let view = try XCTUnwrap(editor.textView)
        XCTAssertTrue(editor.window?.makeFirstResponder(view) == true)
        view.setSelectedRange(NSRange(location: 4, length: 0))
        let control = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
            timestamp: 0, windowNumber: editor.window?.windowNumber ?? 0, context: nil,
            characters: "\u{1}", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        Preferences.windowsShortcuts = false
        XCTAssertFalse(view.performKeyEquivalent(with: control))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 0))
        Preferences.windowsShortcuts = true
        XCTAssertTrue(view.performKeyEquivalent(with: control))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 8))
    }

    @MainActor
    func testShortcutRecorderRejectsMenuShortcutsAndOptionOnlyKeys() throws {
        let app = makeApp()
        let oldMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = oldMenu; finish() }
        app.installMenus()
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags, code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code))
        }
        let recorder = ShortcutRecorder(title: "Set", target: nil, action: nil)
        var recorded: [NSEvent] = []
        recorder.recorded = { recorded.append($0) }
        XCTAssertTrue(ShortcutRecorder.usedByMenu(try key("s", .command, code: 1), flags: .command))
        recorder.keyDown(with: try key("s", .command, code: 1))
        recorder.keyDown(with: try key("2", .option, code: 19))
        XCTAssertTrue(recorded.isEmpty)
        recorder.keyDown(with: try key("m", [.control, .option], code: 46))
        XCTAssertEqual(recorded.count, 1)
    }
}
