import XCTest
import MacPadCore

final class UpdateFeedTests: XCTestCase {
    private func release(tag: String, assets: [String], draft: Bool = false, prerelease: Bool = false, digest: String? = nil) -> Data {
        let list = assets.map { name -> [String: Any] in
            var asset: [String: Any] = ["name": name, "browser_download_url": "https://example.com/" + name]
            if let digest { asset["digest"] = digest }
            return asset
        }
        let object: [String: Any] = ["tag_name": tag, "body": "Fixes", "html_url": "https://example.com/release",
                                     "draft": draft, "prerelease": prerelease, "assets": list]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testNewerReleasePicksAppleSiliconArchiveAndDigest() throws {
        let data = release(tag: "v0.2.0", assets: ["MacPad-0.2.0-arm64-0123456789ab.zip.sha256", "MacPad-0.2.0-arm64-0123456789ab.zip"],
                           digest: "sha256:ABCDEF")
        let found = try XCTUnwrap(UpdateFeed.newerRelease(in: data, than: "0.1.0"))
        XCTAssertEqual(found.version, "0.2.0")
        XCTAssertEqual(found.archiveURL.lastPathComponent, "MacPad-0.2.0-arm64-0123456789ab.zip")
        XCTAssertEqual(found.sha256, "abcdef")
        XCTAssertEqual(found.notes, "Fixes")
        XCTAssertEqual(found.pageURL.absoluteString, "https://example.com/release")
    }

    func testSameOlderDraftPrereleaseAndMissingArchiveAreIgnored() throws {
        let archive = ["MacPad-0.2.0-arm64-0123456789ab.zip"]
        XCTAssertNil(try UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: archive), than: "0.2.0"))
        XCTAssertNil(try UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: archive), than: "0.10.0"))
        XCTAssertNil(try UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: archive, draft: true), than: "0.1.0"))
        XCTAssertNil(try UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: archive, prerelease: true), than: "0.1.0"))
        for assets in [["MacPad-0.2.0-x86_64.zip", "MacPad-0.1.0-arm64-0123456789ab.zip"], ["MacPad-0.2.0-arm64-evil.zip"], []] {
            XCTAssertThrowsError(try UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: assets), than: "0.1.0")) {
                XCTAssertEqual($0 as? UpdateFeedError, .archiveMissing(version: "0.2.0"))
            }
        }
        XCTAssertNil(try XCTUnwrap(UpdateFeed.newerRelease(in: release(tag: "v0.2.0", assets: archive), than: "0.1.0")).sha256)
        XCTAssertThrowsError(try UpdateFeed.newerRelease(in: Data("{}".utf8), than: "0.1.0"))
    }

    func testNumericVersionComparison() {
        XCTAssertTrue(UpdateFeed.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertTrue(UpdateFeed.isNewer("1.0.1", than: "1.0"))
        XCTAssertFalse(UpdateFeed.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateFeed.isNewer("0.9", than: "0.10"))
        XCTAssertFalse(UpdateFeed.isNewer("1.0-beta", than: "0.1"))
        XCTAssertFalse(UpdateFeed.isNewer("", than: "0.1"))
        XCTAssertFalse(UpdateFeed.isNewer("2..0", than: "0.1"))
        XCTAssertFalse(UpdateFeed.isNewer("+2", than: "1"))
        XCTAssertFalse(UpdateFeed.isNewer("2", than: "garbage"))
        XCTAssertFalse(UpdateFeed.isNewer("1\u{301}.0", than: "0.1"))
        XCTAssertFalse(UpdateFeed.isNewer("\u{0663}", than: "0.1"))
    }
}
