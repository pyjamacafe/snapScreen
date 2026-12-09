import AppKit
import SnapScreenCore

enum ScrollCaptureOutcome {
    case copyToClipboard(CapturedRegionResult, includeShadow: Bool)
    case saveToFile(CapturedRegionResult, includeShadow: Bool)
    case cancelled
    case failed(Error)
}

private struct StitchTickUpdate: @unchecked Sendable {
    let outcome: ScrollStitchOutcome
    let previewImage: CGImage?
    let totalWidth: Int
    let totalHeight: Int
    let frameCount: Int
}

private actor ScrollStitchWorker {
    private let stitcher = ScrollStitcher()

    func processFrame(_ frame: CGImage) -> StitchTickUpdate {
        let outcome = stitcher.append(frame: frame)
        let preview: CGImage?
        switch outcome {
        case .initialized, .appended:
            preview = stitcher.makePreviewImage(maxWidth: 380)
        case .unchanged, .noMatch, .heightLimitReached:
            preview = nil
        }

        return StitchTickUpdate(
            outcome: outcome,
            previewImage: preview,
            totalWidth: stitcher.totalWidth,
            totalHeight: stitcher.totalHeight,
            frameCount: stitcher.stitchedFrameCount
        )
    }

    func finalizeImage() -> CGImage? {
        stitcher.makeStitchedImage()
    }
}

@MainActor
final class ScrollCaptureController {
    private var scrimPanels: [ScrollScrimPanel] = []
    private var previewPanel: ScrollPreviewPanel?
    private var captureTask: Task<Void, Never>?
    private var screenChangeObserver: NSObjectProtocol?
    private var localKeyMonitor: Any?
    private var completion: ((ScrollCaptureOutcome) -> Void)?

    private var stitchWorker: ScrollStitchWorker?
    private var activeScale: CGFloat = 1.0
    private var includeShadow: Bool = false
    private var consecutiveNoMatchCount = 0

    var isActive: Bool {
        previewPanel != nil || !scrimPanels.isEmpty
    }

    func begin(
        regionAppKit: CGRect,
        includeShadow: Bool,
        completion: @escaping @MainActor (ScrollCaptureOutcome) -> Void
    ) {
        guard !isActive else { return }

        self.completion = completion
        self.includeShadow = includeShadow
        self.consecutiveNoMatchCount = 0

        let worker = ScrollStitchWorker()
        self.stitchWorker = worker

        buildFramingScrims(around: regionAppKit)
        buildPreviewPanel(beside: regionAppKit, includeShadow: includeShadow)
        installMonitors()

        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let capturer = try await LiveRegionCapturer.prepare(appKitRect: regionAppKit)
                self.activeScale = capturer.primaryScale

                // Capture loop (~9 fps): fast enough for smooth trackpad scrolling without high CPU.
                while !Task.isCancelled {
                    let frame = try await capturer.captureFrame()
                    try Task.checkCancellation()

                    let update = await worker.processFrame(frame.cgImage)
                    try Task.checkCancellation()

                    self.applyTickUpdate(update)

                    if case .heightLimitReached = update.outcome {
                        break
                    }

                    try await Task.sleep(for: .milliseconds(105))
                }
            } catch is CancellationError {
                return
            } catch {
                self.finishAndCleanUp(outcome: .failed(error))
            }
        }
    }

    func cancel() {
        guard isActive else { return }
        finishAndCleanUp(outcome: .cancelled)
    }

    func finishAndCopy() {
        finalizeAndDeliver(saveToFile: false)
    }

    func finishAndSave() {
        finalizeAndDeliver(saveToFile: true)
    }

    // MARK: - Private

    private func finalizeAndDeliver(saveToFile: Bool) {
        guard isActive, let worker = stitchWorker else { return }

        captureTask?.cancel()
        captureTask = nil
        tearDownUI()

        let scale = max(1.0, activeScale)
        let shadow = includeShadow
        let callback = completion
        completion = nil
        stitchWorker = nil

        Task { @MainActor in
            guard let finalImage = await worker.finalizeImage() else {
                callback?(.cancelled)
                return
            }
            let logicalSize = CGSize(
                width: CGFloat(finalImage.width) / scale,
                height: CGFloat(finalImage.height) / scale
            )
            let result = CapturedRegionResult(
                cgImage: finalImage,
                logicalSize: logicalSize,
                scale: scale
            )
            if saveToFile {
                callback?(.saveToFile(result, includeShadow: shadow))
            } else {
                callback?(.copyToClipboard(result, includeShadow: shadow))
            }
        }
    }

    private func finishAndCleanUp(outcome: ScrollCaptureOutcome) {
        captureTask?.cancel()
        captureTask = nil
        tearDownUI()
        stitchWorker = nil

        let callback = completion
        completion = nil
        callback?(outcome)
    }

    private func tearDownUI() {
        removeMonitors()

        for panel in scrimPanels {
            panel.orderOut(nil)
            panel.close()
        }
        scrimPanels = []

        previewPanel?.orderOut(nil)
        previewPanel?.close()
        previewPanel = nil
    }

    private func applyTickUpdate(_ update: StitchTickUpdate) {
        guard let previewPanel else { return }

        switch update.outcome {
        case .initialized(let w, let h):
            consecutiveNoMatchCount = 0
            previewPanel.updateStatus(
                text: "Scroll down slowly…",
                isWarning: false,
                dimensionsText: "\(w) × \(h) px"
            )
            if let img = update.previewImage {
                previewPanel.updatePreviewImage(img)
            }

        case .appended(_, let totalW, let totalH):
            consecutiveNoMatchCount = 0
            previewPanel.updateStatus(
                text: "Capturing (\(update.frameCount))…",
                isWarning: false,
                dimensionsText: "\(totalW) × \(totalH) px"
            )
            if let img = update.previewImage {
                previewPanel.updatePreviewImage(img)
            }

        case .unchanged:
            consecutiveNoMatchCount = 0

        case .noMatch:
            consecutiveNoMatchCount += 1
            if consecutiveNoMatchCount >= 3 {
                previewPanel.updateStatus(
                    text: "Scroll slower / back slightly",
                    isWarning: true,
                    dimensionsText: "\(update.totalWidth) × \(update.totalHeight) px"
                )
            }

        case .heightLimitReached(let totalW, let totalH):
            previewPanel.updateStatus(
                text: "Max height reached",
                isWarning: true,
                dimensionsText: "\(totalW) × \(totalH) px"
            )
        }
    }

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53 { // Escape
                self.cancel()
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                self.finishAndCopy()
                return nil
            }
            if event.keyCode == 8, flags.contains(.command) { // Cmd+C
                self.finishAndCopy()
                return nil
            }
            if event.keyCode == 1, flags.contains(.command) { // Cmd+S
                self.finishAndSave()
                return nil
            }
            return event
        }

        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.cancel()
            }
        }
    }

    private func removeMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
    }

    // MARK: - 4-Piece Pass-Through Cutout Frame

    private func buildFramingScrims(around region: CGRect) {
        var created: [ScrollScrimPanel] = []

        for screen in NSScreen.screens {
            let sf = screen.frame
            let hole = sf.intersection(region)

            if hole.isNull || hole.isEmpty {
                let panel = ScrollScrimPanel(frame: sf, borderEdge: nil, highlightSpan: nil)
                panel.orderFrontRegardless()
                created.append(panel)
                continue
            }

            // Top piece
            let topH = sf.maxY - hole.maxY
            if topH >= 1 {
                let rect = CGRect(x: sf.minX, y: hole.maxY, width: sf.width, height: topH)
                let span = (hole.minX - sf.minX)...(hole.maxX - sf.minX)
                let panel = ScrollScrimPanel(frame: rect, borderEdge: .bottom, highlightSpan: span)
                panel.orderFrontRegardless()
                created.append(panel)
            }

            // Bottom piece
            let bottomH = hole.minY - sf.minY
            if bottomH >= 1 {
                let rect = CGRect(x: sf.minX, y: sf.minY, width: sf.width, height: bottomH)
                let span = (hole.minX - sf.minX)...(hole.maxX - sf.minX)
                let panel = ScrollScrimPanel(frame: rect, borderEdge: .top, highlightSpan: span)
                panel.orderFrontRegardless()
                created.append(panel)
            }

            // Left piece (between hole.minY and hole.maxY)
            let leftW = hole.minX - sf.minX
            if leftW >= 1 {
                let rect = CGRect(x: sf.minX, y: hole.minY, width: leftW, height: hole.height)
                let panel = ScrollScrimPanel(frame: rect, borderEdge: .right, highlightSpan: 0...hole.height)
                panel.orderFrontRegardless()
                created.append(panel)
            }

            // Right piece (between hole.minY and hole.maxY)
            let rightW = sf.maxX - hole.maxX
            if rightW >= 1 {
                let rect = CGRect(x: hole.maxX, y: hole.minY, width: rightW, height: hole.height)
                let panel = ScrollScrimPanel(frame: rect, borderEdge: .left, highlightSpan: 0...hole.height)
                panel.orderFrontRegardless()
                created.append(panel)
            }
        }

        scrimPanels = created
    }

    private func buildPreviewPanel(beside region: CGRect, includeShadow: Bool) {
        let hostScreen = NSScreen.screens.first { $0.frame.intersects(region) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let hostScreen else { return }

        let sf = hostScreen.frame
        let hole = sf.intersection(region)
        let panelW: CGFloat = 216
        let maxPanelH = min(460, sf.height - 64)
        let panelH = max(250, min(maxPanelH, hole.height))
        let margin: CGFloat = 12

        var x = hole.maxX + margin
        if x + panelW > sf.maxX - margin {
            x = hole.minX - panelW - margin
        }
        if x < sf.minX + margin {
            // Full-width selection: float neatly at bottom-right (excluded from ScreenCaptureKit).
            x = sf.maxX - panelW - 16
        }

        var y = hole.maxY - panelH
        y = max(sf.minY + 20, min(sf.maxY - panelH - 20, y))

        let panelRect = NSRect(x: floor(x), y: floor(y), width: panelW, height: floor(panelH))
        let panel = ScrollPreviewPanel(
            frame: panelRect,
            initialShadowEnabled: includeShadow,
            onCancel: { [weak self] in self?.cancel() },
            onToggleShadow: { [weak self] enabled in self?.includeShadow = enabled },
            onSave: { [weak self] in self?.finishAndSave() },
            onCopy: { [weak self] in self?.finishAndCopy() }
        )
        panel.orderFrontRegardless()
        previewPanel = panel
    }
}

// MARK: - Pass-Through Scrim Framing Panel

private final class ScrollScrimPanel: NSPanel {
    enum BorderEdge {
        case top, bottom, left, right
    }

    init(frame: CGRect, borderEdge: BorderEdge?, highlightSpan: ClosedRange<CGFloat>?) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let view = ScrollScrimView(
            frame: NSRect(origin: .zero, size: frame.size),
            borderEdge: borderEdge,
            highlightSpan: highlightSpan
        )
        contentView = view
        setFrame(frame, display: true)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class ScrollScrimView: NSView {
    private let borderEdge: ScrollScrimPanel.BorderEdge?
    private let highlightSpan: ClosedRange<CGFloat>?

    init(frame: NSRect, borderEdge: ScrollScrimPanel.BorderEdge?, highlightSpan: ClosedRange<CGFloat>?) {
        self.borderEdge = borderEdge
        self.highlightSpan = highlightSpan
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.62).setFill()
        bounds.fill()

        guard let borderEdge, let span = highlightSpan else { return }

        NSColor(calibratedRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.96).setFill()
        let thickness: CGFloat = 2.0

        switch borderEdge {
        case .bottom:
            let x = max(0, span.lowerBound - thickness)
            let w = min(bounds.width - x, (span.upperBound - span.lowerBound) + thickness * 2)
            NSRect(x: x, y: 0, width: w, height: thickness).fill()
        case .top:
            let x = max(0, span.lowerBound - thickness)
            let w = min(bounds.width - x, (span.upperBound - span.lowerBound) + thickness * 2)
            NSRect(x: x, y: bounds.height - thickness, width: w, height: thickness).fill()
        case .right:
            NSRect(x: bounds.width - thickness, y: span.lowerBound, width: thickness, height: span.upperBound - span.lowerBound).fill()
        case .left:
            NSRect(x: 0, y: span.lowerBound, width: thickness, height: span.upperBound - span.lowerBound).fill()
        }
    }
}

// MARK: - Live Stitched Preview & Control Panel

@MainActor
private final class ScrollPreviewPanel: NSPanel {
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "Preparing…")
    private let dimensionsLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let previewImageView = NSImageView()
    private var shadowButton: ScrollControlButton?

    private var isShadowEnabled: Bool

    init(
        frame: NSRect,
        initialShadowEnabled: Bool,
        onCancel: @escaping () -> Void,
        onToggleShadow: @escaping (Bool) -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        self.isShadowEnabled = initialShadowEnabled
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        buildUI(
            size: frame.size,
            onCancel: onCancel,
            onToggleShadow: onToggleShadow,
            onSave: onSave,
            onCopy: onCopy
        )
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func updateStatus(text: String, isWarning: Bool, dimensionsText: String) {
        statusLabel.stringValue = text
        dimensionsLabel.stringValue = dimensionsText
        statusDot.layer?.backgroundColor = (isWarning
            ? NSColor.systemOrange
            : NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.35, alpha: 1.0)).cgColor
    }

    func updatePreviewImage(_ cgImage: CGImage) {
        let contentWidth = max(40, scrollView.contentSize.width)
        let aspect = CGFloat(cgImage.height) / max(1, CGFloat(cgImage.width))
        let scaledHeight = max(20, (contentWidth * aspect).rounded())

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: contentWidth, height: scaledHeight))
        previewImageView.image = nsImage

        let clipHeight = scrollView.contentSize.height
        let originY = max(0, clipHeight - scaledHeight)
        previewImageView.frame = NSRect(x: 0, y: originY, width: contentWidth, height: scaledHeight)

        // Auto-scroll smoothly to the bottom so newly stitched content is always visible.
        if scaledHeight > clipHeight {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func buildUI(
        size: NSSize,
        onCancel: @escaping () -> Void,
        onToggleShadow: @escaping (Bool) -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        container.material = .hudWindow
        container.state = .active
        container.blendingMode = .behindWindow
        container.appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.90).cgColor
        container.layer?.borderWidth = 1.0
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let headerH: CGFloat = 46
        let footerH: CGFloat = 44

        // Header
        statusDot.frame = NSRect(x: 12, y: size.height - 20, width: 7, height: 7)
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.layer?.backgroundColor = NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.35, alpha: 1.0).cgColor
        container.addSubview(statusDot)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        statusLabel.textColor = .white
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.frame = NSRect(x: 24, y: size.height - 24, width: size.width - 34, height: 16)
        container.addSubview(statusLabel)

        dimensionsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        dimensionsLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        dimensionsLabel.frame = NSRect(x: 24, y: size.height - 40, width: size.width - 34, height: 14)
        container.addSubview(dimensionsLabel)

        // Header divider
        let topDiv = NSView(frame: NSRect(x: 0, y: size.height - headerH, width: size.width, height: 1))
        topDiv.wantsLayer = true
        topDiv.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        container.addSubview(topDiv)

        // Live preview scroll area
        let previewFrame = NSRect(
            x: 10,
            y: footerH + 8,
            width: size.width - 20,
            height: max(80, size.height - headerH - footerH - 16)
        )
        scrollView.frame = previewFrame
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 6
        scrollView.layer?.masksToBounds = true
        scrollView.layer?.borderWidth = 0.75
        scrollView.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignBottom
        scrollView.documentView = previewImageView
        container.addSubview(scrollView)

        // Footer divider
        let bottomDiv = NSView(frame: NSRect(x: 0, y: footerH, width: size.width, height: 1))
        bottomDiv.wantsLayer = true
        bottomDiv.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        container.addSubview(bottomDiv)

        // Footer icon buttons (Cancel | Shadow | Save | Copy)
        let btnY: CGFloat = 8
        let cancelBtn = ScrollControlButton(
            frame: NSRect(x: 10, y: btnY, width: 34, height: 28),
            symbolName: "xmark",
            accessibilityLabel: "Cancel",
            style: .destructiveSubtle,
            toolTip: "Cancel",
            action: onCancel
        )
        container.addSubview(cancelBtn)

        let shadowSymbol = NSImage(systemSymbolName: "shadow", accessibilityDescription: nil) != nil
            ? "shadow"
            : "square.filled.on.square"
        let shadowBtn = ScrollControlButton(
            frame: NSRect(x: 52, y: btnY, width: 34, height: 28),
            symbolName: shadowSymbol,
            accessibilityLabel: "Toggle Shadow",
            style: .toggle,
            toolTip: "Add Shadow",
            action: { [weak self] in
                guard let self else { return }
                self.isShadowEnabled.toggle()
                self.shadowButton?.isActive = self.isShadowEnabled
                onToggleShadow(self.isShadowEnabled)
            }
        )
        shadowBtn.isActive = isShadowEnabled
        self.shadowButton = shadowBtn
        container.addSubview(shadowBtn)

        let saveBtn = ScrollControlButton(
            frame: NSRect(x: size.width - 96, y: btnY, width: 36, height: 28),
            symbolName: "square.and.arrow.down",
            accessibilityLabel: "Save",
            style: .secondary,
            toolTip: "Save PNG",
            action: onSave
        )
        container.addSubview(saveBtn)

        let copyBtn = ScrollControlButton(
            frame: NSRect(x: size.width - 54, y: btnY, width: 44, height: 28),
            symbolName: "doc.on.clipboard",
            accessibilityLabel: "Copy",
            style: .primary,
            toolTip: "Copy to Clipboard",
            action: onCopy
        )
        container.addSubview(copyBtn)

        contentView = container
    }
}

@MainActor
private final class ScrollControlButton: NSView {
    enum Style {
        case primary, secondary, toggle, destructiveSubtle
    }

    private let style: Style
    private let action: () -> Void
    private var trackingArea: NSTrackingArea?
    private let iconView = NSImageView()
    private var isHovered = false { didSet { updateAppearance() } }
    private var isPressed = false { didSet { updateAppearance() } }

    var isActive: Bool = false {
        didSet { updateAppearance() }
    }

    init(
        frame: NSRect,
        symbolName: String,
        accessibilityLabel: String,
        style: Style,
        toolTip: String,
        action: @escaping () -> Void
    ) {
        self.style = style
        self.action = action
        super.init(frame: frame)
        self.toolTip = toolTip
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true

        let config = NSImage.SymbolConfiguration(
            pointSize: style == .primary ? 13.5 : 13.0,
            weight: .semibold
        )
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel)?
            .withSymbolConfiguration(config)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        isPressed = bounds.contains(local)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let shouldFire = isPressed && bounds.contains(local)
        isPressed = false
        if shouldFire { action() }
    }

    private func updateAppearance() {
        var bg: NSColor = .clear
        var borderColor: NSColor = .clear
        var borderWidth: CGFloat = 0

        switch style {
        case .primary:
            bg = isPressed
                ? NSColor(calibratedRed: 0.03, green: 0.40, blue: 0.85, alpha: 1.0)
                : (isHovered
                    ? NSColor(calibratedRed: 0.14, green: 0.56, blue: 1.0, alpha: 1.0)
                    : NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 1.0))
            iconView.contentTintColor = .white
        case .secondary:
            bg = isPressed ? NSColor.white.withAlphaComponent(0.22) : (isHovered ? NSColor.white.withAlphaComponent(0.14) : .clear)
            iconView.contentTintColor = .white
        case .toggle:
            if isActive {
                bg = isPressed
                    ? NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.55)
                    : NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.36)
                borderColor = NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.85)
                borderWidth = 1.0
                iconView.contentTintColor = NSColor(calibratedRed: 0.45, green: 0.78, blue: 1.0, alpha: 1.0)
            } else {
                bg = isPressed ? NSColor.white.withAlphaComponent(0.22) : (isHovered ? NSColor.white.withAlphaComponent(0.14) : .clear)
                iconView.contentTintColor = NSColor.white.withAlphaComponent(0.75)
            }
        case .destructiveSubtle:
            bg = isPressed ? NSColor.systemRed.withAlphaComponent(0.45) : (isHovered ? NSColor.systemRed.withAlphaComponent(0.28) : .clear)
            iconView.contentTintColor = .white
        }

        layer?.backgroundColor = bg.cgColor
        layer?.borderColor = borderColor.cgColor
        layer?.borderWidth = borderWidth
    }
}
