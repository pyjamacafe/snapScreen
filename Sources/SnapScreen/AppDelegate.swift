import AppKit
import Foundation
import ServiceManagement
import SnapScreenCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let hotKeyManager = HotKeyManager()
    private let overlayController = SelectionOverlayController()
    private let scrollCaptureController = ScrollCaptureController()
    private let preferences = Preferences.shared
    private let permissionsManager = PermissionsManager.shared
    private let updateManager = UpdateManager()
    private lazy var updateWindowController = UpdateWindowController(updateManager: updateManager)

    private var lastCapture: CapturedScreenshot?
    private var hotKeyErrorMessage: String?
    private var iconResetWorkItem: DispatchWorkItem?
    private var isCapturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusMenu.delegate = self
        if !preferences.hideMenubarIcon {
            showStatusItem()
        }
        registerGlobalHotKey()
        configureUpdaterAndPermissions()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if preferences.hideMenubarIcon || statusItem == nil {
            preferences.hideMenubarIcon = false
            showStatusItem()
            DispatchQueue.main.async { [weak self] in
                self?.statusItem?.button?.performClick(nil)
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        overlayController.cancel()
        scrollCaptureController.cancel()
    }

    private func configureUpdaterAndPermissions() {
        updateManager.onBeforeQuit = { [weak self] in
            self?.prepareForUpdateQuit()
        }
        updateManager.onAvailableUpdateChanged = { [weak self] _ in
            self?.rebuildMenu()
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let permissionStatus = await self.permissionsManager.handleLaunchPermissionCheck()
            if permissionStatus == .clearedStalePermission {
                self.presentStalePermissionClearedAlert()
            }
            self.rebuildMenu()
            self.updateManager.checkForUpdatesOnLaunch()
        }
    }

    /// Synchronously flushes preferences & state right before the updater swaps the bundle and exits.
    private func prepareForUpdateQuit() {
        permissionsManager.markPendingPostUpdateCheck()
        UserDefaults.standard.synchronize()
        hotKeyManager.unregister()
        overlayController.cancel()
        scrollCaptureController.cancel()
    }

    // MARK: - Status Bar Setup

    private func showStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        setStatusIcon(systemName: "camera.viewfinder", description: "SnapScreen")
        item.menu = statusMenu
        rebuildMenu()
    }

    private func hideStatusItem() {
        iconResetWorkItem?.cancel()
        iconResetWorkItem = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func setStatusIcon(systemName: String, description: String) {
        guard let button = statusItem?.button else { return }
        if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: description) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = "Snap"
        }
        button.toolTip = "SnapScreen \(AppVersion.current().displayString) — Press ⌘⇧X to capture"
    }

    private func flashSuccessIcon() {
        guard statusItem != nil else { return }
        iconResetWorkItem?.cancel()
        setStatusIcon(systemName: "checkmark.circle.fill", description: "Screenshot copied")

        let workItem = DispatchWorkItem { [weak self] in
            self?.setStatusIcon(systemName: "camera.viewfinder", description: "SnapScreen")
        }
        iconResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    // MARK: - Global Hotkey

    private func registerGlobalHotKey() {
        do {
            try hotKeyManager.registerCmdShiftX { [weak self] in
                self?.startAreaCapture()
            }
            hotKeyErrorMessage = nil
        } catch {
            hotKeyErrorMessage = error.localizedDescription
            NSLog("SnapScreen hotkey registration failed: %@", error.localizedDescription)
        }
    }

    // MARK: - Menu Construction

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        statusMenu.removeAllItems()

        if let update = updateManager.availableUpdate {
            let updateBannerItem = NSMenuItem(
                title: "Update Available: v\(update.version.description)…",
                action: #selector(showAvailableUpdateClicked),
                keyEquivalent: ""
            )
            updateBannerItem.target = self
            updateBannerItem.image = NSImage(
                systemSymbolName: "arrow.down.circle.fill",
                accessibilityDescription: nil
            )
            statusMenu.addItem(updateBannerItem)
            statusMenu.addItem(.separator())
        }

        let captureItem = NSMenuItem(
            title: "Capture Area",
            action: #selector(captureAreaClicked),
            keyEquivalent: "x"
        )
        captureItem.keyEquivalentModifierMask = [.command, .shift]
        captureItem.target = self
        captureItem.image = NSImage(systemSymbolName: "crop", accessibilityDescription: nil)
        statusMenu.addItem(captureItem)

        if let hotKeyErrorMessage {
            let warningItem = NSMenuItem(
                title: "Shortcut ⌘⇧X unavailable",
                action: nil,
                keyEquivalent: ""
            )
            warningItem.toolTip = hotKeyErrorMessage
            warningItem.isEnabled = false
            statusMenu.addItem(warningItem)
        }

        if !ScreenCaptureService.hasScreenRecordingPermission {
            statusMenu.addItem(.separator())
            let permissionItem = NSMenuItem(
                title: "Grant Screen Recording Permission…",
                action: #selector(requestPermissionClicked),
                keyEquivalent: ""
            )
            permissionItem.target = self
            permissionItem.image = NSImage(
                systemSymbolName: "exclamationmark.shield",
                accessibilityDescription: nil
            )
            statusMenu.addItem(permissionItem)
        }

        if let lastCapture {
            statusMenu.addItem(.separator())

            let infoItem = NSMenuItem(
                title: "Last Capture: \(lastCapture.pixelWidth) × \(lastCapture.pixelHeight) px",
                action: nil,
                keyEquivalent: ""
            )
            infoItem.isEnabled = false
            statusMenu.addItem(infoItem)

            let recopyItem = NSMenuItem(
                title: "Copy Last Capture Again",
                action: #selector(copyLastCaptureClicked),
                keyEquivalent: ""
            )
            recopyItem.target = self
            statusMenu.addItem(recopyItem)

            let saveItem = NSMenuItem(
                title: "Save Last Capture As…",
                action: #selector(saveLastCaptureClicked),
                keyEquivalent: ""
            )
            saveItem.target = self
            statusMenu.addItem(saveItem)
        }

        statusMenu.addItem(.separator())

        let soundItem = NSMenuItem(
            title: "Play Capture Sound",
            action: #selector(toggleCaptureSoundClicked),
            keyEquivalent: ""
        )
        soundItem.target = self
        soundItem.state = preferences.playCaptureSound ? .on : .off
        statusMenu.addItem(soundItem)

        if Bundle.main.bundleURL.pathExtension == "app" {
            let launchAtLoginItem = NSMenuItem(
                title: "Launch at Login",
                action: #selector(toggleLaunchAtLoginClicked),
                keyEquivalent: ""
            )
            launchAtLoginItem.target = self
            launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
            statusMenu.addItem(launchAtLoginItem)
        }

        let hideIconItem = NSMenuItem(
            title: "Hide Menubar Icon…",
            action: #selector(hideMenubarIconClicked),
            keyEquivalent: ""
        )
        hideIconItem.target = self
        statusMenu.addItem(hideIconItem)

        statusMenu.addItem(.separator())

        let checkUpdatesItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(checkForUpdatesClicked),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        statusMenu.addItem(checkUpdatesItem)

        let autoCheckItem = NSMenuItem(
            title: "Automatically Check for Updates",
            action: #selector(toggleAutoCheckUpdatesClicked),
            keyEquivalent: ""
        )
        autoCheckItem.target = self
        autoCheckItem.state = updateManager.autoCheckEnabled ? .on : .off
        statusMenu.addItem(autoCheckItem)

        let resetPermItem = NSMenuItem(
            title: "Reset Screen Recording Permission…",
            action: #selector(resetPermissionsClicked),
            keyEquivalent: ""
        )
        resetPermItem.target = self
        statusMenu.addItem(resetPermItem)

        statusMenu.addItem(.separator())

        let versionItem = NSMenuItem(
            title: "SnapScreen \(AppVersion.current().displayString)",
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        statusMenu.addItem(versionItem)

        let quitItem = NSMenuItem(
            title: "Quit SnapScreen",
            action: #selector(quitClicked),
            keyEquivalent: "q"
        )
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func captureAreaClicked() {
        // Let the menubar dropdown finish dismissing before presenting the selection overlay.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.startAreaCapture()
        }
    }

    @objc private func requestPermissionClicked() {
        ScreenCaptureService.requestScreenRecordingPermission()
        ScreenCaptureService.openScreenRecordingSettings()
    }

    @objc private func resetPermissionsClicked() {
        Task { @MainActor [weak self] in
            await self?.permissionsManager.resetAndRequestPermissions()
            self?.rebuildMenu()
        }
    }

    @objc private func showAvailableUpdateClicked() {
        updateWindowController.show()
    }

    @objc private func checkForUpdatesClicked() {
        updateManager.checkForUpdates(userInitiated: true)
        updateWindowController.show()
    }

    @objc private func toggleAutoCheckUpdatesClicked() {
        updateManager.autoCheckEnabled.toggle()
    }

    @objc private func copyLastCaptureClicked() {
        guard let lastCapture else { return }
        do {
            try ClipboardService.copyToClipboard(screenshot: lastCapture)
            flashSuccessIcon()
        } catch {
            presentErrorAlert(title: "Clipboard Error", message: error.localizedDescription)
        }
    }

    @objc private func saveLastCaptureClicked() {
        guard let lastCapture else { return }
        presentSavePanel(for: lastCapture)
    }

    private func presentSavePanel(for screenshot: CapturedScreenshot) {
        NSApp.activate(ignoringOtherApps: true)
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = defaultFilename()

        if let desktopURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
            savePanel.directoryURL = desktopURL
        }

        if savePanel.runModal() == .OK, let destinationURL = savePanel.url {
            do {
                try screenshot.pngData.write(to: destinationURL, options: .atomic)
                if preferences.playCaptureSound {
                    playShutterSound()
                }
                flashSuccessIcon()
            } catch {
                presentErrorAlert(title: "Save Failed", message: error.localizedDescription)
            }
        }
    }

    @objc private func toggleCaptureSoundClicked() {
        preferences.playCaptureSound.toggle()
    }

    @objc private func hideMenubarIconClicked() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Hide SnapScreen Menubar Icon?"
        alert.informativeText = """
        SnapScreen will keep running in the background and ⌘⇧X will continue to work. To show the menubar icon again, open SnapScreen from Spotlight or Applications.
        """
        alert.addButton(withTitle: "Hide Icon")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            preferences.hideMenubarIcon = true
            hideStatusItem()
        }
    }

    @objc private func toggleLaunchAtLoginClicked() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            presentErrorAlert(
                title: "Launch at Login Unavailable",
                message: "Move SnapScreen.app to /Applications to enable Launch at Login.\n\n\(error.localizedDescription)"
            )
        }
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    // MARK: - Capture Orchestration

    func startAreaCapture() {
        if scrollCaptureController.isActive {
            scrollCaptureController.finishAndCopy()
            return
        }
        guard !overlayController.isActive, !isCapturing else { return }

        if !ScreenCaptureService.hasScreenRecordingPermission {
            ScreenCaptureService.requestScreenRecordingPermission()
            presentPermissionAlert()
            return
        }

        permissionsManager.recordAuthorizedIfGranted()
        isCapturing = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let session = try await ScreenCaptureService.captureSession()
                self.isCapturing = false
                self.overlayController.beginSelection(session: session) { [weak self] outcome in
                    self?.handleSelectionOutcome(outcome, snapshots: session.snapshots)
                }
            } catch ScreenCaptureError.permissionDenied {
                self.isCapturing = false
                self.presentPermissionAlert()
            } catch {
                self.isCapturing = false
                self.presentErrorAlert(
                    title: "Screenshot Failed",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func handleSelectionOutcome(
        _ outcome: SelectionOverlayOutcome,
        snapshots: [FrozenDisplaySnapshot]
    ) {
        switch outcome {
        case .cancelled:
            return

        case .copyToClipboard(let appKitRect, let includeShadow, let annotations):
            do {
                let extracted = try ScreenCaptureService.extractRegion(
                    appKitRect: appKitRect,
                    from: snapshots
                )
                let annotated = applyAnnotationsIfNeeded(
                    extracted,
                    selectionAppKitRect: appKitRect,
                    annotations: annotations
                )
                let finalResult = applyShadowIfNeeded(annotated, includeShadow: includeShadow)
                deliverCopyResult(finalResult)
            } catch {
                presentErrorAlert(title: "Screenshot Failed", message: error.localizedDescription)
            }

        case .saveToFile(let appKitRect, let includeShadow, let annotations):
            do {
                let extracted = try ScreenCaptureService.extractRegion(
                    appKitRect: appKitRect,
                    from: snapshots
                )
                let annotated = applyAnnotationsIfNeeded(
                    extracted,
                    selectionAppKitRect: appKitRect,
                    annotations: annotations
                )
                let finalResult = applyShadowIfNeeded(annotated, includeShadow: includeShadow)
                deliverSaveResult(finalResult)
            } catch {
                presentErrorAlert(title: "Save Failed", message: error.localizedDescription)
            }

        case .startScrollCapture(let appKitRect, let includeShadow):
            startScrollCapture(of: appKitRect, includeShadow: includeShadow)
        }
    }

    private func startScrollCapture(of appKitRect: CGRect, includeShadow: Bool) {
        scrollCaptureController.begin(
            regionAppKit: appKitRect,
            includeShadow: includeShadow
        ) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .cancelled:
                return
            case .copyToClipboard(let result, let finalShadow):
                let finalResult = self.applyShadowIfNeeded(result, includeShadow: finalShadow)
                self.deliverCopyResult(finalResult)
            case .saveToFile(let result, let finalShadow):
                let finalResult = self.applyShadowIfNeeded(result, includeShadow: finalShadow)
                self.deliverSaveResult(finalResult)
            case .failed(ScreenCaptureError.permissionDenied):
                self.presentPermissionAlert()
            case .failed(let error):
                self.presentErrorAlert(title: "Scroll Capture Failed", message: error.localizedDescription)
            }
        }
    }

    private func deliverCopyResult(_ result: CapturedRegionResult) {
        do {
            let saved = try ClipboardService.copyToClipboard(
                cgImage: result.cgImage,
                logicalSize: result.logicalSize,
                scale: result.scale
            )
            lastCapture = saved
            flashSuccessIcon()
            if preferences.playCaptureSound {
                playShutterSound()
            }
        } catch {
            presentErrorAlert(title: "Screenshot Failed", message: error.localizedDescription)
        }
    }

    private func deliverSaveResult(_ result: CapturedRegionResult) {
        do {
            guard let pngData = ImageEncoder.pngData(
                from: result.cgImage,
                scale: result.scale
            ) else {
                throw ClipboardError.encodingFailed
            }
            let screenshot = CapturedScreenshot(
                cgImage: result.cgImage,
                logicalSize: result.logicalSize,
                scale: result.scale,
                pngData: pngData
            )
            lastCapture = screenshot
            presentSavePanel(for: screenshot)
        } catch {
            presentErrorAlert(title: "Save Failed", message: error.localizedDescription)
        }
    }

    private func applyAnnotationsIfNeeded(
        _ result: CapturedRegionResult,
        selectionAppKitRect: CGRect,
        annotations: [AnnotationItem]
    ) -> CapturedRegionResult {
        guard !annotations.isEmpty,
              let rendered = AnnotationRenderer.renderExportImage(
                  baseImage: result.cgImage,
                  selectionAppKitRect: selectionAppKitRect,
                  scale: result.scale,
                  annotations: annotations
              ) else {
            return result
        }
        return CapturedRegionResult(
            cgImage: rendered,
            logicalSize: result.logicalSize,
            scale: result.scale
        )
    }

    private func applyShadowIfNeeded(
        _ result: CapturedRegionResult,
        includeShadow: Bool
    ) -> CapturedRegionResult {
        guard includeShadow,
              let shadowedImage = ImageEncoder.addingShadow(to: result.cgImage, scale: result.scale) else {
            return result
        }
        let scale = max(1.0, result.scale)
        let logicalSize = CGSize(
            width: CGFloat(shadowedImage.width) / scale,
            height: CGFloat(shadowedImage.height) / scale
        )
        return CapturedRegionResult(
            cgImage: shadowedImage,
            logicalSize: logicalSize,
            scale: scale
        )
    }

    private func playShutterSound() {
        let shutterPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if FileManager.default.fileExists(atPath: shutterPath),
           let sound = NSSound(contentsOfFile: shutterPath, byReference: true) {
            sound.play()
            return
        }
        NSSound(named: NSSound.Name("Tink"))?.play()
    }

    private func presentPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = """
        Allow SnapScreen in System Settings → Privacy & Security → Screen & System Audio Recording, then press ⌘⇧X to capture. If SnapScreen already appears checked after an update, choose "Reset & Open Settings".
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Reset & Open Settings")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            ScreenCaptureService.openScreenRecordingSettings()
        } else if response == .alertSecondButtonReturn {
            Task { @MainActor [weak self] in
                await self?.permissionsManager.resetAndRequestPermissions()
            }
        }
    }

    private func presentStalePermissionClearedAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Re-enable Screen Recording After Update"
        alert.informativeText = """
        SnapScreen cleared the stale Screen Recording entry from the previous build. Enable SnapScreen in System Settings → Privacy & Security → Screen & System Audio Recording to resume capturing.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")

        if alert.runModal() == .alertFirstButtonReturn {
            ScreenCaptureService.openScreenRecordingSettings()
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "SnapScreen-\(formatter.string(from: Date())).png"
    }
}
