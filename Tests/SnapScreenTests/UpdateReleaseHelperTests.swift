import Foundation
import Testing
@testable import SnapScreenCore

@Suite("UpdateReleaseHelper & SemVer")
struct UpdateReleaseHelperTests {
    @Test("Orders SemVer with v/V prefix, 2-part versions, prerelease < release, and +build metadata")
    func semVerOrdering() throws {
        let v10 = try #require(SemVer("v1.0"))
        let v100 = try #require(SemVer("V1.0.0+build.42"))
        let v100Beta = try #require(SemVer("1.0.0-beta.1"))
        let v100Beta2 = try #require(SemVer("1.0.0-beta.2"))
        let v100Beta10 = try #require(SemVer("1.0.0-beta.10"))
        let v101 = try #require(SemVer("v1.0.1"))
        let v120 = try #require(SemVer("1.2"))
        let v200 = try #require(SemVer("2"))

        #expect(v10 == v100)
        #expect(v100Beta < v100Beta2)
        #expect(v100Beta2 < v100Beta10)
        #expect(v100Beta10 < v100)
        #expect(v100 < v101)
        #expect(v101 < v120)
        #expect(v120 < v200)

        #expect(SemVer("") == nil)
        #expect(SemVer("v1.2.3.4") == nil)
        #expect(SemVer("1.2.3-") == nil)
        #expect(SemVer("abc") == nil)
    }

    @Test("Parses SHA256SUMS.txt with double spaces, tabs, *binary prefix, upper/lower hex, ignoring invalid digests")
    func parseSHA256Sums() {
        let validA = String(repeating: "a", count: 64)
        let validUpper = String(repeating: "F", count: 64)
        let validTab = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let shortHex = String(repeating: "b", count: 63)
        let nonHex = String(repeating: "g", count: 64)

        let manifest = """
        # Comment line
        \(validA)  SnapScreen-1.1.0-macOS-arm64.zip
        \(validUpper) *SnapScreen-1.1.0-macOS-arm64.dmg
        \(validTab)\t./SnapScreen-tab.zip
        \(shortHex)  too-short.zip
        \(nonHex)  not-hex.zip
        malformed-line-without-separator
        """

        let parsed = UpdateReleaseHelper.parseSHA256Sums(manifest)
        #expect(parsed.count == 3)
        #expect(parsed["SnapScreen-1.1.0-macOS-arm64.zip"] == validA)
        #expect(parsed["SnapScreen-1.1.0-macOS-arm64.dmg"] == validUpper.lowercased())
        #expect(parsed["SnapScreen-tab.zip"] == validTab)
        #expect(parsed["too-short.zip"] == nil)
        #expect(parsed["not-hex.zip"] == nil)
    }

    @Test("Selects macOS DMG/ZIP and SHA256SUMS.txt while ignoring iOS/IPA assets")
    func selectMacAssets() {
        let base = URL(string: "https://github.com/pyjamacafe/snapScreen/releases/download/v1.1.0/")!
        let assets: [GitHubAsset] = [
            GitHubAsset(name: "SnapScreen-1.1.0-iOS.ipa", browserDownloadURL: base.appendingPathComponent("SnapScreen-1.1.0-iOS.ipa"), size: 100),
            GitHubAsset(name: "SnapScreen-1.1.0-iOS.zip", browserDownloadURL: base.appendingPathComponent("SnapScreen-1.1.0-iOS.zip"), size: 100),
            GitHubAsset(name: "SnapScreen-1.1.0-macOS-arm64.dmg", browserDownloadURL: base.appendingPathComponent("SnapScreen-1.1.0-macOS-arm64.dmg"), size: 200),
            GitHubAsset(name: "SnapScreen-1.1.0-macOS-arm64.zip", browserDownloadURL: base.appendingPathComponent("SnapScreen-1.1.0-macOS-arm64.zip"), size: 180),
            GitHubAsset(name: "SHA256SUMS.txt", browserDownloadURL: base.appendingPathComponent("SHA256SUMS.txt"), size: 50)
        ]

        let selected = UpdateReleaseHelper.selectMacAssets(from: assets)
        #expect(selected.dmg?.name == "SnapScreen-1.1.0-macOS-arm64.dmg")
        #expect(selected.zip?.name == "SnapScreen-1.1.0-macOS-arm64.zip")
        #expect(selected.checksums?.name == "SHA256SUMS.txt")
    }

    @Test("Evaluates releases: skips drafts, prereleases, older versions, and skipped versions")
    func evaluateRelease() throws {
        let url = URL(string: "https://github.com/pyjamacafe/snapScreen/releases/tag/v1.2.0")!
        let current = try #require(SemVer("1.1.0"))

        let draft = GitHubRelease(tagName: "v1.2.0", htmlURL: url, draft: true, prerelease: false, assets: [])
        #expect(UpdateReleaseHelper.evaluateRelease(draft, currentVersion: current) == nil)

        let pre = GitHubRelease(tagName: "v1.2.0-rc.1", htmlURL: url, draft: false, prerelease: true, assets: [])
        #expect(UpdateReleaseHelper.evaluateRelease(pre, currentVersion: current) == nil)

        let same = GitHubRelease(tagName: "v1.1.0", htmlURL: url, draft: false, prerelease: false, assets: [])
        #expect(UpdateReleaseHelper.evaluateRelease(same, currentVersion: current) == nil)

        let newer = GitHubRelease(tagName: "v1.2.0", name: "SnapScreen 1.2.0", body: "Notes", htmlURL: url, assets: [])
        let evaluated = try #require(UpdateReleaseHelper.evaluateRelease(newer, currentVersion: current))
        #expect(evaluated.version == SemVer(major: 1, minor: 2, patch: 0))

        // Respects skippedVersion in background checks, ignores it when user-initiated
        #expect(
            UpdateReleaseHelper.evaluateRelease(
                newer,
                currentVersion: current,
                skippedVersion: "1.2.0",
                respectSkipped: true
            ) == nil
        )
        #expect(
            UpdateReleaseHelper.evaluateRelease(
                newer,
                currentVersion: current,
                skippedVersion: "1.2.0",
                respectSkipped: false
            ) != nil
        )
    }

    @Test("Quotes spaces and apostrophes safely in privileged AppleScript swap path and resets only ScreenCapture TCC")
    func shellQuotingAndTCCSnippet() {
        let quoted = UpdateReleaseHelper.shQuote("/Users/O'Connor/My Apps/Snap Screen.app")
        #expect(quoted == "'/Users/O'\\''Connor/My Apps/Snap Screen.app'")

        let appleScript = UpdateReleaseHelper.buildPrivilegedAppleScript(
            appPath: "/Users/O'Connor/My Apps/Snap Screen.app",
            backupPath: "/Users/O'Connor/My Apps/Snap Screen.app.backup.12",
            newAppPath: "/tmp/stage dir/Snap Screen.app",
            stagePath: "/tmp/stage dir",
            zipPath: "/tmp/Snap's Update.zip"
        )
        #expect(appleScript.hasPrefix("do shell script \""))
        #expect(appleScript.hasSuffix("\" with administrator privileges"))
        #expect(appleScript.contains("O'\\\\''Connor"))
        #expect(appleScript.contains("/usr/bin/ditto"))
        #expect(appleScript.contains("com.apple.quarantine"))

        let tcc = UpdateReleaseHelper.tccResetShellSnippet()
        #expect(tcc == "/usr/bin/tccutil reset 'ScreenCapture' 'com.snapscreen.app' 2>/dev/null || true")
        #expect(!tcc.contains("All"))
    }
}
