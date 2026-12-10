import XCTest

extension XCTestCase {
    /// Polls every 10 ms on the main actor; XCTNSPredicateExpectation re-checks about once a second from a GCD thread.
    @MainActor
    func waitUntil(timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
                   _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Condition not met within \(timeout) s", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
