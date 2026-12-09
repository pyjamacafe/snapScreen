import AppKit
import SnapScreenCore

@MainActor
final class CaptureToastController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    func showCopiedToast(screenshot: CapturedScreenshot, near globalPoint: CGPoint? = nil) {
        dismissImmediately()

        let screen = targetScreen(near: globalPoint) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        let toastSize = NSSize(width: 248, height: 56)
        let origin = NSPoint(
            x: floor(screen.visibleFrame.midX - toastSize.width / 2.0),
            y: floor(screen.visibleFrame.minY + 42)
        )

        let toastPanel = NSPanel(
            contentRect: NSRect(origin: origin, size: toastSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        toastPanel.isOpaque = false
        toastPanel.backgroundColor = .clear
        toastPanel.hasShadow = true
        toastPanel.level = .statusBar
        toastPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        toastPanel.ignoresMouseEvents = true
        toastPanel.hidesOnDeactivate = false
        toastPanel.isReleasedWhenClosed = false

        let contentView = buildToastView(size: toastSize, screenshot: screenshot)
        toastPanel.contentView = contentView
        toastPanel.alphaValue = 0.0
        toastPanel.orderFrontRegardless()
        self.panel = toastPanel

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            toastPanel.animator().alphaValue = 1.0
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOutAndClose()
        }
        dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: workItem)
    }

    func dismissImmediately() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func fadeOutAndClose() {
        guard let currentPanel = panel else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            currentPanel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard self?.panel === currentPanel else { return }
                currentPanel.orderOut(nil)
                currentPanel.close()
                self?.panel = nil
            }
        })
    }

    private func buildToastView(size: NSSize, screenshot: CapturedScreenshot) -> NSView {
        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effectView.material = .hudWindow
        effectView.state = .active
        effectView.blendingMode = .behindWindow
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        // Thumbnail preview
        let thumbContainer = NSView(frame: NSRect(x: 10, y: 10, width: 36, height: 36))
        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 6
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        thumbContainer.layer?.borderWidth = 0.5
        thumbContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        let imageView = NSImageView(frame: thumbContainer.bounds)
        imageView.image = screenshot.nsImage
        imageView.imageScaling = .scaleProportionallyUpOrDown
        thumbContainer.addSubview(imageView)
        effectView.addSubview(thumbContainer)

        // Checkmark icon + Title
        if let checkImage = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            let checkView = NSImageView(frame: NSRect(x: 54, y: 29, width: 16, height: 16))
            checkView.image = checkImage.withSymbolConfiguration(symbolConfig)
            checkView.contentTintColor = .systemGreen
            effectView.addSubview(checkView)
        }

        let titleLabel = NSTextField(labelWithString: "Copied to Clipboard")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 74, y: 28, width: 166, height: 18)
        effectView.addSubview(titleLabel)

        // Subtitle with pixel dimensions
        let subtitle = "\(screenshot.pixelWidth) × \(screenshot.pixelHeight) px"
        let subtitleLabel = NSTextField(labelWithString: subtitle)
        subtitleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.frame = NSRect(x: 54, y: 10, width: 184, height: 15)
        effectView.addSubview(subtitleLabel)

        return effectView
    }

    private func targetScreen(near point: CGPoint?) -> NSScreen? {
        guard let point else { return nil }
        return NSScreen.screens.first { $0.frame.contains(point) }
    }
}
