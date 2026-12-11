import Foundation

public struct LineComparison: Sendable {
    public let localLines: [String]
    public let diskLines: [String]
    public let localChanges: Set<Int>
    public let diskChanges: Set<Int>
    /// The versions differ in more lines than `changedLineLimit`; no lines are marked then.
    public let isLimited: Bool

    /// The line diff is quadratic in the number of differing lines in the worst case.
    public static let changedLineLimit = 5_000

    public init(local: String, disk: String, changedLineLimit: Int = LineComparison.changedLineLimit) {
        localLines = local.components(separatedBy: "\n")
        diskLines = disk.components(separatedBy: "\n")
        let same: (String, String) -> Bool = { $0.utf8.elementsEqual($1.utf8) }
        // Unchanged leading and trailing lines are skipped, so a small edit in a large file stays cheap.
        let shorter = min(localLines.count, diskLines.count)
        var prefix = 0
        while prefix < shorter && same(localLines[prefix], diskLines[prefix]) { prefix += 1 }
        var suffix = 0
        while suffix < shorter - prefix && same(localLines[localLines.count - 1 - suffix], diskLines[diskLines.count - 1 - suffix]) { suffix += 1 }
        let localMiddle = localLines[prefix..<(localLines.count - suffix)]
        let diskMiddle = diskLines[prefix..<(diskLines.count - suffix)]
        guard localMiddle.count + diskMiddle.count <= changedLineLimit else {
            localChanges = []
            diskChanges = []
            isLimited = true
            return
        }
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in Array(diskMiddle).difference(from: Array(localMiddle), by: same) {
            switch change {
            case .remove(let offset, _, _): removed.insert(prefix + offset)
            case .insert(let offset, _, _): inserted.insert(prefix + offset)
            }
        }
        localChanges = removed
        diskChanges = inserted
        isLimited = false
    }

    public func annotatedLocal() -> String { annotated(localLines, changes: localChanges, marker: "−") }
    public func annotatedDisk() -> String { annotated(diskLines, changes: diskChanges, marker: "+") }

    private func annotated(_ lines: [String], changes: Set<Int>, marker: String) -> String {
        lines.enumerated().map { index, line in
            "\(changes.contains(index) ? marker : " ") \(index + 1)  \(line)"
        }.joined(separator: "\n")
    }
}
