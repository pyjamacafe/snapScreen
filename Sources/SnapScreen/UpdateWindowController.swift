import AppKit
import SnapScreenCore
import SwiftUI

@MainActor
final class UpdateWindowController {
    private var window: NSWindow?
    private let updateManager: UpdateManager

    init(updateManager: UpdateManager) {
        self.updateManager = updateManager
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)

        if let window {
            window.center()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let contentView = UpdateSheetView(
            updateManager: updateManager,
            onDismiss: { [weak self] in self?.close() }
        )
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "SnapScreen Updates"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 440, height: 290))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func close() {
        window?.orderOut(nil)
    }
}

private struct UpdateSheetView: View {
    let updateManager: UpdateManager
    let onDismiss: () -> Void
    @State private var copiedQuarantineCommand = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(20)
        .frame(width: 440, height: 290)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text("SnapScreen Updates")
                    .font(.headline)
                Text("Installed: \(AppVersion.current().displayString)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updateManager.state {
        case .idle, .checking:
            VStack(alignment: .center, spacing: 12) {
                Spacer()
                ProgressView()
                Text("Checking GitHub Releases for updates…")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)

        case .upToDate(let currentVersion):
            VStack(alignment: .leading, spacing: 12) {
                Label("You’re up to date!", systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.green)

                Text("SnapScreen v\(currentVersion) is the latest published version.")
                    .foregroundStyle(.secondary)

                Spacer()

                HStack {
                    Button("View Releases") {
                        NSWorkspace.shared.open(UpdateReleaseHelper.releasesPageURL)
                    }
                    Spacer()
                    Button("Done") { onDismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }

        case .available(let info):
            VStack(alignment: .leading, spacing: 10) {
                Text("\(info.title) is available")
                    .font(.title3.weight(.semibold))

                ScrollView {
                    Text(info.releaseNotes.isEmpty ? "No release notes provided." : info.releaseNotes)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Button("Skip") {
                        updateManager.skipVersion(info)
                        onDismiss()
                    }
                    Button("GitHub") {
                        NSWorkspace.shared.open(info.releasePageURL)
                    }
                    Spacer()
                    Button("Later") { onDismiss() }
                    Button(updateManager.canSelfReplaceApp ? "Install & Relaunch" : "Download") {
                        updateManager.downloadAndInstall(info)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }

        case .downloading(let info, let progress, let received, let total):
            VStack(alignment: .leading, spacing: 10) {
                Text("Downloading \(info.title)…")
                    .font(.headline)

                ProgressView(value: progress)
                    .progressViewStyle(.linear)

                Text(formatBytesProgress(received: received, total: total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                HStack {
                    Spacer()
                    Button("Cancel") {
                        updateManager.cancelActiveDownload()
                    }
                }
            }

        case .verifying(let info):
            VStack(alignment: .center, spacing: 12) {
                Spacer()
                ProgressView()
                Text("Verifying SHA-256 checksum for \(info.title)…")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)

        case .installing(let info):
            VStack(alignment: .center, spacing: 12) {
                Spacer()
                ProgressView()
                Text("Installing \(info.title) and relaunching…")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)

        case .readyToInstallDMG(let info, let fileURL, let checksumVerified):
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    checksumVerified ? "Downloaded & Verified" : "Download Ready",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.headline)
                .foregroundStyle(.green)

                Text("Drag SnapScreen.app from \(fileURL.lastPathComponent) into Applications. If macOS blocks launching the ad-hoc signed build, run:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Text(UpdateReleaseHelper.quarantineRepairCommand)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button(copiedQuarantineCommand ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            UpdateReleaseHelper.quarantineRepairCommand,
                            forType: .string
                        )
                        copiedQuarantineCommand = true
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                Spacer()

                HStack {
                    Button("Open \(info.tagName) Installer") {
                        NSWorkspace.shared.open(fileURL)
                    }
                    Spacer()
                    Button("Done") { onDismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }

        case .error(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label("Update Failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)

                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Spacer()

                HStack {
                    Button("View on GitHub") {
                        NSWorkspace.shared.open(UpdateReleaseHelper.releasesPageURL)
                    }
                    Spacer()
                    Button("Retry") {
                        updateManager.checkForUpdates(userInitiated: true)
                    }
                    Button("Close") { onDismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func formatBytesProgress(received: Int64, total: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let receivedStr = formatter.string(fromByteCount: received)
        if total > 0 {
            let totalStr = formatter.string(fromByteCount: total)
            return "\(receivedStr) of \(totalStr)"
        }
        return receivedStr
    }
}
