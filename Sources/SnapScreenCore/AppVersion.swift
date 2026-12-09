import Foundation

public enum VersionBumpKind: String, Sendable, CaseIterable {
    case major
    case minor
    case patch
}

public struct AppVersion: Sendable, Equatable, CustomStringConvertible {
    // Synced automatically from root VERSION and BUILD_NUMBER files by scripts/bump-version.sh.
    public static let fallbackMarketingVersion = "1.0.0"
    public static let fallbackBuildNumber = "1"

    public static let fallback = AppVersion(
        marketingVersion: fallbackMarketingVersion,
        buildNumber: fallbackBuildNumber
    )

    public let marketingVersion: String
    public let buildNumber: String

    public init(marketingVersion: String, buildNumber: String) {
        self.marketingVersion = marketingVersion
        self.buildNumber = buildNumber
    }

    public var shortDisplayString: String {
        "v\(marketingVersion)"
    }

    public var displayString: String {
        "v\(marketingVersion) (\(buildNumber))"
    }

    public var description: String {
        displayString
    }

    /// Reads the version from `bundle.infoDictionary`, falling back to compiled `AppVersion.fallback`
    /// when executed outside an `.app` bundle (for example via `swift run`).
    public static func current(bundle: Bundle = .main) -> AppVersion {
        from(infoDictionary: bundle.infoDictionary)
    }

    public static func from(infoDictionary: [String: Any]?) -> AppVersion {
        let marketing = (infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let build = (infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return AppVersion(
            marketingVersion: (marketing?.isEmpty == false) ? marketing! : fallbackMarketingVersion,
            buildNumber: (build?.isEmpty == false) ? build! : fallbackBuildNumber
        )
    }

    public static func parseSemanticVersion(_ version: String) -> (major: Int, minor: Int, patch: Int)? {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]), major >= 0,
              let minor = Int(parts[1]), minor >= 0,
              let patch = Int(parts[2]), patch >= 0 else {
            return nil
        }
        return (major, minor, patch)
    }

    public func bumping(_ kind: VersionBumpKind) -> AppVersion? {
        guard let parsed = Self.parseSemanticVersion(marketingVersion) else { return nil }
        let nextMarketing: String
        switch kind {
        case .major:
            nextMarketing = "\(parsed.major + 1).0.0"
        case .minor:
            nextMarketing = "\(parsed.major).\(parsed.minor + 1).0"
        case .patch:
            nextMarketing = "\(parsed.major).\(parsed.minor).\(parsed.patch + 1)"
        }
        let nextBuild = String((Int(buildNumber) ?? 0) + 1)
        return AppVersion(marketingVersion: nextMarketing, buildNumber: nextBuild)
    }
}
