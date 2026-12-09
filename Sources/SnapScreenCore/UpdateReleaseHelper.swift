import Foundation

public struct SemVer: Comparable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        if let prerelease, !prerelease.isEmpty {
            self.prerelease = prerelease
        } else {
            self.prerelease = nil
        }
    }

    /// Parses semantic versions such as `"1.2.3"`, `"v1.2.3"`, `"V1.2"`, `"1.2.3-beta.1+42"`.
    public init?(_ raw: String) {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        if working.hasPrefix("v") || working.hasPrefix("V") {
            working.removeFirst()
        }

        // Strip +build metadata
        if let plusIndex = working.firstIndex(of: "+") {
            working = String(working[..<plusIndex])
        }

        // Extract optional -prerelease
        var prereleasePart: String?
        if let dashIndex = working.firstIndex(of: "-") {
            let suffix = String(working[working.index(after: dashIndex)...])
            guard !suffix.isEmpty else { return nil }
            prereleasePart = suffix
            working = String(working[..<dashIndex])
        }

        let parts = working.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }

        guard let major = Int(parts[0]), major >= 0 else { return nil }
        let minor: Int
        if parts.count >= 2 {
            guard let parsed = Int(parts[1]), parsed >= 0 else { return nil }
            minor = parsed
        } else {
            minor = 0
        }
        let patch: Int
        if parts.count == 3 {
            guard let parsed = Int(parts[2]), parsed >= 0 else { return nil }
            patch = parsed
        } else {
            patch = 0
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleasePart
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        if let prerelease {
            return "\(core)-\(prerelease)"
        }
        return core
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            // Prerelease always sorts before the corresponding stable release.
            return true
        case (nil, _?):
            return false
        case let (lPre?, rPre?):
            return comparePrerelease(lPre, rPre) < 0
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Int {
        let lParts = lhs.split(separator: ".")
        let rParts = rhs.split(separator: ".")
        let count = min(lParts.count, rParts.count)

        for index in 0..<count {
            let lToken = String(lParts[index])
            let rToken = String(rParts[index])
            if lToken == rToken { continue }

            switch (Int(lToken), Int(rToken)) {
            case let (lNum?, rNum?):
                return lNum < rNum ? -1 : 1
            case (_?, nil):
                return -1
            case (nil, _?):
                return 1
            case (nil, nil):
                return lToken < rToken ? -1 : 1
            }
        }

        if lParts.count == rParts.count { return 0 }
        return lParts.count < rParts.count ? -1 : 1
    }
}

public struct GitHubAsset: Codable, Sendable, Equatable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }

    public init(name: String, browserDownloadURL: URL, size: Int64) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }
}

public struct GitHubRelease: Codable, Sendable, Equatable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlURL: URL
    public let draft: Bool
    public let prerelease: Bool
    public let publishedAt: String?
    public let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }

    public init(
        tagName: String,
        name: String? = nil,
        body: String? = nil,
        htmlURL: URL,
        draft: Bool = false,
        prerelease: Bool = false,
        publishedAt: String? = nil,
        assets: [GitHubAsset]
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.publishedAt = publishedAt
        self.assets = assets
    }
}

public struct ReleaseUpdateInfo: Sendable, Equatable {
    public let version: SemVer
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let releasePageURL: URL
    public let zipAsset: GitHubAsset?
    public let dmgAsset: GitHubAsset?
    public let checksumAsset: GitHubAsset?

    public init(
        version: SemVer,
        tagName: String,
        title: String,
        releaseNotes: String,
        releasePageURL: URL,
        zipAsset: GitHubAsset?,
        dmgAsset: GitHubAsset?,
        checksumAsset: GitHubAsset?
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.releasePageURL = releasePageURL
        self.zipAsset = zipAsset
        self.dmgAsset = dmgAsset
        self.checksumAsset = checksumAsset
    }
}

public enum UpdateReleaseHelper {
    public static let owner = "pyjamacafe"
    public static let repo = "snapScreen"
    public static let appName = "SnapScreen"
    public static let assetPrefix = "SnapScreen"
    public static let bundleIdentifier = "com.snapscreen.app"
    public static let tccServices: [String] = ["ScreenCapture"]

    public static let latestReleaseAPIURL = URL(
        string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
    )!
    public static let releasesPageURL = URL(
        string: "https://github.com/\(owner)/\(repo)/releases"
    )!

    public static var quarantineRepairCommand: String {
        "xattr -dr com.apple.quarantine \"/Applications/\(appName).app\""
    }

    /// Selects macOS `.dmg`, `.zip`, and `SHA256SUMS.txt` assets from a GitHub Release,
    /// preferring explicit `macos` assets and ignoring `.ipa` / `ios` archives.
    public static func selectMacAssets(
        from assets: [GitHubAsset]
    ) -> (dmg: GitHubAsset?, zip: GitHubAsset?, checksums: GitHubAsset?) {
        let nonIOSAssets = assets.filter { asset in
            let lower = asset.name.lowercased()
            if lower.hasSuffix(".ipa") { return false }
            if lower.contains("ios") && !lower.contains("macos") { return false }
            return true
        }

        let dmg = nonIOSAssets.first {
            let lower = $0.name.lowercased()
            return lower.contains("macos") && lower.hasSuffix(".dmg")
        } ?? nonIOSAssets.first {
            $0.name.lowercased().hasSuffix(".dmg")
        }

        let zip = nonIOSAssets.first {
            let lower = $0.name.lowercased()
            return lower.contains("macos") && lower.hasSuffix(".zip")
        } ?? nonIOSAssets.first {
            $0.name.lowercased().hasSuffix(".zip")
        }

        let checksums = assets.first {
            $0.name.lowercased() == "sha256sums.txt"
        } ?? assets.first {
            $0.name.lowercased().contains("sha256")
        }

        return (dmg: dmg, zip: zip, checksums: checksums)
    }

    /// Parses GNU `sha256sum` / BSD `shasum -a 256` checksum manifests (`<64-hex>  [*]<filename>`).
    /// Returns a `[filename: lowercaseHexDigest]` map, ignoring blank lines and invalid digests.
    public static func parseSHA256Sums(_ contents: String) -> [String: String] {
        var result: [String: String] = [:]

        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            guard let separatorIndex = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }

            let digest = String(line[..<separatorIndex]).lowercased()
            guard isValidSHA256Hex(digest) else { continue }

            var filename = String(line[separatorIndex...]).trimmingCharacters(in: .whitespaces)
            if filename.hasPrefix("*") {
                filename.removeFirst()
            }
            // Strip optional leading ./ path prefix produced by some generators
            if filename.hasPrefix("./") {
                filename.removeFirst(2)
            }
            guard !filename.isEmpty else { continue }

            result[filename] = digest
        }

        return result
    }

    public static func isValidSHA256Hex(_ string: String) -> Bool {
        guard string.count == 64 else { return false }
        for scalar in string.unicodeScalars {
            let v = scalar.value
            let isDigit = (48...57).contains(v)
            let isLowerHex = (97...102).contains(v)
            let isUpperHex = (65...70).contains(v)
            if !(isDigit || isLowerHex || isUpperHex) {
                return false
            }
        }
        return true
    }

    /// Evaluates a GitHub Release against the installed `currentVersion`, returning `ReleaseUpdateInfo`
    /// only when the release is published (non-draft, non-prerelease) and strictly newer.
    public static func evaluateRelease(
        _ release: GitHubRelease,
        currentVersion: SemVer,
        skippedVersion: String? = nil,
        respectSkipped: Bool = false
    ) -> ReleaseUpdateInfo? {
        guard !release.draft, !release.prerelease else { return nil }
        guard let releaseVersion = SemVer(release.tagName) else { return nil }
        guard releaseVersion > currentVersion else { return nil }

        if respectSkipped, let skippedVersion,
           let skippedSemVer = SemVer(skippedVersion),
           skippedSemVer == releaseVersion {
            return nil
        }

        let selected = selectMacAssets(from: release.assets)
        let title = (release.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "SnapScreen \(releaseVersion.description)"

        return ReleaseUpdateInfo(
            version: releaseVersion,
            tagName: release.tagName,
            title: title,
            releaseNotes: release.body ?? "",
            releasePageURL: release.htmlURL,
            zipAsset: selected.zip,
            dmgAsset: selected.dmg,
            checksumAsset: selected.checksums
        )
    }

    /// Strict POSIX single-quote escaping safe for spaces, quotes, `$`, backticks, and apostrophes.
    public static func shQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escapes a shell command string for embedding inside an AppleScript double-quoted string literal.
    public static func escapeForAppleScript(_ command: String) -> String {
        command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Generates targeted per-service `tccutil reset` commands (never `tccutil reset All`).
    public static func tccResetShellSnippet(
        bundleID: String = bundleIdentifier,
        services: [String] = tccServices
    ) -> String {
        guard !services.isEmpty else { return "" }
        let quotedBundle = shQuote(bundleID)
        return services.map { service in
            "/usr/bin/tccutil reset \(shQuote(service)) \(quotedBundle) 2>/dev/null || true"
        }.joined(separator: "\n")
    }

    /// Builds the atomic swap shell command for the privileged AppleScript path
    /// (excludes TCC reset so TCC runs unprivileged as the logged-in console user in the relaunch helper).
    public static func buildPrivilegedSwapCommand(
        appPath: String,
        backupPath: String,
        newAppPath: String,
        stagePath: String,
        zipPath: String
    ) -> String {
        let appQ = shQuote(appPath)
        let backupQ = shQuote(backupPath)
        let newQ = shQuote(newAppPath)
        let stageQ = shQuote(stagePath)
        let zipQ = shQuote(zipPath)
        let macOSDirQ = shQuote(appPath + "/Contents/MacOS")

        return "mv \(appQ) \(backupQ) && ((mv \(newQ) \(appQ) 2>/dev/null || /usr/bin/ditto \(newQ) \(appQ)) && rm -rf \(backupQ) || (mv \(backupQ) \(appQ); exit 1)) && (/usr/bin/xattr -dr com.apple.quarantine \(appQ) 2>/dev/null || true) && (chmod +x \(macOSDirQ)/* 2>/dev/null || true) && rm -rf \(stageQ) \(zipQ)"
    }

    /// Builds the complete AppleScript source invoking `do shell script ... with administrator privileges`.
    public static func buildPrivilegedAppleScript(
        appPath: String,
        backupPath: String,
        newAppPath: String,
        stagePath: String,
        zipPath: String
    ) -> String {
        let cmd = buildPrivilegedSwapCommand(
            appPath: appPath,
            backupPath: backupPath,
            newAppPath: newAppPath,
            stagePath: stagePath,
            zipPath: zipPath
        )
        return "do shell script \"\(escapeForAppleScript(cmd))\" with administrator privileges"
    }
}
