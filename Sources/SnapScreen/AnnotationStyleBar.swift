import AppKit
import SnapScreenCore

@MainActor
final class AnnotationStyleBar: NSView {
    static let height: CGFloat = 32
    static let fullWidth: CGFloat = 258
    static let sizeOnlyWidth: CGFloat = 92

    private let onSelectStrokeSize: (AnnotationStrokeSize) -> Void
    private let onSelectColor: (AnnotationColor) -> Void

    private let backdrop = NSVisualEffectView()
    private var sizeButtons: [AnnotationStrokeSize: SizeDotButton] = [:]
    private var colorDivider = NSView()
    private var colorButtons: [AnnotationColor: ColorSwatchButton] = [:]

    var selectedStrokeSize: AnnotationStrokeSize = .medium {
        didSet {
            for (size, btn) in sizeButtons {
                btn.isSelected = (size == selectedStrokeSize)
            }
        }
    }

    var selectedColor: AnnotationColor = .red {
        didSet {
            for (color, btn) in colorButtons {
                btn.isSelected = (color == selectedColor)
            }
        }
    }

    var showsColorPalette: Bool = true {
        didSet {
            updateLayoutForColorVisibility()
        }
    }

    var preferredSize: NSSize {
        NSSize(width: showsColorPalette ? Self.fullWidth : Self.sizeOnlyWidth, height: Self.height)
    }

    init(
        onSelectStrokeSize: @escaping (AnnotationStrokeSize) -> Void,
        onSelectColor: @escaping (AnnotationColor) -> Void
    ) {
        self.onSelectStrokeSize = onSelectStrokeSize
        self.onSelectColor = onSelectColor
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: Self.fullWidth, height: Self.height)))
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

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func mouseMoved(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.42
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.blendingMode = .withinWindow
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 9
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.90).cgColor
        backdrop.layer?.borderWidth = 1.0
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSubview(backdrop)

        // 3 size dots: Small (5pt), Medium (8pt), Large (11pt)
        let sizeSpecs: [(AnnotationStrokeSize, CGFloat, String)] = [
            (.small, 5.0, "Small"),
            (.medium, 8.0, "Medium"),
            (.large, 11.0, "Large")
        ]

        var x: CGFloat = 8
        for (size, dotDiameter, label) in sizeSpecs {
            let btn = SizeDotButton(
                frame: NSRect(x: x, y: 4, width: 24, height: 24),
                dotDiameter: dotDiameter,
                toolTip: label,
                action: { [weak self] in self?.onSelectStrokeSize(size) }
            )
            btn.isSelected = (size == selectedStrokeSize)
            sizeButtons[size] = btn
            backdrop.addSubview(btn)
            x += 26
        }

        // Divider between sizes and color palette
        x += 3
        colorDivider.frame = NSRect(x: x, y: 7, width: 1, height: 18)
        colorDivider.wantsLayer = true
        colorDivider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        backdrop.addSubview(colorDivider)
        x += 7

        // 7 color swatches
        for color in AnnotationColor.palette {
            let swatch = ColorSwatchButton(
                frame: NSRect(x: x, y: 5, width: 22, height: 22),
                color: color,
                action: { [weak self] in self?.onSelectColor(color) }
            )
            swatch.isSelected = (color == selectedColor)
            colorButtons[color] = swatch
            backdrop.addSubview(swatch)
            x += 23
        }

        updateLayoutForColorVisibility()
    }

    private func updateLayoutForColorVisibility() {
        colorDivider.isHidden = !showsColorPalette
        for button in colorButtons.values {
            button.isHidden = !showsColorPalette
        }
        frame.size = preferredSize
        backdrop.frame = bounds
    }
}

// MARK: - Inline Text Annotation Editor

@MainActor
final class InlineAnnotationTextField: NSTextField, NSTextFieldDelegate {
    private let onCommit: (String) -> Void
    private let onCancel: () -> Void
    private var didFinish = false

    let anchorTopLeftGlobal: CGPoint
    let maxAllowedWidth: CGFloat

    init(
        frame: NSRect,
        anchorTopLeftGlobal: CGPoint,
        maxAllowedWidth: CGFloat,
        color: AnnotationColor,
        fontSize: CGFloat,
        initialText: String = "",
        onCommit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.anchorTopLeftGlobal = anchorTopLeftGlobal
        self.maxAllowedWidth = maxAllowedWidth
        self.onCommit = onCommit
        self.onCancel = onCancel
        super.init(frame: frame)

        delegate = self
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        isEditable = true
        isSelectable = true
        usesSingleLineMode = false
        lineBreakMode = .byWordWrapping
        font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        textColor = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        stringValue = initialText
        placeholderAttributedString = NSAttributedString(
            string: "Type…",
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.45)
            ]
        )

        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.90).cgColor

        if !initialText.isEmpty {
            resizeToFitText()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var isActivelyEditing: Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.delegate === self
    }

    func commitNow() {
        guard !didFinish else { return }
        didFinish = true
        let text = stringValue
        window?.makeFirstResponder(nil)
        onCommit(text)
    }

    func cancelNow() {
        guard !didFinish else { return }
        didFinish = true
        window?.makeFirstResponder(nil)
        onCancel()
    }

    func controlTextDidChange(_ obj: Notification) {
        resizeToFitText()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                resizeToFitText()
                return true
            }
            commitNow()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelNow()
            return true
        }
        return false
    }

    func resizeToFitText() {
        let currentFont = font ?? NSFont.systemFont(ofSize: 18, weight: .semibold)
        let sample = stringValue.isEmpty ? "Type…" : stringValue + "  "
        let attr = NSAttributedString(string: sample, attributes: [.font: currentFont])
        let bounding = attr.boundingRect(
            with: NSSize(width: max(80, maxAllowedWidth), height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let newWidth = max(84, min(maxAllowedWidth, ceil(bounding.width) + 16))
        let newHeight = max(ceil(currentFont.pointSize * 1.45) + 6, ceil(bounding.height) + 10)
        let topY = frame.maxY
        frame = NSRect(x: frame.minX, y: topY - newHeight, width: newWidth, height: newHeight)
    }
}

// MARK: - Style Sub-Bar Buttons

@MainActor
private final class SizeDotButton: NSView {
    private let dotDiameter: CGFloat
    private let action: () -> Void
    private var trackingArea: NSTrackingArea?
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }

    var isSelected: Bool = false {
        didSet { needsDisplay = true }
    }

    init(frame: NSRect, dotDiameter: CGFloat, toolTip: String, action: @escaping () -> Void) {
        self.dotDiameter = dotDiameter
        self.action = action
        super.init(frame: frame)
        self.toolTip = toolTip
        wantsLayer = true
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

    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) {
        isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let shouldFire = isPressed && bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if shouldFire { action() }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            let bg = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.36).setFill()
            bg.fill()
            NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.85).setStroke()
            bg.lineWidth = 1.0
            bg.stroke()
        } else if isHovered || isPressed {
            let bg = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            NSColor.white.withAlphaComponent(isPressed ? 0.22 : 0.14).setFill()
            bg.fill()
        }

        let dotRect = NSRect(
            x: bounds.midX - dotDiameter / 2.0,
            y: bounds.midY - dotDiameter / 2.0,
            width: dotDiameter,
            height: dotDiameter
        )
        let dot = NSBezierPath(ovalIn: dotRect)
        (isSelected
            ? NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 1.0)
            : NSColor.white.withAlphaComponent(0.90)).setFill()
        dot.fill()
    }
}

@MainActor
private final class ColorSwatchButton: NSView {
    private let color: AnnotationColor
    private let action: () -> Void
    private var trackingArea: NSTrackingArea?
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isPressed = false { didSet { needsDisplay = true } }

    var isSelected: Bool = false {
        didSet { needsDisplay = true }
    }

    init(frame: NSRect, color: AnnotationColor, action: @escaping () -> Void) {
        self.color = color
        self.action = action
        super.init(frame: frame)
        self.toolTip = color.name
        wantsLayer = true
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

    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) {
        isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let shouldFire = isPressed && bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        if shouldFire { action() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)

        if isSelected {
            let ringRadius: CGFloat = 9.0
            let ring = NSBezierPath(ovalIn: NSRect(
                x: center.x - ringRadius,
                y: center.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            ))
            NSColor.white.withAlphaComponent(0.95).setStroke()
            ring.lineWidth = 1.75
            ring.stroke()
        }

        let fillRadius: CGFloat = isHovered || isPressed ? 7.2 : 6.5
        let swatchRect = NSRect(
            x: center.x - fillRadius,
            y: center.y - fillRadius,
            width: fillRadius * 2,
            height: fillRadius * 2
        )
        let circle = NSBezierPath(ovalIn: swatchRect)
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0).setFill()
        circle.fill()

        // Subtle rim so black swatch stays visible against dark HUD background.
        NSColor.white.withAlphaComponent(0.28).setStroke()
        circle.lineWidth = 0.75
        circle.stroke()
    }
}
