import AppKit
import Security
import XCTest

final class UpdaterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("UpdaterTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try? FileManager.default.removeItem(at: directory)
    }

    private func requirement(_ text: String) throws -> SecRequirement {
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess)
        return try XCTUnwrap(requirement)
    }

    private func zip(_ app: URL, name: String) throws -> URL {
        let archive = directory.appendingPathComponent(name)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", app.path, archive.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)
        return archive
    }

    private func fakeApp(identifier: String, version: String) throws -> URL {
        let app = directory.appendingPathComponent("Source/MacPad.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    private func target() throws -> URL {
        let target = directory.appendingPathComponent("Target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    func testSignedAppleAppPassesSignatureAndGatekeeperOnlyForItsRequirement() throws {
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        XCTAssertNoThrow(try Updater.verify(textEdit, requirement: try requirement("anchor apple and identifier \"com.apple.TextEdit\"")))
        XCTAssertThrowsError(try Updater.verify(textEdit, requirement: try requirement("anchor apple and identifier \"com.nkshub.macpad\""))) {
            guard case UpdateError.invalidSignature = $0 else { return XCTFail("\($0)") }
        }
    }

    func testRejectsChecksumIdentityVersionAndMissingSignature() throws {
        let app = try fakeApp(identifier: "com.nkshub.macpad", version: "9.0.0")
        let archive = try zip(app, name: "MacPad.zip")
        let anyApple = try requirement("anchor apple generic")
        func failure(sha: String? = nil, identifier: String = "com.nkshub.macpad", version: String = "9.0.0") -> Error? {
            do { _ = try Updater.unpack(archive, into: try target(), sha256: sha, identifier: identifier, version: version, requirement: anyApple) }
            catch { return error }
            return nil
        }
        guard case UpdateError.checksumMismatch? = failure(sha: String(repeating: "0", count: 64)) else { return XCTFail() }
        guard case UpdateError.wrongBundle? = failure(identifier: "com.example.other") else { return XCTFail() }
        guard case UpdateError.wrongBundle? = failure(version: "9.0.1") else { return XCTFail() }
        guard case UpdateError.invalidSignature? = failure() else { return XCTFail() }
        let empty = directory.appendingPathComponent("empty.zip")
        try Data("not a zip".utf8).write(to: empty)
        XCTAssertThrowsError(try Updater.unpack(empty, into: try target(), sha256: nil, identifier: "com.nkshub.macpad",
                                                version: "9.0.0", requirement: anyApple)) {
            guard case UpdateError.invalidArchive = $0 else { return XCTFail("\($0)") }
        }
    }

    func testReplaceableLocationRules() throws {
        XCTAssertThrowsError(try Updater.checkReplaceable(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/MacPad.app")))
        let app = try fakeApp(identifier: "com.nkshub.macpad", version: "1.0")
        XCTAssertNoThrow(try Updater.checkReplaceable(app))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.deletingLastPathComponent().path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.deletingLastPathComponent().path) }
        XCTAssertThrowsError(try Updater.checkReplaceable(app)) {
            guard case UpdateError.notWritable = $0 else { return XCTFail("\($0)") }
        }
    }

    /// An ad-hoc signed bundle with its own designated requirement, standing in for a Developer ID build.
    private func signedApp(in folder: String, version: String) throws -> (app: URL, requirement: SecRequirement) {
        let app = directory.appendingPathComponent(folder + "/MacPad.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("MacPad"))
        let info: [String: Any] = ["CFBundleIdentifier": "com.nkshub.macpad", "CFBundleShortVersionString": version,
                                   "CFBundlePackageType": "APPL", "CFBundleExecutable": "MacPad"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", app.path]
        try codesign.run()
        codesign.waitUntilExit()
        XCTAssertEqual(codesign.terminationStatus, 0)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        XCTAssertEqual(SecStaticCodeCreateWithPath(app as CFURL, [], &code), errSecSuccess)
        XCTAssertEqual(SecCodeCopyDesignatedRequirement(try XCTUnwrap(code), [], &requirement), errSecSuccess)
        return (app, try XCTUnwrap(requirement))
    }

    @MainActor
    func testPreparedBundleIsCheckedAgainBeforeReplacingTargetOnQuit() throws {
        _ = NSApplication.shared
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("Session"))
        defer { withExtendedLifetime(app) {} }
        let updater = Updater(app: app)
        let installed = try fakeApp(identifier: "com.nkshub.macpad", version: "0.1.0")
        UserDefaults.standard.removeObject(forKey: "updateFailure")
        defer { UserDefaults.standard.removeObject(forKey: "updateFailure") }
        func prepare(_ folder: String, version: String = "9.0.0", tamper: Bool = false) throws -> URL {
            let (app, requirement) = try signedApp(in: folder, version: version)
            if tamper {
                let handle = try FileHandle(forWritingTo: app.appendingPathComponent("Contents/MacOS/MacPad"))
                try handle.seekToEnd()
                try handle.write(contentsOf: Data("injected".utf8))
                try handle.close()
            }
            updater.prepared = Updater.Prepared(bundle: app, directory: app.deletingLastPathComponent(), requirement: requirement,
                                                identifier: "com.nkshub.macpad", version: "9.0.0")
            return app.deletingLastPathComponent()
        }

        // Changed after verification: refused, the installed app stays.
        let tampered = try prepare("Tampered", tamper: true)
        updater.installPrepared(at: installed)
        XCTAssertNotNil(UserDefaults.standard.string(forKey: "updateFailure"))
        XCTAssertEqual(Updater.info(installed)?.version, "0.1.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tampered.path))

        UserDefaults.standard.removeObject(forKey: "updateFailure")
        updater.relaunch = true
        updater.terminationCancelled()
        XCTAssertFalse(updater.relaunch)
        let staged = try prepare("Staged")
        updater.installPrepared(at: installed)
        XCTAssertNil(updater.prepared)
        XCTAssertNil(UserDefaults.standard.string(forKey: "updateFailure"))
        XCTAssertEqual(Updater.info(installed)?.version, "9.0.0")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("Contents/MacOS/MacPad").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))

        // The same or a newer version is already installed: nothing is replaced and nothing is reported.
        let again = try prepare("Again")
        let before = try FileManager.default.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? NSNumber
        updater.installPrepared(at: installed)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? NSNumber, before)
        XCTAssertNil(UserDefaults.standard.string(forKey: "updateFailure"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.path))
    }

    @MainActor
    func testIdleActionRunsFromTheRunLoopSoNestedLoopsStillDrainTheMainQueue() async throws {
        _ = NSApplication.shared
        // Updater keeps its app unowned, so the test holds it for the whole run.
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("Session"))
        defer { withExtendedLifetime(app) {} }
        let updater = Updater(app: app)
        var drained = false
        var finished = false
        // The download and feed callbacks reach the updater inside main-queue blocks. Quitting from there waited for a
        // session write that finishes on the main queue, which GCD does not drain while one of its blocks is running.
        DispatchQueue.main.async {
            updater.whenIdle {
                DispatchQueue.main.async { drained = true }
                let deadline = Date().addingTimeInterval(2)
                while !drained && Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
                finished = true
            }
        }
        await waitUntil { finished }
        XCTAssertTrue(drained)

        // Control: the same nested loop run directly inside a main-queue block never sees the queued block.
        var seenInside = true
        var controlFinished = false
        DispatchQueue.main.async {
            var inner = false
            DispatchQueue.main.async { inner = true }
            let deadline = Date().addingTimeInterval(0.5)
            while !inner && Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
            seenInside = inner
            controlFinished = true
        }
        await waitUntil { controlFinished }
        XCTAssertFalse(seenInside)
    }

    @MainActor
    func testCancelledQuitKeepsTheUpdateForTheNextQuitWithoutRelaunch() {
        _ = NSApplication.shared
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("Session"))
        app.updater.relaunch = true
        app.lockEditing(true)
        XCTAssertEqual(app.applicationShouldTerminate(NSApp), .terminateCancel)
        XCTAssertFalse(app.updater.relaunch)
        app.lockEditing(false)
    }

    func testSignedButNotNotarizedBundleIsRefusedByGatekeeper() throws {
        let (app, requirement) = try signedApp(in: "AdHoc", version: "9.0.0")
        XCTAssertNoThrow(try Updater.checkSignature(app, requirement: requirement))
        XCTAssertThrowsError(try Updater.verify(app, requirement: requirement)) {
            guard case UpdateError.invalidSignature("Gatekeeper") = $0 else { return XCTFail("\($0)") }
        }
    }

    func testGroupWritableFilesInArchiveAreRefusedAndReleasePageStaysOnGitHub() throws {
        let app = try fakeApp(identifier: "com.nkshub.macpad", version: "9.0.0")
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: app.appendingPathComponent("Contents/Info.plist").path)
        XCTAssertTrue(Updater.hasUnsafeModes(app))
        let archive = try zip(app, name: "Writable.zip")
        XCTAssertThrowsError(try Updater.unpack(archive, into: try target(), sha256: nil, identifier: "com.nkshub.macpad",
                                                version: "9.0.0", requirement: try requirement("anchor apple generic"))) {
            guard case UpdateError.invalidArchive = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(Updater.releasePage(URL(string: "file:///Applications/Calculator.app")!), Updater.releasesPage)
        XCTAssertEqual(Updater.releasePage(URL(string: "https://example.com/x")!), Updater.releasesPage)
        let page = URL(string: "https://github.com/nks-hub/nks-macpad/releases/tag/v9.0.0")!
        XCTAssertEqual(Updater.releasePage(page), page)
    }
}
