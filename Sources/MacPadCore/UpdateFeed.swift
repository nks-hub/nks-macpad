import Foundation

/// A published release that is newer than the running app and has an Apple Silicon archive.
public struct UpdateRelease: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let pageURL: URL
    public let archiveURL: URL
    /// Lowercase hex SHA-256 of the archive when the feed provides one.
    public let sha256: String?
}

/// Reads the GitHub "latest release" document produced by `scripts/release.sh` uploads.
public enum UpdateFeed {
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let digest: String?
        }
        let tag_name: String
        let body: String?
        let html_url: URL
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    /// Returns nil when the release is not newer than `current` or has no matching archive.
    public static func newerRelease(in data: Data, than current: String) throws -> UpdateRelease? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.draft != true, release.prerelease != true else { return nil }
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard isNewer(version, than: current),
              let asset = release.assets.first(where: { $0.name.hasPrefix("MacPad-\(version)-arm64") && $0.name.hasSuffix(".zip") })
        else { return nil }
        let digest = asset.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)).lowercased() : nil }
        return UpdateRelease(version: version, notes: release.body ?? "", pageURL: release.html_url,
                             archiveURL: asset.browser_download_url, sha256: digest)
    }

    /// Compares dotted numeric versions such as 0.10.1; any other form is never newer.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = components(candidate), let b = components(current) else { return false }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        // Byte check: a Character range also admits digits with combining marks, which Int() rejects.
        guard !parts.isEmpty, parts.count <= 4,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.count < 9 && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        return parts.compactMap { Int($0) }
    }
}
