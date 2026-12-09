import Foundation
import Testing
@testable import SnapScreenCore

@Suite("AppVersion")
struct AppVersionTests {
    @Test("Reads version and build number from bundle info dictionary and falls back cleanly")
    func readsFromInfoDictionary() {
        let fromDict = AppVersion.from(infoDictionary: [
            "CFBundleShortVersionString": "2.4.1",
            "CFBundleVersion": "42"
        ])
        #expect(fromDict.marketingVersion == "2.4.1")
        #expect(fromDict.buildNumber == "42")
        #expect(fromDict.displayString == "v2.4.1 (42)")
        #expect(fromDict.shortDisplayString == "v2.4.1")

        let fallback = AppVersion.from(infoDictionary: nil)
        #expect(fallback == AppVersion.fallback)
        #expect(AppVersion.parseSemanticVersion(fallback.marketingVersion) != nil)
        #expect(Int(fallback.buildNumber) != nil)
    }

    @Test("Parses semantic versions and bumps patch, minor, and major with build increment")
    func parsesAndBumpsVersions() throws {
        let base = AppVersion(marketingVersion: "1.2.3", buildNumber: "7")

        let patch = try #require(base.bumping(.patch))
        #expect(patch == AppVersion(marketingVersion: "1.2.4", buildNumber: "8"))

        let minor = try #require(base.bumping(.minor))
        #expect(minor == AppVersion(marketingVersion: "1.3.0", buildNumber: "8"))

        let major = try #require(base.bumping(.major))
        #expect(major == AppVersion(marketingVersion: "2.0.0", buildNumber: "8"))

        #expect(AppVersion.parseSemanticVersion("1.2") == nil)
        #expect(AppVersion.parseSemanticVersion("v1.2.3") == nil)
        #expect(AppVersion.parseSemanticVersion("1.-2.3") == nil)
    }
}
