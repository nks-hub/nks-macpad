import AppKit
import CryptoKit
import MacPadCore
import Security

enum UpdateError: Error {
    case unsignedBuild
    case translocated
    case notWritable
    case download(String)
    case checksumMismatch
    case invalidArchive
    case wrongBundle
    case invalidSignature(String)
}

/// Checks GitHub releases, verifies a downloaded build against the running app's code signature
/// and swaps the bundle when the app quits.
final class Updater: NSObject, NSMenuItemValidation {
    static let defaultFeed = URL(string: "https://api.github.com/repos/nks-hub/nks-macpad/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/nks-hub/nks-macpad/releases")!

    /// A verified update waiting for the app to quit, with what it was verified against.
    struct Prepared {
        let bundle: URL
        let directory: URL
        let requirement: SecRequirement
        let identifier: String
        let version: String
    }
    unowned let app: AppDelegate
    private let session = URLSession(configuration: .ephemeral)
    private var timer: Timer?
    private(set) var busy = false
    var prepared: Prepared?
    /// Whether MacPad should start again after installing the prepared update.
    var relaunch = false

    init(app: AppDelegate) {
        self.app = app
        super.init()
    }

    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    /// The override exists for testing against a local feed; other schemes are ignored.
    private var feedURL: URL {
        guard let custom = UserDefaults.standard.string(forKey: "updateFeedURL").flatMap(URL.init(string:)),
              ["https", "file"].contains(custom.scheme) else { return Self.defaultFeed }
        return custom
    }

    func start() {
        if let failure = UserDefaults.standard.string(forKey: "updateFailure") {
            UserDefaults.standard.removeObject(forKey: "updateFailure")
            app.showError(L("Aktualizaci se nepodařilo nainstalovat. MacPad zůstal v předchozí verzi.\n",
                            "The update could not be installed. MacPad kept the previous version.\n") + failure)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.checkIfDue() }
    }

    func checkIfDue() {
        guard Preferences.autoUpdate, !busy, prepared == nil else { return }
        if let last = Preferences.lastUpdateCheck, Date().timeIntervalSince(last) < 86_400 { return }
        check(userInitiated: false)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        if prepared != nil {
            app.showError(L("Aktualizace je připravená a nainstaluje se při ukončení MacPadu.", "The update is ready and will be installed when MacPad quits."))
            return
        }
        check(userInitiated: true)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { !busy }

    func check(userInitiated: Bool) {
        guard !busy else { return }
        busy = true
        var request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let current = currentVersion
        session.dataTask(with: request) { data, response, error in
            let result = Result { () -> UpdateRelease? in
                if let error { throw error }
                if let http = response as? HTTPURLResponse {
                    // GitHub answers 404 while no release is published.
                    if http.statusCode == 404 { return nil }
                    guard (200..<300).contains(http.statusCode) else { throw UpdateError.download("HTTP \(http.statusCode)") }
                }
                // A release document is a few kB; anything far larger is not a GitHub release.
                guard (data?.count ?? 0) <= 1_000_000 else { throw UpdateError.download("feed too large") }
                return try UpdateFeed.newerRelease(in: data ?? Data(), than: current)
            }
            DispatchQueue.main.async { self.finishCheck(result, userInitiated: userInitiated) }
        }.resume()
    }

    private func finishCheck(_ result: Result<UpdateRelease?, Error>, userInitiated: Bool) {
        busy = false
        switch result {
        case .failure(UpdateFeedError.archiveMissing(let version)):
            if userInitiated {
                app.showError(L("MacPad ", "MacPad ") + version + L(" už vyšel, ale jeho balík zatím není ke stažení. Zkuste to za chvíli.",
                                                                    " is published, but its package is not available yet. Try again later."))
            }
        case .failure(let error):
            if userInitiated { app.showError(L("Kontrola aktualizací selhala: ", "Checking for updates failed: ") + message(error)) }
        case .success(nil):
            Preferences.lastUpdateCheck = Date()
            if userInitiated {
                app.showError(L("Používáte nejnovější verzi MacPadu (", "You are using the latest MacPad (") + currentVersion + ").")
            }
        case .success(let release?):
            Preferences.lastUpdateCheck = Date()
            guard userInitiated || UserDefaults.standard.string(forKey: "skippedUpdateVersion") != release.version else { return }
            if !userInitiated && Preferences.autoInstallUpdates { install(release, interactive: false) }
            else { whenIdle { self.offer(release, userInitiated: userInitiated) } }
        }
    }

    private func offer(_ release: UpdateRelease, userInitiated: Bool) {
        guard !busy, prepared == nil else { return }
        let alert = NSAlert()
        alert.messageText = L("Je k dispozici MacPad ", "MacPad ") + release.version + L("", " is available")
        var detail = L("Nainstalovaná verze: ", "Installed version: ") + currentVersion + "\n"
        detail += Preferences.restore
            ? L("MacPad se po instalaci znovu spustí a obnoví otevřené karty i rozepsané poznámky.",
                "MacPad relaunches after installing and restores open tabs and drafts.")
            : L("Před restartem se MacPad zeptá na uložení změněných poznámek.",
                "Before relaunching, MacPad asks you to save edited notes.")
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { detail += "\n\n" + (notes.count > 800 ? String(notes.prefix(800)) + "…" : notes) }
        alert.informativeText = detail
        alert.addButton(withTitle: L("Nainstalovat a restartovat", "Install and Relaunch"))
        alert.addButton(withTitle: L("Později", "Later"))
        alert.addButton(withTitle: L("Přeskočit tuto verzi", "Skip This Version"))
        if !userInitiated {
            // The prompt can appear while typing; Return must not start an install.
            alert.buttons[0].keyEquivalent = ""
            alert.buttons[1].keyEquivalent = "\r"
        } else {
            alert.buttons[1].keyEquivalent = "\u{1b}"
        }
        switch alert.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: UserDefaults.standard.set(release.version, forKey: "skippedUpdateVersion")
        default: break
        }
    }

    /// Interactive installs quit and relaunch right away; background installs wait for the next quit and say nothing.
    func install(_ release: UpdateRelease, interactive: Bool = true) {
        guard !busy, prepared == nil else { return }
        let requirement: SecRequirement
        do {
            try Self.checkReplaceable(Bundle.main.bundleURL)
            requirement = try Self.runningAppRequirement()
        } catch {
            if interactive { offerManualDownload(release, reason: message(error)) }
            return
        }
        busy = true
        let target = Bundle.main.bundleURL
        let identifier = Bundle.main.bundleIdentifier ?? ""
        session.downloadTask(with: release.archiveURL) { location, response, error in
            // The downloaded file is removed when this handler returns, so it is unpacked here.
            let result = Result { () -> Prepared in
                if let error { throw error }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw UpdateError.download("HTTP \(http.statusCode)")
                }
                guard let location else { throw UpdateError.invalidArchive }
                let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                            appropriateFor: target, create: true)
                do {
                    let bundle = try Self.unpack(location, into: directory, sha256: release.sha256, identifier: identifier,
                                                 version: release.version, requirement: requirement)
                    return Prepared(bundle: bundle, directory: directory, requirement: requirement,
                                    identifier: identifier, version: release.version)
                } catch {
                    try? FileManager.default.removeItem(at: directory)
                    throw error
                }
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let value):
                    self.prepared = value
                    self.relaunch = interactive
                    if interactive { self.quitToInstall() }
                case .failure(let error):
                    if interactive { self.offerManualDownload(release, reason: self.message(error)) }
                }
            }
        }.resume()
    }

    private func quitToInstall() {
        whenIdle {
            guard self.prepared != nil, self.relaunch else { return }
            NSApp.terminate(nil)
        }
    }

    /// Runs the action from the run loop once no dialog, sheet, Save All, opening or saving is in progress.
    /// It must not run inside a main-queue block: terminate's deferred reply waits for session writes that
    /// finish on the main queue, which GCD does not drain while one of its blocks is still executing.
    func whenIdle(_ action: @escaping () -> Void) {
        let busy = NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.attachedSheet != nil }) || app.editingLocked
            || app.pendingOpenCount > 0 || app.editors.contains { $0.notes.contains(where: \.saving) }
        if busy {
            Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.whenIdle(action) }
        } else {
            RunLoop.main.perform(inModes: [.default], block: action)
        }
    }

    /// Quitting was cancelled; the verified update stays ready and is installed at the next quit without relaunching.
    func terminationCancelled() { relaunch = false }

    /// Called from applicationWillTerminate, after every note has been saved or kept for recovery.
    func installPrepared(at target: URL = Bundle.main.bundleURL) {
        guard let prepared else { return }
        self.prepared = nil
        defer { try? FileManager.default.removeItem(at: prepared.directory) }
        // Another copy may have installed the same or a newer version while this update waited for the quit.
        if let installed = Self.info(target)?.version, !UpdateFeed.isNewer(prepared.version, than: installed) { return }
        do {
            // The staged copy sat in a user-writable folder since it was verified, possibly for days.
            try Self.checkSignature(prepared.bundle, requirement: prepared.requirement)
            guard let info = Self.info(prepared.bundle), info.identifier == prepared.identifier, info.version == prepared.version
            else { throw UpdateError.wrongBundle }
            _ = try FileManager.default.replaceItemAt(target, withItemAt: prepared.bundle, backupItemName: nil, options: .usingNewMetadataOnly)
        } catch {
            UserDefaults.standard.set(message(error), forKey: "updateFailure")
            return
        }
        guard relaunch else { return }
        // LaunchServices does not pass our environment on, so a custom notes folder is forwarded explicitly.
        let folder = ProcessInfo.processInfo.environment["MACPAD_SESSION_DIR"].map { ["--env", "MACPAD_SESSION_DIR=" + $0] } ?? []
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "pid=$1; shift; while /bin/kill -0 \"$pid\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$@\"",
                             "relaunch", String(ProcessInfo.processInfo.processIdentifier)] + folder + [target.path]
        try? process.run()
    }

    private func offerManualDownload(_ release: UpdateRelease, reason: String) {
        let alert = NSAlert()
        alert.messageText = L("Aktualizaci nelze nainstalovat automaticky.", "The update cannot be installed automatically.")
        alert.informativeText = reason
        alert.addButton(withTitle: L("Otevřít stránku vydání", "Open Release Page"))
        alert.addButton(withTitle: L("Zavřít", "Close"))
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releasePage(release.pageURL)) }
    }

    /// The feed is not trusted to choose what LaunchServices opens; only GitHub web pages are passed on.
    static func releasePage(_ url: URL) -> URL {
        url.scheme == "https" && url.host == "github.com" ? url : releasesPage
    }

    private func message(_ error: Error) -> String {
        guard let error = error as? UpdateError else { return errorMessage(error) }
        switch error {
        case .unsignedBuild:
            return L("Tato kopie MacPadu není podepsaná vývojářem, proto nelze ověřit původ aktualizace. Stáhněte ji ze stránky vydání.",
                     "This copy of MacPad is not signed by its developer, so the update's origin cannot be verified. Download it from the release page.")
        case .translocated:
            return L("MacPad běží z dočasného umístění. Přesuňte ho do složky Aplikace a spusťte znovu.",
                     "MacPad is running from a temporary location. Move it to the Applications folder and open it again.")
        case .notWritable:
            return L("Do složky s MacPadem nelze zapisovat. Aktualizaci nainstalujte ručně.",
                     "The folder containing MacPad is not writable. Install the update manually.")
        case .download(let detail):
            return L("Stažení selhalo: ", "The download failed: ") + detail
        case .checksumMismatch:
            return L("Stažený soubor neodpovídá kontrolnímu součtu vydání.", "The downloaded file does not match the release checksum.")
        case .invalidArchive:
            return L("Stažený archiv neobsahuje aplikaci MacPad.", "The downloaded archive does not contain the MacPad app.")
        case .wrongBundle:
            return L("Stažená aplikace nemá očekávaný identifikátor nebo verzi.", "The downloaded app has an unexpected identifier or version.")
        case .invalidSignature(let detail):
            return L("Podpis stažené aplikace neodpovídá podpisu MacPadu. ", "The downloaded app is not signed like MacPad. ") + detail
        }
    }

    // MARK: - Verification

    static func checkReplaceable(_ bundle: URL) throws {
        guard !bundle.path.contains("/AppTranslocation/") else { throw UpdateError.translocated }
        let manager = FileManager.default
        guard manager.isWritableFile(atPath: bundle.deletingLastPathComponent().path),
              manager.isWritableFile(atPath: bundle.path) else { throw UpdateError.notWritable }
    }

    /// The designated requirement of the running app; unsigned and ad-hoc builds cannot vouch for an update.
    static func runningAppRequirement() throws -> SecRequirement {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] is String,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement
        else { throw UpdateError.unsignedBuild }
        return requirement
    }

    /// Extracts the archive and returns the app inside it after checking checksum, identity, version, signature and Gatekeeper.
    static func unpack(_ archive: URL, into directory: URL, sha256: String?, identifier: String, version: String,
                       requirement: SecRequirement) throws -> URL {
        let size = (try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 200_000_000 else { throw UpdateError.invalidArchive }
        if let sha256 {
            let digest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
            guard digest.map({ String(format: "%02x", $0) }).joined() == sha256 else { throw UpdateError.checksumMismatch }
        }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, directory.path]
        try ditto.run()
        ditto.waitUntilExit()
        let apps = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "app" } ?? []
        guard ditto.terminationStatus == 0, apps.count == 1, let app = apps.first, !hasUnsafeModes(app) else { throw UpdateError.invalidArchive }
        guard let info = info(app), info.identifier == identifier, info.version == version else { throw UpdateError.wrongBundle }
        try verify(app, requirement: requirement)
        return app
    }

    /// Read from disk each time: Bundle caches Info.plist per path, which would hide a bundle replaced at that path.
    static func info(_ app: URL) -> (identifier: String, version: String)? {
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let identifier = plist["CFBundleIdentifier"] as? String,
              let version = plist["CFBundleShortVersionString"] as? String else { return nil }
        return (identifier, version)
    }

    /// Signatures do not cover file modes, so a re-zipped genuine build could install group- or world-writable files.
    static func hasUnsafeModes(_ app: URL) -> Bool {
        let manager = FileManager.default
        let paths = [app.path] + ((manager.enumerator(atPath: app.path)?.allObjects as? [String]) ?? []).map { app.path + "/" + $0 }
        return paths.contains { path in
            let mode = (try? manager.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
            let link = (try? manager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeSymbolicLink
            return !link && mode & 0o7022 != 0
        }
    }

    static func verify(_ app: URL, requirement: SecRequirement) throws {
        try checkSignature(app, requirement: requirement)
        // SecAssessment is not exported to Swift; spctl runs the same Gatekeeper check, including notarization.
        let gatekeeper = Process()
        gatekeeper.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        gatekeeper.arguments = ["--assess", "--type", "execute", app.path]
        gatekeeper.standardOutput = FileHandle.nullDevice
        gatekeeper.standardError = FileHandle.nullDevice
        try gatekeeper.run()
        gatekeeper.waitUntilExit()
        guard gatekeeper.terminationStatus == 0 else { throw UpdateError.invalidSignature("Gatekeeper") }
    }

    static func checkSignature(_ app: URL, requirement: SecRequirement) throws {
        var code: SecStaticCode?
        var failure: Unmanaged<CFError>?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw UpdateError.invalidSignature("")
        }
        guard SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &failure) == errSecSuccess else {
            throw UpdateError.invalidSignature(failure.map { ($0.takeRetainedValue() as Error).localizedDescription } ?? "")
        }
    }
}
