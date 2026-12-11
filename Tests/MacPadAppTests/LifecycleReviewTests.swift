import AppKit
import XCTest
import MacPadCore

final class LifecycleReviewTests: XCTestCase {
    @MainActor
    func testClosedFileLimitAndReopeningPreserveIdentityAndCursor() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        defer { editor.window?.orderOut(nil) }
        var files: [URL] = []
        for index in 0..<22 {
            let url = directory.appendingPathComponent("note-\(index).txt")
            try Data("A😀BCD".utf8).write(to: url)
            files.append(url)
            let note = TextDocument()
            try note.load(url)
            editor.addNote(note, replacingEmpty: true)
            editor.textView?.setSelectedRange(NSRange(location: 1, length: 2))
            editor.closeNote(nil)
            await waitUntil(timeout: 3) { !editor.busyClosing }
        }
        XCTAssertEqual(app.closedFiles.map(\.0), Array(files.suffix(20)))
        app.reopenClosed(nil)
        await waitUntil(timeout: 3) { app.pendingOpenCount == 0 }
        let note = try XCTUnwrap(editor.active)
        XCTAssertEqual(note.fileURL?.lastPathComponent, files.last?.lastPathComponent)
        XCTAssertEqual(editor.textView?.selectedRange(), NSRange(location: 1, length: 2))
        editor.textView?.insertText("edited", replacementRange: NSRange(location: 0, length: 0))
        let editedText = note.text
        app.closedFiles.append((try XCTUnwrap(files.last), NSRange(location: 0, length: 0)))
        app.reopenClosed(nil)
        await waitUntil(timeout: 3) { app.pendingOpenCount == 0 }
        XCTAssertTrue(editor.active === note)
        XCTAssertEqual(editor.notes.count, 1)
        XCTAssertEqual(note.text, editedText)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(files.last), encoding: .utf8), "A😀BCD")
        app.clearRecent(nil)
        XCTAssertTrue(app.closedFiles.isEmpty)
        XCTAssertTrue(NSDocumentController.shared.recentDocumentURLs.isEmpty)
    }

    @MainActor
    func testClosingInactiveTabPersistsRemovalBehindOlderSnapshot() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("closed.txt")
        try Data("closed content".utf8).write(to: file)
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        let closed = TextDocument()
        try closed.load(file)
        editor.addNote(closed)
        let active = TextDocument()
        editor.addNote(active)
        let gate = DispatchSemaphore(value: 0)
        app.diskQueue.async { gate.wait() }
        app.flushSession()
        let sender = NSMenuItem()
        sender.representedObject = closed.id
        editor.closeNote(sender)
        XCTAssertTrue(editor.busyClosing)
        gate.signal()
        await waitUntil(timeout: 5) { !editor.busyClosing }
        let recovered = try app.sessionStore.load()
        XCTAssertFalse(recovered?.windows.flatMap(\.notes).contains { $0.id == closed.id } ?? true)
        XCTAssertEqual(editor.activeID, active.id)
    }

    @MainActor
    func testRepeatedFlushRequestsUseLatestSnapshot() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = AppDelegate(sessionDirectory: directory)
        let editor = app.makeWindow()
        let note = TextDocument()
        editor.addNote(note)
        let gate = DispatchSemaphore(value: 0)
        app.diskQueue.async { gate.wait() }
        let completed = expectation(description: "Every waiter sees the latest snapshot")
        completed.expectedFulfillmentCount = 20
        for index in 0..<20 {
            note.changed(to: "Revision \(index)")
            app.changed()
            app.flushSession { ok in XCTAssertTrue(ok); completed.fulfill() }
            XCTAssertTrue(app.sessionWriteInFlight)
        }
        gate.signal()
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertFalse(app.sessionWriteInFlight)
        XCTAssertEqual(try app.sessionStore.load()?.windows.first?.notes.first?.text, "Revision 19")
    }

    @MainActor
    func testCancelledOpenSkipsQueuedReadsAndAllowsNextFile() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("small.txt")
        try Data("new request".utf8).write(to: url)
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        app.readQueue.isSuspended = true
        app.open([directory.appendingPathComponent("missing-1.txt"), directory.appendingPathComponent("missing-2.txt")])
        app.cancelOpening(nil)
        app.open([url])
        let finished = expectation(description: "New open completed after cancellation")
        app.readQueue.addBarrierBlock { DispatchQueue.main.async { finished.fulfill() } }
        app.readQueue.isSuspended = false
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(app.pendingOpenCount, 0)
        XCTAssertEqual(app.editors.flatMap(\.notes).filter { $0.fileURL != nil }.map(\.text), ["new request"])
        app.editors.forEach { $0.window?.orderOut(nil) }
    }

    @MainActor
    func testSaveAllPreventsDiscardingQueuedDocument() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        let first = TextDocument()
        let second = TextDocument()
        for (index, note) in [first, second].enumerated() {
            let url = directory.appendingPathComponent("file-\(index).txt")
            try Data("old".utf8).write(to: url)
            try note.load(url)
            note.changed(to: "new \(index)")
            editor.addNote(note)
        }
        let gate = DispatchSemaphore(value: 0)
        app.diskQueue.async { gate.wait() }
        app.saveAll(nil)
        XCTAssertTrue(app.editingLocked)
        editor.closeNote(nil)
        XCTAssertTrue(editor.notes.contains { $0 === second })
        gate.signal()
        await waitUntil(timeout: 5) { !app.editingLocked }
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("file-1.txt")), "new 1")
        XCTAssertFalse(second.isDocumentEdited)
    }

    @MainActor
    func testReloadingShorterFileInBackgroundTabKeepsSessionSaving() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("long.txt")
        try Data(String(repeating: "a", count: 1000).utf8).write(to: file)
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        let background = TextDocument()
        try background.load(file)
        background.selection = NSRange(location: 900, length: 5)
        editor.addNote(background)
        editor.addNote(TextDocument())
        XCTAssertNotEqual(editor.activeID, background.id)
        try Data("short".utf8).write(to: file)
        try background.load(file, encoding: background.format.encoding)
        editor.reload(background)
        let saved = expectation(description: "Session saved")
        app.changed()
        app.flushSession { ok in XCTAssertTrue(ok); saved.fulfill() }
        await fulfillment(of: [saved], timeout: 5)
        XCTAssertEqual(background.selection, NSRange(location: 5, length: 0))
        XCTAssertEqual(try app.sessionStore.load()?.windows.flatMap(\.notes).first { $0.id == background.id }?.selectionLocation, 5)
    }

    @MainActor
    func testWindows1250NoteIsNotSilentlyReloadedAsUTF8() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("legacy.txt")
        try TextFileCodec.encode("Příliš", format: TextFormat(encoding: .windows1250, lineEnding: .lf)).write(to: file)
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        let note = TextDocument()
        try note.load(file, encoding: .windows1250)
        editor.addNote(note)
        // These UTF-8 bytes also decode as Windows-1250 ("PĹ™Ă­liĹˇ").
        try Data("Příliš".utf8).write(to: file)
        editor.checkExternalChanges()
        await waitUntil(timeout: 5) { note.externalChange }
        XCTAssertEqual(note.text, "Příliš")
        XCTAssertEqual(note.format.encoding, .windows1250)
    }

    @MainActor
    func testUnmodifiedFileIsRestoredFromDiskNotFromSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("clean.txt")
        try Data("first line\nsecond line".utf8).write(to: file)
        let note = TextDocument()
        try note.load(file)
        note.selection = NSRange(location: 11, length: 6)
        let snapshot = note.snapshot()
        XCTAssertTrue(snapshot.textOnDisk)
        XCTAssertEqual(snapshot.text, "")
        XCTAssertNil(snapshot.savedText)

        let restored = TextDocument(snapshot: snapshot)
        XCTAssertEqual(restored.text, "first line\nsecond line")
        XCTAssertFalse(restored.isDocumentEdited)
        XCTAssertEqual(restored.selection, NSRange(location: 11, length: 6))

        note.changed(to: "edited")
        XCTAssertFalse(note.snapshot().textOnDisk)
        try FileManager.default.removeItem(at: file)
        let missing = TextDocument(snapshot: snapshot)
        XCTAssertTrue(missing.externalChange)
    }

    @MainActor
    func testFileUnreadableAtRestoreLoadsWhenBackAndNeverOverwritesIt() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("away.txt")
        let parked = directory.appendingPathComponent("parked.txt")
        try Data("original text".utf8).write(to: file)
        let note = TextDocument()
        try note.load(file)
        let snapshot = note.snapshot()
        try FileManager.default.moveItem(at: file, to: parked)

        let restored = TextDocument(snapshot: snapshot)
        let typed = TextDocument(snapshot: snapshot)
        XCTAssertTrue(restored.externalChange)
        XCTAssertNil(restored.stamp)
        XCTAssertFalse(restored.isDocumentEdited, "An empty tab without its file has nothing to save")
        XCTAssertFalse(restored.snapshot().textOnDisk)
        try FileManager.default.moveItem(at: parked, to: file)

        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        editor.addNote(restored)
        // A second app keeps the typed tab out of the "open in another tab" check, so Save reaches the file.
        let other = AppDelegate(sessionDirectory: directory.appendingPathComponent("other"))
        let otherEditor = other.makeWindow()
        otherEditor.addNote(typed)
        typed.changed(to: "x")
        editor.checkExternalChanges()
        otherEditor.checkExternalChanges()
        await waitUntil(timeout: 5) { restored.text == "original text" && typed.externalChange }
        XCTAssertFalse(restored.externalChange)
        XCTAssertFalse(restored.isDocumentEdited)

        var alerts = 0
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
            if let modal = NSApp.modalWindow {
                alerts += 1
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
                modal.orderOut(nil)
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        let saved = expectation(description: "Save refused")
        other.save(typed) { ok in XCTAssertFalse(ok); saved.fulfill() }
        await fulfillment(of: [saved], timeout: 5)
        XCTAssertEqual(alerts, 1)
        XCTAssertEqual(try String(contentsOf: file), "original text")
        XCTAssertTrue(typed.isDocumentEdited)
        app.editors.forEach { $0.window?.orderOut(nil) }
        other.editors.forEach { $0.window?.orderOut(nil) }
    }

    @MainActor
    func testAmbiguousEncodingIsDetectedAgainWhenFileChangedWhileClosed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("legacy.txt")
        try TextFileCodec.encode("Příliš", format: TextFormat(encoding: .windows1250, lineEnding: .lf)).write(to: file)
        let note = TextDocument()
        try note.load(file, encoding: .windows1250)
        let snapshot = note.snapshot()
        XCTAssertEqual(TextDocument(snapshot: snapshot).text, "Příliš")
        try Data("Příliš".utf8).write(to: file)
        let restored = TextDocument(snapshot: snapshot)
        XCTAssertEqual(restored.text, "Příliš")
        XCTAssertEqual(restored.format.encoding, .utf8)
        XCTAssertFalse(restored.isDocumentEdited)
    }

    @MainActor
    func testBOMlessUTF16ChangedWhileClosedIsNotReadAsUTF8WithNULs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("utf16.txt")
        let format = TextFormat(encoding: .utf16LE, lineEnding: .lf)
        try TextFileCodec.encode("hello", format: format).write(to: file)
        let note = TextDocument()
        try note.load(file, encoding: .utf16LE)
        let snapshot = note.snapshot()
        try TextFileCodec.encode("hellx", format: format).write(to: file)
        let restored = TextDocument(snapshot: snapshot)
        XCTAssertEqual(restored.text, "hellx")
        XCTAssertEqual(restored.format.encoding, .utf16LE)
    }

    @MainActor
    func testRestoredFileIsReadLaterAndTypingBeforeItArrivesIsProtected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("later.txt")
        try Data("first line\nsecond line".utf8).write(to: file)
        let note = TextDocument()
        try note.load(file)
        note.selection = NSRange(location: 11, length: 6)
        let snapshot = note.snapshot()

        let pending = TextDocument(snapshot: snapshot, readFile: false)
        XCTAssertNotNil(pending.pendingRestore)
        XCTAssertEqual(pending.text, "")
        XCTAssertFalse(pending.isDocumentEdited)
        XCTAssertTrue(pending.snapshot().textOnDisk, "Quitting before the read finishes keeps the file reference")
        XCTAssertTrue(pending.finishRestore(Result { try TextDocument.readForRestore(file, snapshot: snapshot) }, from: file))
        XCTAssertEqual(pending.text, "first line\nsecond line")
        XCTAssertEqual(pending.selection, NSRange(location: 11, length: 6))
        XCTAssertFalse(pending.isDocumentEdited)
        XCTAssertFalse(pending.finishRestore(.failure(CocoaError(.fileReadUnknown)), from: file))

        let typed = TextDocument(snapshot: snapshot, readFile: false)
        typed.changed(to: "typed first")
        typed.finishRestore(Result { try TextDocument.readForRestore(file, snapshot: snapshot) }, from: file)
        XCTAssertEqual(typed.text, "typed first")
        XCTAssertTrue(typed.externalChange)
        XCTAssertNil(typed.stamp)
    }

    @MainActor
    func testSaveRefusesAPathReplacedBySymlink() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("note.txt")
        let other = directory.appendingPathComponent("other.txt")
        try Data("same".utf8).write(to: file)
        try Data("same".utf8).write(to: other)
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("session"))
        let editor = app.makeWindow()
        let note = TextDocument()
        try note.load(file)
        editor.addNote(note)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        note.changed(to: "edited")
        var alerts = 0
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
            if let modal = NSApp.modalWindow {
                alerts += 1
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
                modal.orderOut(nil)
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate(); editor.window?.orderOut(nil) }
        var saved: Bool?
        app.save(note) { saved = $0 }
        await waitUntil { saved != nil }
        XCTAssertEqual(saved, false)
        XCTAssertEqual(alerts, 1)
        XCTAssertEqual(try String(contentsOf: other), "same")
    }

    @MainActor
    func testDeletedFileKeepsItsTextInTheSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("gone.txt")
        try Data("only copy".utf8).write(to: file)
        let note = TextDocument()
        try note.load(file)
        XCTAssertTrue(note.snapshot().textOnDisk)
        try FileManager.default.removeItem(at: file)
        let snapshot = note.snapshot()
        XCTAssertFalse(snapshot.textOnDisk)
        XCTAssertEqual(snapshot.text, "only copy")
        XCTAssertEqual(TextDocument(snapshot: snapshot).text, "only copy")
    }

    @MainActor
    func testSessionIsNotWrittenAfterRecoveryFailedAtLaunch() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldRestore = UserDefaults.standard.object(forKey: "restore")
        Preferences.restore = true
        defer { UserDefaults.standard.set(oldRestore, forKey: "restore") }
        let app = AppDelegate(sessionDirectory: directory)
        let editor = app.makeWindow()
        let note = TextDocument()
        note.text = "new draft"
        editor.addNote(note)
        app.sessionWritesBlocked = true
        var result: Bool?
        app.flushSession { result = $0 }
        XCTAssertEqual(result, false)
        XCTAssertNil(try app.sessionStore.load())
        app.sessionWritesBlocked = false
        app.flushSession { result = $0 }
        await waitUntil { result == true }
        XCTAssertEqual(try app.sessionStore.load()?.windows.first?.notes.first?.text, "new draft")
    }

    @MainActor
    func testDirtyCacheInvalidatesForContentFormatAndSavedBaseline() {
        let note = TextDocument()
        note.text = "é"
        note.savedText = note.text
        note.savedFormat = note.format
        XCTAssertFalse(note.isDocumentEdited)
        note.text = "e\u{301}"
        XCTAssertTrue(note.isDocumentEdited)
        note.savedText = note.text
        XCTAssertFalse(note.isDocumentEdited)
        note.format.lineEnding = .lf
        XCTAssertTrue(note.isDocumentEdited)
        note.savedFormat = note.format
        XCTAssertFalse(note.isDocumentEdited)
    }
}
