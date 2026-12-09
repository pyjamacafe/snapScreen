import AppKit

@MainActor
final class SelectionActionToolbar: NSView {
    static let preferredSize = NSSize(width: 207, height: 38)

    private let onCancel: () -> Void
    private let onToggleShadow: () -> Void
    private let onScrollCapture: () -> Void
    private let onSave: () -> Void
    private let onCopy: () -> Void
    private var shadowButton: ToolbarPillButton?

    var isShadowEnabled: Bool = false {
        didSet {
            shadowButton?.isActive = isShadowEnabled
        }
    }

    init(
        onCancel: @escaping () -> Void,
        onToggleShadow: @escaping () -> Void,
        onScrollCapture: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        self.onCancel = onCancel
        self.onToggleShadow = onToggleShadow
        self.onScrollCapture = onScrollCapture
        self.onSave = onSave
        self.onCopy = onCopy
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    // Absorb mouse events so clicks inside toolbar padding never start a new drag on the overlay behind it.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func mouseMoved(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.48
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        let backdrop = NSVisualEffectView(frame: bounds)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.blendingMode = .withinWindow
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 11
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.88).cgColor
        backdrop.layer?.borderWidth = 1.0
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSubview(backdrop)

        // Cancel button
        let cancelBtn = ToolbarPillButton(
            frame: NSRect(x: 6, y: 5, width: 32, height: 28),
            symbolName: "xmark",
            accessibilityLabel: "Cancel",
            style: .destructiveSubtle,
            toolTip: "Cancel (Esc)",
            action: onCancel
        )
        backdrop.addSubview(cancelBtn)

        backdrop.addSubview(makeDivider(x: 43))

        // Shadow toggle button (Option key)
        let shadowSymbol = NSImage(systemSymbolName: "shadow", accessibilityDescription: nil) != nil
            ? "shadow"
            : "square.filled.on.square"
        let shadowBtn = ToolbarPillButton(
            frame: NSRect(x: 49, y: 5, width: 32, height: 28),
            symbolName: shadowSymbol,
            accessibilityLabel: "Toggle Shadow",
            style: .toggle,
            toolTip: "Add Shadow (⌥)",
            action: onToggleShadow
        )
        shadowBtn.isActive = isShadowEnabled
        self.shadowButton = shadowBtn
        backdrop.addSubview(shadowBtn)

        // Scroll capture button (icon only)
        let scrollBtn = ToolbarPillButton(
            frame: NSRect(x: 85, y: 5, width: 32, height: 28),
            symbolName: "arrow.up.and.down.square",
            accessibilityLabel: "Scroll Capture",
            style: .secondary,
            toolTip: "Scroll Capture",
            action: onScrollCapture
        )
        backdrop.addSubview(scrollBtn)

        backdrop.addSubview(makeDivider(x: 122))

        // Save button (icon only)
        let saveBtn = ToolbarPillButton(
            frame: NSRect(x: 128, y: 5, width: 32, height: 28),
            symbolName: "square.and.arrow.down",
            accessibilityLabel: "Save",
            style: .secondary,
            toolTip: "Save PNG (⌘S)",
            action: onSave
        )
        backdrop.addSubview(saveBtn)

        // Primary Copy button (icon only)
        let copyBtn = ToolbarPillButton(
            frame: NSRect(x: 165, y: 5, width: 36, height: 28),
            symbolName: "doc.on.clipboard",
            accessibilityLabel: "Copy",
            style: .primary,
            toolTip: "Copy to Clipboard (Enter)",
            action: onCopy
        )
        backdrop.addSubview(copyBtn)
    }

    private func makeDivider(x: CGFloat) -> NSView {
        let divider = NSView(frame: NSRect(x: x, y: 9, width: 1, height: 20))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        return divider
    }
}

// MARK: - Custom Interactive Pill Button

@MainActor
private final class ToolbarPillButton: NSView {
    enum Style {
        case primary
        case secondary
        case toggle
        case destructiveSubtle
    }

    private let style: Style
    private let action: () -> Void
    private var trackingArea: NSTrackingArea?
    private var iconView: NSImageView?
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
        buildContent(symbolName: symbolName, accessibilityLabel: accessibilityLabel)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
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
        if shouldFire {
            action()
        }
    }

    private func buildContent(symbolName: String, accessibilityLabel: String) {
        let symbolConfig = NSImage.SymbolConfiguration(
            pointSize: style == .primary ? 13.5 : 13.0,
            weight: .semibold
        )
        guard let icon = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityLabel
        )?.withSymbolConfiguration(symbolConfig) else {
            return
        }

        let view = NSImageView(image: icon)
        view.contentTintColor = .white
        view.translatesAutoresizingMaskIntoConstraints = false
        self.iconView = view

        addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: centerXAnchor),
            view.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func updateAppearance() {
        let background: NSColor
        var borderColor: NSColor = .clear
        var borderWidth: CGFloat = 0

        switch style {
        case .primary:
            if isPressed {
                background = NSColor(calibratedRed: 0.03, green: 0.40, blue: 0.85, alpha: 1.0)
            } else if isHovered {
                background = NSColor(calibratedRed: 0.14, green: 0.56, blue: 1.0, alpha: 1.0)
            } else {
                background = NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 1.0)
            }
            iconView?.contentTintColor = .white

        case .secondary:
            if isPressed {
                background = NSColor.white.withAlphaComponent(0.22)
            } else if isHovered {
                background = NSColor.white.withAlphaComponent(0.14)
            } else {
                background = .clear
            }
            iconView?.contentTintColor = .white

        case .toggle:
            if isActive {
                background = isPressed
                    ? NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.55)
                    : NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.36)
                borderColor = NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.85)
                borderWidth = 1.0
                iconView?.contentTintColor = NSColor(calibratedRed: 0.45, green: 0.78, blue: 1.0, alpha: 1.0)
            } else {
                if isPressed {
                    background = NSColor.white.withAlphaComponent(0.22)
                } else if isHovered {
                    background = NSColor.white.withAlphaComponent(0.14)
                } else {
                    background = .clear
                }
                iconView?.contentTintColor = NSColor.white.withAlphaComponent(0.75)
            }

        case .destructiveSubtle:
            if isPressed {
                background = NSColor.systemRed.withAlphaComponent(0.45)
            } else if isHovered {
                background = NSColor.systemRed.withAlphaComponent(0.28)
            } else {
                background = .clear
            }
            iconView?.contentTintColor = .white
        }

        layer?.backgroundColor = background.cgColor
        layer?.borderColor = borderColor.cgColor
        layer?.borderWidth = borderWidth
    }
}
