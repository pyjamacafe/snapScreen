import AppKit
import SnapScreenCore

@MainActor
final class SelectionResolutionBar: NSView, NSTextFieldDelegate {
    static let preferredSize = NSSize(width: 162, height: 30)

    private let onCommitWidth: (Int) -> Void
    private let onCommitHeight: (Int) -> Void
    private let onToggleLock: () -> Void
    private let onSelectPreset: (AspectRatioPreset) -> Void

    private let widthField = ResolutionNumericField()
    private let heightField = ResolutionNumericField()
    private var lockButton: LockToggleButton?

    private var lastDisplayedWidth: Int = 0
    private var lastDisplayedHeight: Int = 0
    private var suppressEndEditingCommit = false

    var lockedAspectRatio: CGFloat? = nil {
        didSet {
            lockButton?.lockedAspectRatio = lockedAspectRatio
        }
    }

    var isAspectRatioLocked: Bool {
        lockedAspectRatio != nil
    }

    var isShowingPresetMenu: Bool {
        lockButton?.isShowingMenu ?? false
    }

    var isEditingText: Bool {
        guard let window, let editor = window.firstResponder as? NSTextView else {
            return false
        }
        return editor.delegate === widthField || editor.delegate === heightField
    }

    init(
        onCommitWidth: @escaping (Int) -> Void,
        onCommitHeight: @escaping (Int) -> Void,
        onToggleLock: @escaping () -> Void,
        onSelectPreset: @escaping (AspectRatioPreset) -> Void
    ) {
        self.onCommitWidth = onCommitWidth
        self.onCommitHeight = onCommitHeight
        self.onToggleLock = onToggleLock
        self.onSelectPreset = onSelectPreset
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

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func mouseMoved(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    func update(widthPixels: Int, heightPixels: Int, lockedAspectRatio: CGFloat?) {
        lastDisplayedWidth = max(1, widthPixels)
        lastDisplayedHeight = max(1, heightPixels)
        self.lockedAspectRatio = lockedAspectRatio

        if !isFieldActivelyEditing(widthField) {
            widthField.stringValue = "\(lastDisplayedWidth)"
        }
        if !isFieldActivelyEditing(heightField) {
            heightField.stringValue = "\(lastDisplayedHeight)"
        }
    }

    /// Ends any active text edit, either committing the typed dimension or restoring the last real value.
    func finishEditing(commit: Bool) {
        guard isEditingText else { return }
        if !commit {
            suppressEndEditingCommit = true
            widthField.stringValue = "\(lastDisplayedWidth)"
            heightField.stringValue = "\(lastDisplayedHeight)"
        } else {
            commitActiveField()
        }
        window?.makeFirstResponder(nil)
        suppressEndEditingCommit = false
    }

    /// Commits current field and moves focus to the sibling dimension field.
    func focusNextField(reverse: Bool = false) {
        guard let window else { return }
        let editingWidth = isFieldActivelyEditing(widthField)
        let editingHeight = isFieldActivelyEditing(heightField)
        commitActiveField()

        if editingWidth && !reverse {
            window.makeFirstResponder(heightField)
            heightField.selectText(nil)
        } else if editingHeight && reverse {
            window.makeFirstResponder(widthField)
            widthField.selectText(nil)
        } else if editingWidth && reverse {
            window.makeFirstResponder(heightField)
            heightField.selectText(nil)
        } else {
            window.makeFirstResponder(widthField)
            widthField.selectText(nil)
        }
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let filtered = String(field.stringValue.filter(\.isNumber).prefix(5))
        if filtered != field.stringValue {
            field.stringValue = filtered
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !suppressEndEditingCommit else { return }
        guard let field = obj.object as? NSTextField else { return }
        commit(field: field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishEditing(commit: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishEditing(commit: false)
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            focusNextField(reverse: false)
            return true
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            focusNextField(reverse: true)
            return true
        }
        return false
    }

    // MARK: - Private

    private func isFieldActivelyEditing(_ field: NSTextField) -> Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.delegate === field
    }

    private func commitActiveField() {
        if isFieldActivelyEditing(widthField) {
            commit(field: widthField)
        } else if isFieldActivelyEditing(heightField) {
            commit(field: heightField)
        }
    }

    private func commit(field: NSTextField) {
        let digits = field.stringValue.filter(\.isNumber)
        if field === widthField {
            if let value = Int(digits), value > 0 {
                if value != lastDisplayedWidth {
                    onCommitWidth(value)
                }
            } else {
                widthField.stringValue = "\(lastDisplayedWidth)"
            }
        } else if field === heightField {
            if let value = Int(digits), value > 0 {
                if value != lastDisplayedHeight {
                    onCommitHeight(value)
                }
            } else {
                heightField.stringValue = "\(lastDisplayedHeight)"
            }
        }
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        let backdrop = NSVisualEffectView(frame: bounds)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.blendingMode = .withinWindow
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 8
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.88).cgColor
        backdrop.layer?.borderWidth = 1.0
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        addSubview(backdrop)

        configureNumericField(widthField, frame: NSRect(x: 6, y: 4, width: 52, height: 22), toolTip: "Width (px)")
        backdrop.addSubview(widthField)

        let timesLabel = NSTextField(labelWithString: "×")
        timesLabel.alignment = .center
        timesLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        timesLabel.textColor = NSColor.white.withAlphaComponent(0.60)
        timesLabel.frame = NSRect(x: 60, y: 7, width: 12, height: 16)
        backdrop.addSubview(timesLabel)

        configureNumericField(heightField, frame: NSRect(x: 74, y: 4, width: 52, height: 22), toolTip: "Height (px)")
        backdrop.addSubview(heightField)

        let lockBtn = LockToggleButton(
            frame: NSRect(x: 132, y: 4, width: 24, height: 22),
            onToggle: { [weak self] in
                guard let self else { return }
                self.finishEditing(commit: true)
                self.onToggleLock()
            },
            onSelectPreset: { [weak self] preset in
                guard let self else { return }
                self.finishEditing(commit: true)
                self.onSelectPreset(preset)
            }
        )
        lockBtn.lockedAspectRatio = lockedAspectRatio
        self.lockButton = lockBtn
        backdrop.addSubview(lockBtn)
    }

    private func configureNumericField(_ field: ResolutionNumericField, frame: NSRect, toolTip: String) {
        field.frame = frame
        field.delegate = self
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .center
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        field.textColor = .white
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byClipping
        field.toolTip = toolTip
        field.wantsLayer = true
        field.layer?.cornerRadius = 5
        field.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        field.layer?.borderWidth = 0.75
        field.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
    }
}

// MARK: - Custom Numeric Field (Auto-select & vertically centered baseline)

private final class ResolutionNumericField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.cell = VerticallyCenteredTextFieldCell(textCell: "")
        self.cell?.isEditable = true
        self.cell?.isSelectable = true
        self.cell?.isScrollable = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.iBeam.set()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        selectText(nil)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            layer?.borderColor = NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.90).cgColor
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        }
        return result
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
    }
}

private final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let base = super.drawingRect(forBounds: rect)
        let textSize = cellSize(forBounds: rect)
        let deltaY = max(0, (base.height - textSize.height) / 2.0)
        return NSRect(x: base.origin.x, y: base.origin.y + deltaY, width: base.width, height: textSize.height)
    }

    override func edit(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        super.select(
            withFrame: drawingRect(forBounds: rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}

// MARK: - Aspect Ratio Lock Toggle Button (Short-Click Toggle + Long-Press Preset Menu)

@MainActor
private final class LockToggleButton: NSView {
    private static let longPressDuration: TimeInterval = 0.35

    private let onToggle: () -> Void
    private let onSelectPreset: (AspectRatioPreset) -> Void
    private var trackingArea: NSTrackingArea?
    private let iconView = NSImageView()
    private var longPressWorkItem: DispatchWorkItem?
    private var didShowMenuForCurrentPress = false

    private(set) var isShowingMenu = false
    private var isHovered = false { didSet { updateAppearance() } }
    private var isPressed = false { didSet { updateAppearance() } }

    var lockedAspectRatio: CGFloat? = nil {
        didSet {
            toolTip = isLocked
                ? "Unlock Aspect Ratio · Hold for presets"
                : "Lock Aspect Ratio · Hold for presets"
            updateAppearance()
        }
    }

    private var isLocked: Bool {
        lockedAspectRatio != nil
    }

    init(
        frame: NSRect,
        onToggle: @escaping () -> Void,
        onSelectPreset: @escaping (AspectRatioPreset) -> Void
    ) {
        self.onToggle = onToggle
        self.onSelectPreset = onSelectPreset
        super.init(frame: frame)
        self.toolTip = "Lock Aspect Ratio · Hold for presets"
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.masksToBounds = true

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
        if !isShowingMenu {
            cancelLongPressTimer()
            isPressed = false
        }
    }

    override func mouseDown(with event: NSEvent) {
        didShowMenuForCurrentPress = false
        isPressed = true
        cancelLongPressTimer()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isPressed else { return }
            self.didShowMenuForCurrentPress = true
            self.presentPresetMenu()
        }
        longPressWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longPressDuration, execute: workItem)
    }

    override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        isPressed = inside
        if !inside {
            cancelLongPressTimer()
        }
    }

    override func mouseUp(with event: NSEvent) {
        cancelLongPressTimer()
        let local = convert(event.locationInWindow, from: nil)
        let shouldToggle = isPressed && !didShowMenuForCurrentPress && bounds.contains(local)
        isPressed = false
        didShowMenuForCurrentPress = false
        if shouldToggle {
            onToggle()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelLongPressTimer()
        presentPresetMenu()
    }

    // MARK: - Preset Menu

    private func cancelLongPressTimer() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
    }

    private func presentPresetMenu() {
        let menu = NSMenu(title: "Aspect Ratio Presets")
        menu.appearance = NSAppearance(named: .darkAqua)

        let header = NSMenuItem(title: "Aspect Ratio Presets", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        for (index, preset) in AspectRatioPreset.standardPresets.enumerated() {
            let item = NSMenuItem(
                title: "\(preset.title)  (\(preset.subtitle))",
                action: #selector(presetItemClicked(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            if let lockedRatio = lockedAspectRatio, preset.matches(ratio: lockedRatio) {
                item.state = .on
            }
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let toggleItem = NSMenuItem(
            title: isLocked ? "Unlock Aspect Ratio" : "Lock Current Ratio",
            action: #selector(toggleLockItemClicked),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        isShowingMenu = true
        NSCursor.arrow.set()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
        isShowingMenu = false
        isPressed = false
    }

    @objc private func presetItemClicked(_ sender: NSMenuItem) {
        let presets = AspectRatioPreset.standardPresets
        guard presets.indices.contains(sender.tag) else { return }
        onSelectPreset(presets[sender.tag])
    }

    @objc private func toggleLockItemClicked() {
        onToggle()
    }

    private func updateAppearance() {
        let symbolName = isLocked ? "lock.fill" : "lock.open"
        let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config)

        if isLocked {
            layer?.backgroundColor = (isPressed
                ? NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.55)
                : NSColor(calibratedRed: 0.06, green: 0.49, blue: 0.98, alpha: 0.36)).cgColor
            layer?.borderColor = NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.85).cgColor
            layer?.borderWidth = 1.0
            iconView.contentTintColor = NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 1.0)
        } else {
            let bg: NSColor = isPressed
                ? NSColor.white.withAlphaComponent(0.22)
                : (isHovered ? NSColor.white.withAlphaComponent(0.14) : .clear)
            layer?.backgroundColor = bg.cgColor
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.70)
        }
    }
}
