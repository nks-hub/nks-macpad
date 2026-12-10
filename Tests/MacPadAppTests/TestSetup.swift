import Foundation

/// Principal class of the test bundle, created before the first test.
final class TestSetup: NSObject {
    override init() {
        // On macOS 27 orderOut starts _NSWindowTransformAnimation on a GCD thread that never finishes in xctest,
        // which is not an active app. About 60 closed test windows exhausted the 64-thread pool and stalled all
        // later background work, including XCTNSPredicateExpectation.
        UserDefaults.standard.setVolatileDomain(["NSAutomaticWindowAnimationsEnabled": false], forName: UserDefaults.argumentDomain)
        super.init()
    }
}
