import XCTest
import MacPadCore

final class LineComparisonTests: XCTestCase {
    func testInsertedAndRemovedCzechLinesKeepUnchangedLines() {
        let value = LineComparison(local: "společný\nstarý\nřádek\n", disk: "společný\nnový\nřádek\nnavíc\n")
        XCTAssertEqual(value.localChanges, [1])
        XCTAssertEqual(value.diskChanges, [1, 3])
        XCTAssertEqual(value.annotatedLocal(), "  1  společný\n− 2  starý\n  3  řádek\n  4  ")
        XCTAssertEqual(value.annotatedDisk(), "  1  společný\n+ 2  nový\n  3  řádek\n+ 4  navíc\n  5  ")
    }

    func testLargeFilesDiffOnlyTheChangedMiddleAndStopAtTheLimit() {
        let lines = (0..<200_000).map { "řádek \($0)" }
        var edited = lines
        edited[150_000] = "změněno"
        let started = Date()
        let small = LineComparison(local: lines.joined(separator: "\n"), disk: edited.joined(separator: "\n"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertFalse(small.isLimited)
        XCTAssertEqual(small.localChanges, [150_000])
        XCTAssertEqual(small.diskChanges, [150_000])
        let other = (0..<6_000).map { "jiný \($0)" }.joined(separator: "\n")
        let large = LineComparison(local: lines.prefix(6_000).joined(separator: "\n"), disk: other)
        XCTAssertTrue(large.isLimited)
        XCTAssertTrue(large.localChanges.isEmpty && large.diskChanges.isEmpty)
    }

    func testDifferentUnicodeBytesAndFinalNewlineAreVisible() {
        let value = LineComparison(local: "é\n", disk: "e\u{301}")
        XCTAssertEqual(value.localChanges, [0, 1])
        XCTAssertEqual(value.diskChanges, [0])
        XCTAssertEqual(LineComparison(local: "", disk: "").localChanges, [])
    }
}
