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

    @MainActor
    func testPreparedBundleReplacesTargetOnQuitAndFailureIsReported() throws {
        _ = NSApplication.shared
        let app = AppDelegate(sessionDirectory: directory.appendingPathComponent("Session"))
        let updater = Updater(app: app)
        let installed = try fakeApp(identifier: "com.nkshub.macpad", version: "0.1.0")
        let staging = directory.appendingPathComponent("Staging", isDirectory: true)
        let update = staging.appendingPathComponent("MacPad.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: update, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: update.appendingPathComponent("marker"))
        UserDefaults.standard.removeObject(forKey: "updateFailure")
        defer { UserDefaults.standard.removeObject(forKey: "updateFailure") }

        updater.prepared = (staging.appendingPathComponent("MacPad.app"), staging)
        updater.relaunch = true
        updater.terminationCancelled()
        XCTAssertFalse(updater.relaunch)
        updater.installPrepared(at: installed)
        XCTAssertNil(updater.prepared)
        XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("Contents/marker")), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.appendingPathComponent("Contents/Info.plist").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertNil(UserDefaults.standard.string(forKey: "updateFailure"))

        let second = directory.appendingPathComponent("Second", isDirectory: true)
        try FileManager.default.createDirectory(at: second.appendingPathComponent("MacPad.app"), withIntermediateDirectories: true)
        updater.prepared = (second.appendingPathComponent("MacPad.app"), second)
        updater.installPrepared(at: directory.appendingPathComponent("Missing/MacPad.app"))
        XCTAssertNotNil(UserDefaults.standard.string(forKey: "updateFailure"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }
}
