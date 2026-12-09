import AppKit
import SnapScreenCore

@MainActor
final class SelectionActionToolbar: NSView {
    static let preferredSize = NSSize(width: 526, height: 38)

    private let onSelectTool: (AnnotationTool) -> Void
    private let onUndo: () -> Void
    private let onRedo: () -> Void
    private let onCancel: () -> Void
    private let onToggleShadow: () -> Void
    private let onScrollCapture: () -> Void
    private let onSave: () -> Void
    private let onCopy: () -> Void

    private var toolButtons: [AnnotationTool: ToolbarPillButton] = [:]
    private var undoButton: ToolbarPillButton?
    private var redoButton: ToolbarPillButton?
    private var shadowButton: ToolbarPillButton?

    var selectedTool: AnnotationTool? = nil {
        didSet {
            for (tool, button) in toolButtons {
                button.isActive = (tool == selectedTool)
            }
        }
    }

    var canUndo: Bool = false {
        didSet { undoButton?.isButtonEnabled = canUndo }
    }

    var canRedo: Bool = false {
        didSet { redoButton?.isButtonEnabled = canRedo }
    }

    var isShadowEnabled: Bool = false {
        didSet { shadowButton?.isActive = isShadowEnabled }
    }

    init(
        onSelectTool: @escaping (AnnotationTool) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onToggleShadow: @escaping () -> Void,
        onScrollCapture: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        self.onSelectTool = onSelectTool
        self.onUndo = onUndo
        self.onRedo = onRedo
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

    // Absorb mouse events so clicks inside toolbar padding never start a drag on the overlay behind it.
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
        backdrop.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.90).cgColor
        backdrop.layer?.borderWidth = 1.0
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSubview(backdrop)

        var x: CGFloat = 6
        let btnY: CGFloat = 5
        let btnH: CGFloat = 28
        let toolW: CGFloat = 28
        let gap: CGFloat = 2

        // 1. Annotation tools
        let toolSpecs: [(AnnotationTool, String)] = [
            (.rectangle, "rectangle"),
            (.ellipse, "circle"),
            (.arrow, "arrow.up.right"),
            (.line, "line.diagonal"),
            (.pen, "pencil.tip"),
            (.highlighter, "highlighter"),
            (.mosaic, "checkerboard.rectangle"),
            (.text, "textformat"),
            (.stepNumber, "1.circle")
        ]

        for (tool, symbol) in toolSpecs {
            let btn = ToolbarPillButton(
                frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
                symbolName: symbol,
                accessibilityLabel: tool.displayName,
                style: .toggle,
                toolTip: tool.displayName,
                action: { [weak self] in self?.onSelectTool(tool) }
            )
            btn.isActive = (tool == selectedTool)
            toolButtons[tool] = btn
            backdrop.addSubview(btn)
            x += toolW + gap
        }

        // Divider 1
        x += 3
        backdrop.addSubview(makeDivider(x: x))
        x += 6

        // 2. Undo & Redo
        let undoBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: "arrow.uturn.backward",
            accessibilityLabel: "Undo",
            style: .secondary,
            toolTip: "Undo (⌘Z)",
            action: onUndo
        )
        undoBtn.isButtonEnabled = canUndo
        self.undoButton = undoBtn
        backdrop.addSubview(undoBtn)
        x += toolW + gap

        let redoBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: "arrow.uturn.forward",
            accessibilityLabel: "Redo",
            style: .secondary,
            toolTip: "Redo (⇧⌘Z)",
            action: onRedo
        )
        redoBtn.isButtonEnabled = canRedo
        self.redoButton = redoBtn
        backdrop.addSubview(redoBtn)
        x += toolW + gap

        // Divider 2
        x += 3
        backdrop.addSubview(makeDivider(x: x))
        x += 6

        // 3. Cancel, Shadow, Scroll, Save, Copy
        let cancelBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: "xmark",
            accessibilityLabel: "Cancel",
            style: .destructiveSubtle,
            toolTip: "Cancel (Esc)",
            action: onCancel
        )
        backdrop.addSubview(cancelBtn)
        x += toolW + gap

        let shadowSymbol = NSImage(systemSymbolName: "shadow", accessibilityDescription: nil) != nil
            ? "shadow"
            : "square.filled.on.square"
        let shadowBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: shadowSymbol,
            accessibilityLabel: "Toggle Shadow",
            style: .toggle,
            toolTip: "Add Shadow (⌥)",
            action: onToggleShadow
        )
        shadowBtn.isActive = isShadowEnabled
        self.shadowButton = shadowBtn
        backdrop.addSubview(shadowBtn)
        x += toolW + gap

        let scrollBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: "arrow.up.and.down.square",
            accessibilityLabel: "Scroll Capture",
            style: .secondary,
            toolTip: "Scroll Capture",
            action: onScrollCapture
        )
        backdrop.addSubview(scrollBtn)
        x += toolW + gap

        let saveBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: toolW, height: btnH),
            symbolName: "square.and.arrow.down",
            accessibilityLabel: "Save",
            style: .secondary,
            toolTip: "Save PNG (⌘S)",
            action: onSave
        )
        backdrop.addSubview(saveBtn)
        x += toolW + 4

        let copyBtn = ToolbarPillButton(
            frame: NSRect(x: x, y: btnY, width: 34, height: btnH),
            symbolName: "doc.on.clipboard",
            accessibilityLabel: "Copy",
            style: .primary,
            toolTip: "Copy to Clipboard (Enter)",
            action: onCopy
        )
        backdrop.addSubview(copyBtn)
        x += 34 + 6

        // Match exact computed width seamlessly.
        let finalWidth = x
        frame.size = NSSize(width: finalWidth, height: 38)
        backdrop.frame = bounds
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

    var isButtonEnabled: Bool = true {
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
        addCursorRect(bounds, cursor: isButtonEnabled ? .pointingHand : .arrow)
    }

    override func cursorUpdate(with event: NSEvent) {
        (isButtonEnabled ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    override func mouseEntered(with event: NSEvent) {
        guard isButtonEnabled else { return }
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isButtonEnabled else { return }
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isButtonEnabled else { return }
        let local = convert(event.locationInWindow, from: nil)
        isPressed = bounds.contains(local)
    }

    override func mouseUp(with event: NSEvent) {
        guard isButtonEnabled else {
            isPressed = false
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        let shouldFire = isPressed && bounds.contains(local)
        isPressed = false
        if shouldFire {
            action()
        }
    }

    private func buildContent(symbolName: String, accessibilityLabel: String) {
        let symbolConfig = NSImage.SymbolConfiguration(
            pointSize: style == .primary ? 13.0 : 12.5,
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
        guard isButtonEnabled else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            iconView?.contentTintColor = NSColor.white.withAlphaComponent(0.28)
            return
        }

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
                iconView?.contentTintColor = NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 1.0)
            } else {
                if isPressed {
                    background = NSColor.white.withAlphaComponent(0.22)
                } else if isHovered {
                    background = NSColor.white.withAlphaComponent(0.14)
                } else {
                    background = .clear
                }
                iconView?.contentTintColor = NSColor.white.withAlphaComponent(0.82)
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
