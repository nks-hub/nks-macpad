import AppKit
import MacPadCore

extension TextEncoding {
    var displayName: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 BOM"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .windows1250: return "Windows-1250"
        }
    }
}

extension TextFormat {
    /// Windows-1250 and BOMless UTF-16 decode almost any bytes, so a rewritten file could load as garbage.
    var isAmbiguous: Bool { encoding == .windows1250 || (!hasBOM && (encoding == .utf16LE || encoding == .utf16BE)) }
}

final class TextDocument: NSDocument {
    let id: UUID
    var text = "" {
        didSet {
            dirtyCache = nil
            utf16Length = (text as NSString).length
            // Reloads replace text of inactive tabs; an out-of-range selection makes every session save fail.
            if NSMaxRange(selection) > utf16Length {
                let location = min(selection.location, utf16Length)
                selection = NSRange(location: location, length: min(selection.length, utf16Length - location))
            }
        }
    }
    private(set) var utf16Length = 0
    var savedText: String? { didSet { dirtyCache = nil } }
    var format = TextFormat() { didSet { dirtyCache = nil } }
    var savedFormat: TextFormat? { didSet { dirtyCache = nil } }
    private var dirtyCache: Bool?
    var stamp: FileStamp?
    var customTitle: String?
    var pinned = false
    var selection = NSRange(location: 0, length: 0)
    var scrollY: Double = 0
    var revision: UInt64 = 0
    var saving = false
    var externalChange = false
    var historyFailure: String?
    /// The session entry of a restored clean tab whose file is still being read.
    var pendingRestore: NoteSnapshot?

    init(id: UUID = UUID()) {
        self.id = id
        super.init()
        undoManager = UndoManager()
    }

    override class var autosavesInPlace: Bool { false }
    override class var autosavesDrafts: Bool { false }
    override var isDocumentEdited: Bool {
        // A file tab that never got its contents has nothing to save; saving it would only empty the file.
        if fileURL != nil && savedText == nil && text.isEmpty { return false }
        if externalChange { return true }
        if let dirtyCache { return dirtyCache }
        let dirty = savedText.map { text.utf8.count != $0.utf8.count || !text.utf8.elementsEqual($0.utf8) || format != savedFormat } ?? !text.isEmpty
        dirtyCache = dirty
        return dirty
    }

    var title: String {
        if let fileURL { return fileURL.lastPathComponent }
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let first = String(text.lazy.drop(while: \.isNewline).prefix(while: { !$0.isNewline }).prefix(48))
        return first.isEmpty ? L("Nová poznámka", "New note") : first
    }

    override func data(ofType typeName: String) throws -> Data {
        try TextFileCodec.encode(text, format: format)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        let decoded = try TextFileCodec.decode(data)
        text = decoded.text
        format = decoded.format
        savedText = text
        savedFormat = format
    }

    func load(_ url: URL, encoding: TextEncoding? = nil) throws {
        apply(try TextFileStore.read(url, encoding: encoding), from: url)
    }

    private func apply(_ loaded: LoadedText, from url: URL) {
        text = loaded.text
        savedText = text
        format = loaded.format
        savedFormat = format
        stamp = loaded.stamp
        externalChange = false
        fileURL = url.resolvingSymlinksInPath().standardizedFileURL
        undoManager?.removeAllActions()
        updateChangeCount(.changeCleared)
        revision &+= 1
    }

    func changed(to value: String) {
        text = value
        revision &+= 1
    }

    func replaceText(in range: Range<String.Index>, with replacement: String) {
        text.replaceSubrange(range, with: replacement)
        revision &+= 1
    }

    func snapshot() -> NoteSnapshot {
        // Storing unmodified files made each session write grow with every open file (1.5 GB for 7 x 106 MB).
        // A file that could not be read at restore has no baseline yet and is read again at the next launch.
        // A file deleted since it was opened keeps its text in the session until the file is back.
        let exists = fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let onDisk = exists && (savedText != nil ? !isDocumentEdited : text.isEmpty)
        return NoteSnapshot(id: id, text: onDisk ? "" : text, savedText: onDisk ? nil : savedText,
                            path: fileURL?.path, format: format, savedFormat: savedFormat,
                            stamp: stamp, title: customTitle, pinned: pinned,
                            selectionLocation: selection.location, selectionLength: selection.length,
                            scrollY: scrollY, textOnDisk: onDisk)
    }

    /// Reads a restored clean file; safe off the main thread.
    static func readForRestore(_ url: URL, snapshot: NoteSnapshot) throws -> LoadedText {
        let loaded = try TextFileStore.read(url, encoding: snapshot.format.encoding)
        // UTF-8 detection only wins with real evidence: UTF-16 text also decodes as UTF-8 with NUL characters.
        if snapshot.format.isAmbiguous, loaded.stamp != snapshot.stamp, let fresh = try? TextFileStore.read(url),
           !fresh.text.contains("\0"), fresh.text.unicodeScalars.contains(where: { !$0.isASCII }) {
            return fresh
        }
        return loaded
    }

    /// Installs the file read for a pending restore. Returns false when nothing changed.
    @discardableResult
    func finishRestore(_ result: Result<LoadedText, Error>, from url: URL) -> Bool {
        guard let snapshot = pendingRestore else { return false }
        pendingRestore = nil
        guard savedText == nil else { return false }
        guard text.isEmpty, case .success(let loaded) = result else {
            // Unreadable, or typed into before the file arrived: saving must not replace the file unseen.
            externalChange = true
            stamp = nil
            return true
        }
        apply(loaded, from: url)
        restoreSelection(snapshot)
        return true
    }

    private func restoreSelection(_ snapshot: NoteSnapshot) {
        let length = (text as NSString).length
        let location = min(max(0, snapshot.selectionLocation), length)
        selection = NSRange(location: location, length: min(max(0, snapshot.selectionLength), length - location))
    }

    convenience init(snapshot: NoteSnapshot, readFile: Bool = true) {
        self.init(id: snapshot.id)
        text = snapshot.text
        savedText = snapshot.savedText
        format = snapshot.format
        savedFormat = snapshot.savedFormat
        fileURL = snapshot.path.map { URL(fileURLWithPath: $0) }
        stamp = snapshot.stamp
        if snapshot.textOnDisk, let fileURL {
            // Nothing unsaved was stored, so a file that is gone or unreadable only gets flagged.
            pendingRestore = snapshot
            if readFile { finishRestore(Result { try Self.readForRestore(fileURL, snapshot: snapshot) }, from: fileURL) }
        }
        customTitle = snapshot.title
        pinned = snapshot.pinned
        restoreSelection(snapshot)
        scrollY = max(0, snapshot.scrollY)
    }
}
