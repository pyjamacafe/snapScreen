import AppKit
import CryptoKit
import Foundation
import Observation
import SnapScreenCore

@MainActor
@Observable
final class UpdateManager {
    enum State: Equatable {
        case idle
        case checking
        case upToDate(currentVersion: String)
        case available(ReleaseUpdateInfo)
        case downloading(ReleaseUpdateInfo, progress: Double, bytesReceived: Int64, totalBytes: Int64)
        case verifying(ReleaseUpdateInfo)
        case readyToInstallDMG(ReleaseUpdateInfo, fileURL: URL, checksumVerified: Bool)
        case installing(ReleaseUpdateInfo)
        case error(String)
    }

    private enum Keys {
        static let lastCheckDate = "snapScreen.Update.LastCheckDate"
        static let skippedVersion = "snapScreen.Update.SkippedVersion"
        static let autoCheckEnabled = "snapScreen.Update.AutoCheckEnabled"
    }

    private static let backgroundCheckInterval: TimeInterval = 3600 // 1 hour

    private let defaults: UserDefaults
    private var activeTask: Task<Void, Never>?

    /// Synchronous state flush callback invoked right before spawning the swap helper and calling `exit(0)`.
    var onBeforeQuit: (() -> Void)?

    /// Optional callback invoked when an available update is discovered or cleared (so menus can update badges).
    var onAvailableUpdateChanged: ((ReleaseUpdateInfo?) -> Void)?

    var state: State = .idle {
        didSet {
            switch state {
            case .available(let info):
                availableUpdate = info
            case .idle, .upToDate:
                availableUpdate = nil
            default:
                break
            }
        }
    }

    private(set) var availableUpdate: ReleaseUpdateInfo? {
        didSet {
            if availableUpdate != oldValue {
                onAvailableUpdateChanged?(availableUpdate)
            }
        }
    }

    var autoCheckEnabled: Bool {
        get { defaults.bool(forKey: Keys.autoCheckEnabled) }
        set { defaults.set(newValue, forKey: Keys.autoCheckEnabled) }
    }

    var skippedVersion: String? {
        get { defaults.string(forKey: Keys.skippedVersion) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.skippedVersion)
            } else {
                defaults.removeObject(forKey: Keys.skippedVersion)
            }
        }
    }

    var lastCheckDate: Date? {
        get { defaults.object(forKey: Keys.lastCheckDate) as? Date }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.lastCheckDate)
            } else {
                defaults.removeObject(forKey: Keys.lastCheckDate)
            }
        }
    }

    var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    var canSelfReplaceApp: Bool {
        !isSandboxed && Bundle.main.bundleURL.pathExtension == "app"
    }

    var isAppParentWritable: Bool {
        FileManager.default.isWritableFile(
            atPath: Bundle.main.bundleURL.deletingLastPathComponent().path
        )
    }

    var currentVersionString: String {
        AppVersion.current().marketingVersion
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.autoCheckEnabled: true
        ])
    }

    // MARK: - Check Lifecycle

    /// Rate-limited background launch check; surfaces available update quietly without popups or offline errors.
    func checkForUpdatesOnLaunch() {
        guard autoCheckEnabled else { return }
        if let lastCheck = lastCheckDate,
           Date().timeIntervalSince(lastCheck) < Self.backgroundCheckInterval {
            return
        }
        checkForUpdates(userInitiated: false)
    }

    func checkForUpdates(userInitiated: Bool) {
        activeTask?.cancel()
        if userInitiated {
            state = .checking
        }

        activeTask = Task { [weak self] in
            await self?.performUpdateCheck(userInitiated: userInitiated)
        }
    }

    func skipVersion(_ info: ReleaseUpdateInfo) {
        skippedVersion = info.version.description
        state = .idle
    }

    func cancelActiveDownload() {
        activeTask?.cancel()
        activeTask = nil
        if let existing = availableUpdate {
            state = .available(existing)
        } else {
            state = .idle
        }
    }

    // MARK: - Download, Verify & Install

    func downloadAndInstall(_ info: ReleaseUpdateInfo) {
        activeTask?.cancel()

        let preferZip = canSelfReplaceApp && info.zipAsset != nil
        guard let asset = preferZip ? info.zipAsset : (info.dmgAsset ?? info.zipAsset) else {
            state = .error("No compatible macOS download asset was found in release \(info.tagName).")
            return
        }

        activeTask = Task { [weak self] in
            await self?.performDownloadVerifyAndInstall(
                info: info,
                asset: asset,
                isZipSelfReplace: preferZip && asset.name.lowercased().hasSuffix(".zip")
            )
        }
    }

    // MARK: - Private Network & Staging

    private func performUpdateCheck(userInitiated: Bool) async {
        let current = SemVer(currentVersionString) ?? SemVer(major: 0, minor: 0, patch: 0)
        var request = URLRequest(url: UpdateReleaseHelper.latestReleaseAPIURL)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(
            "\(UpdateReleaseHelper.assetPrefix)-macOS/\(currentVersionString)",
            forHTTPHeaderField: "User-Agent"
        )

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()

            guard let http = response as? HTTPURLResponse else {
                if userInitiated {
                    state = .error("Received an invalid response from GitHub.")
                }
                return
            }

            if http.statusCode == 404 {
                lastCheckDate = Date()
                if userInitiated {
                    state = .upToDate(currentVersion: currentVersionString)
                }
                return
            }

            guard (200..<300).contains(http.statusCode) else {
                if userInitiated {
                    state = .error("GitHub Releases returned HTTP \(http.statusCode).")
                }
                return
            }

            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            lastCheckDate = Date()

            if let updateInfo = UpdateReleaseHelper.evaluateRelease(
                release,
                currentVersion: current,
                skippedVersion: skippedVersion,
                respectSkipped: !userInitiated
            ) {
                state = .available(updateInfo)
            } else if userInitiated {
                state = .upToDate(currentVersion: currentVersionString)
            }
        } catch is CancellationError {
            return
        } catch {
            if userInitiated {
                state = .error("Could not check for updates: \(error.localizedDescription)")
            }
        }
    }

    private func performDownloadVerifyAndInstall(
        info: ReleaseUpdateInfo,
        asset: GitHubAsset,
        isZipSelfReplace: Bool
    ) async {
        let updatesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UpdateReleaseHelper.assetPrefix)Updates", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
        } catch {
            state = .error("Could not create temporary update directory: \(error.localizedDescription)")
            return
        }

        let destURL = updatesDir.appendingPathComponent(asset.name)
        try? FileManager.default.removeItem(at: destURL)

        state = .downloading(info, progress: 0, bytesReceived: 0, totalBytes: asset.size)

        // 1. Stream download to disk while computing SHA-256 incrementally (64 KiB chunks).
        let computedDigest: String
        do {
            computedDigest = try await streamDownloadAndHash(
                url: asset.browserDownloadURL,
                expectedSize: asset.size,
                destinationURL: destURL,
                info: info
            )
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: destURL)
            state = .available(info)
            return
        } catch {
            try? FileManager.default.removeItem(at: destURL)
            state = .error("Download failed: \(error.localizedDescription)")
            return
        }

        // 2. Verify SHA-256 against SHA256SUMS.txt if published with the release.
        state = .verifying(info)
        var checksumVerified = false
        if let checksumAsset = info.checksumAsset {
            do {
                let table = try await fetchChecksumTable(from: checksumAsset.browserDownloadURL)
                guard let expectedDigest = table[asset.name] else {
                    try? FileManager.default.removeItem(at: destURL)
                    state = .error("Checksum entry for \(asset.name) was missing from SHA256SUMS.txt.")
                    return
                }
                guard expectedDigest == computedDigest else {
                    try? FileManager.default.removeItem(at: destURL)
                    state = .error("SHA-256 checksum mismatch for \(asset.name). The downloaded file was deleted for safety.")
                    return
                }
                checksumVerified = true
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: destURL)
                state = .available(info)
                return
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                state = .error("Could not verify SHA-256 checksum: \(error.localizedDescription)")
                return
            }
        }

        // 3. DMG / Sandboxed fallback path
        if !isZipSelfReplace {
            NSWorkspace.shared.open(destURL)
            state = .readyToInstallDMG(info, fileURL: destURL, checksumVerified: checksumVerified)
            return
        }

        // 4. Unpack staged .app with ditto + clear quarantine + fix POSIX executable bits off main actor
        state = .installing(info)
        let stageDir = updatesDir.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
        let stagedAppURL: URL
        do {
            stagedAppURL = try await stageZipArchive(zipURL: destURL, stageDir: stageDir)
        } catch {
            try? FileManager.default.removeItem(at: stageDir)
            try? FileManager.default.removeItem(at: destURL)
            state = .error("Could not extract update archive: \(error.localizedDescription)")
            return
        }

        // 5. Atomic swap & relaunch (writable vs privileged AppleScript)
        do {
            try swapAppAndRelaunch(
                stagedAppURL: stagedAppURL,
                stageDir: stageDir,
                zipURL: destURL
            )
        } catch {
            try? FileManager.default.removeItem(at: stageDir)
            try? FileManager.default.removeItem(at: destURL)
            state = .error(error.localizedDescription)
        }
    }

    private func streamDownloadAndHash(
        url: URL,
        expectedSize: Int64,
        destinationURL: URL,
        info: ReleaseUpdateInfo
    ) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 300
        request.setValue(
            "\(UpdateReleaseHelper.assetPrefix)-macOS/\(currentVersionString)",
            forHTTPHeaderField: "User-Agent"
        )

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "SnapScreen.Update",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Server returned an unexpected download response."]
            )
        }

        let totalBytes = response.expectedContentLength > 0 ? response.expectedContentLength : expectedSize
        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let fileHandle = try FileHandle(forWritingTo: destinationURL)
        defer { try? fileHandle.close() }

        var hasher = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var bytesReceived: Int64 = 0
        var lastProgressUpdate = CFAbsoluteTimeGetCurrent()

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)

            if buffer.count >= 65_536 {
                hasher.update(data: buffer)
                try fileHandle.write(contentsOf: buffer)
                bytesReceived += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)

                let now = CFAbsoluteTimeGetCurrent()
                if now - lastProgressUpdate >= 0.08 {
                    let progress = totalBytes > 0 ? min(1.0, Double(bytesReceived) / Double(totalBytes)) : 0
                    state = .downloading(
                        info,
                        progress: progress,
                        bytesReceived: bytesReceived,
                        totalBytes: totalBytes
                    )
                    lastProgressUpdate = now
                }
            }
        }

        if !buffer.isEmpty {
            hasher.update(data: buffer)
            try fileHandle.write(contentsOf: buffer)
            bytesReceived += Int64(buffer.count)
        }

        state = .downloading(info, progress: 1.0, bytesReceived: bytesReceived, totalBytes: max(totalBytes, bytesReceived))
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func fetchChecksumTable(from url: URL) async throws -> [String: String] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(
            "\(UpdateReleaseHelper.assetPrefix)-macOS/\(currentVersionString)",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "SnapScreen.Update",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to download SHA256SUMS.txt."]
            )
        }
        return UpdateReleaseHelper.parseSHA256Sums(text)
    }

    private func stageZipArchive(zipURL: URL, stageDir: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

            // MUST use ditto to preserve symlinks, resource forks, and bundle metadata.
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-xk", zipURL.path, stageDir.path]
            ditto.standardInput = FileHandle.nullDevice
            ditto.standardOutput = FileHandle.nullDevice
            ditto.standardError = FileHandle.nullDevice
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                throw NSError(
                    domain: "SnapScreen.Update",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "ditto extraction failed (exit \(ditto.terminationStatus))."]
                )
            }

            let items = try fm.contentsOfDirectory(
                at: stageDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            guard let stagedApp = items.first(where: { $0.pathExtension == "app" }) else {
                throw NSError(
                    domain: "SnapScreen.Update",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "No .app bundle found inside the update archive."]
                )
            }

            // Pre-clear Gatekeeper quarantine on staged bundle.
            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-dr", "com.apple.quarantine", stagedApp.path]
            xattr.standardInput = FileHandle.nullDevice
            xattr.standardOutput = FileHandle.nullDevice
            xattr.standardError = FileHandle.nullDevice
            try? xattr.run()
            xattr.waitUntilExit()

            // Restore executable permissions (0o755) on every binary inside Contents/MacOS/.
            let macOSDir = stagedApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
            if let binaries = try? fm.contentsOfDirectory(at: macOSDir, includingPropertiesForKeys: nil) {
                for binary in binaries {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
                }
            }

            return stagedApp
        }.value
    }

    private func swapAppAndRelaunch(
        stagedAppURL: URL,
        stageDir: URL,
        zipURL: URL
    ) throws {
        let currentAppURL = Bundle.main.bundleURL
        let pid = ProcessInfo.processInfo.processIdentifier
        let tccResetSnippet = UpdateReleaseHelper.tccResetShellSnippet()

        if isAppParentWritable {
            // Path A: Writable parent directory — zero password prompts.
            let script = """
            APP="$1"
            NEW_APP="$2"
            STAGE="$3"
            ZIP="$4"
            BACKUP="${APP}.backup.$$"
            while kill -0 \(pid) 2>/dev/null; do sleep 0.15; done
            mv "$APP" "$BACKUP" || exit 1
            if mv "$NEW_APP" "$APP" 2>/dev/null || /usr/bin/ditto "$NEW_APP" "$APP"; then
              rm -rf "$BACKUP"
            else
              mv "$BACKUP" "$APP"
              exit 1
            fi
            /usr/bin/xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
            chmod +x "$APP/Contents/MacOS/"* 2>/dev/null || true
            \(tccResetSnippet)
            sleep 0.2
            /usr/bin/open "$APP"
            rm -rf "$STAGE" "$ZIP"
            """

            onBeforeQuit?()

            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = [
                "-c", script, "update-helper",
                currentAppURL.path,
                stagedAppURL.path,
                stageDir.path,
                zipURL.path
            ]
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            try helper.run()

            exit(0)
        } else {
            // Path B: Parent directory requires administrator privileges.
            let backupPath = "\(currentAppURL.path).backup.\(pid)"
            let appleScriptSource = UpdateReleaseHelper.buildPrivilegedAppleScript(
                appPath: currentAppURL.path,
                backupPath: backupPath,
                newAppPath: stagedAppURL.path,
                stagePath: stageDir.path,
                zipPath: zipURL.path
            )

            onBeforeQuit?()

            var errorDict: NSDictionary?
            guard let script = NSAppleScript(source: appleScriptSource) else {
                throw NSError(
                    domain: "SnapScreen.Update",
                    code: 5,
                    userInfo: [NSLocalizedDescriptionKey: "Could not initialize administrator update script."]
                )
            }
            script.executeAndReturnError(&errorDict)
            if let errorDict {
                let message = (errorDict[NSAppleScript.errorMessage] as? String)
                    ?? "Administrator update was cancelled or failed."
                throw NSError(
                    domain: "SnapScreen.Update",
                    code: 6,
                    userInfo: [NSLocalizedDescriptionKey: message]
                )
            }

            // Run targeted TCC reset and relaunch as the unprivileged logged-in console user.
            let relaunchScript = """
            APP="$1"
            while kill -0 \(pid) 2>/dev/null; do sleep 0.15; done
            \(tccResetSnippet)
            sleep 0.2
            /usr/bin/open "$APP"
            """
            let relaunchHelper = Process()
            relaunchHelper.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunchHelper.arguments = ["-c", relaunchScript, "relaunch-helper", currentAppURL.path]
            relaunchHelper.standardInput = FileHandle.nullDevice
            relaunchHelper.standardOutput = FileHandle.nullDevice
            relaunchHelper.standardError = FileHandle.nullDevice
            try relaunchHelper.run()

            exit(0)
        }
    }
}
