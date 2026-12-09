import AppKit
import SnapScreenCore

enum SelectionOverlayOutcome {
    case copyToClipboard(CGRect, includeShadow: Bool, annotations: [AnnotationItem])
    case saveToFile(CGRect, includeShadow: Bool, annotations: [AnnotationItem])
    case startScrollCapture(CGRect, includeShadow: Bool)
    case cancelled
}

@MainActor
final class SelectionOverlayController {
    private var panels: [SelectionOverlayPanel] = []
    private var views: [SelectionOverlayView] = []
    private var snapshotsByDisplayID: [CGDirectDisplayID: FrozenDisplaySnapshot] = [:]
    private var detectableWindows: [WindowInfo] = []
    private var selectionModel = SelectionModel()
    private var annotationDocument = AnnotationDocument()
    private var isAnnotatingStroke = false
    private var currentMouseGlobal: CGPoint = .zero
    private var isSpacePressed = false
    private var isShiftPressed = false
    private var isOptionPressed = false
    private var optionToggledShadowDuringCurrentHold = false
    private var localEventMonitor: Any?
    private var screenChangeObserver: NSObjectProtocol?
    private var previousFrontmostApp: NSRunningApplication?
    private var completion: ((SelectionOverlayOutcome) -> Void)?

    private var toolbar: SelectionActionToolbar?
    private var styleBar: AnnotationStyleBar?
    private var resolutionBar: SelectionResolutionBar?
    private var inlineTextField: InlineAnnotationTextField?
    private var editingTextAnnotationID: UUID?

    private(set) var includeShadow: Bool = false

    var isActive: Bool {
        !panels.isEmpty
    }

    func beginSelection(
        session: FrozenCaptureSession,
        completion: @escaping @MainActor (SelectionOverlayOutcome) -> Void
    ) {
        guard !isActive else { return }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            completion(.cancelled)
            return
        }

        self.completion = completion
        self.snapshotsByDisplayID = Dictionary(
            uniqueKeysWithValues: session.snapshots.map { ($0.displayID, $0) }
        )
        self.detectableWindows = session.windows
        self.selectionModel.reset()
        self.annotationDocument.reset()
        self.isAnnotatingStroke = false
        self.isSpacePressed = false
        self.isShiftPressed = NSEvent.modifierFlags.contains(.shift)
        self.isOptionPressed = NSEvent.modifierFlags.contains(.option)
        self.includeShadow = self.isOptionPressed
        self.optionToggledShadowDuringCurrentHold = false
        self.currentMouseGlobal = NSEvent.mouseLocation
        self.previousFrontmostApp = NSWorkspace.shared.frontmostApplication

        var createdPanels: [SelectionOverlayPanel] = []
        var createdViews: [SelectionOverlayView] = []

        for screen in screens {
            let displayID = Self.displayID(for: screen)
            let snapshot = displayID.flatMap { snapshotsByDisplayID[$0] }
            let panel = SelectionOverlayPanel(screen: screen)
            let view = SelectionOverlayView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                snapshot: snapshot,
                controller: self
            )
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            createdPanels.append(panel)
            createdViews.append(view)
        }

        self.panels = createdPanels
        self.views = createdViews

        let actionToolbar = SelectionActionToolbar(
            onSelectTool: { [weak self] tool in self?.toggleAnnotationTool(tool) },
            onUndo: { [weak self] in self?.undoAnnotation() },
            onRedo: { [weak self] in self?.redoAnnotation() },
            onCancel: { [weak self] in self?.cancel() },
            onToggleShadow: { [weak self] in self?.toggleShadow() },
            onScrollCapture: { [weak self] in self?.confirmScrollCapture() },
            onSave: { [weak self] in self?.confirmSave() },
            onCopy: { [weak self] in self?.confirmCopy() }
        )
        actionToolbar.isShadowEnabled = includeShadow
        self.toolbar = actionToolbar

        let style = AnnotationStyleBar(
            onSelectStrokeSize: { [weak self] size in self?.selectStrokeSize(size) },
            onSelectColor: { [weak self] color in self?.selectColor(color) }
        )
        style.selectedStrokeSize = annotationDocument.selectedStrokeSize
        style.selectedColor = annotationDocument.selectedColor
        self.styleBar = style

        self.resolutionBar = SelectionResolutionBar(
            onCommitWidth: { [weak self] widthPx in self?.applyEditedWidthPixels(widthPx) },
            onCommitHeight: { [weak self] heightPx in self?.applyEditedHeightPixels(heightPx) },
            onToggleLock: { [weak self] in self?.toggleAspectRatioLock() },
            onSelectPreset: { [weak self] preset in self?.applyAspectRatioPreset(preset) }
        )

        installMonitors()

        // Activate our accessory app so Esc/Enter/Arrow/Option/Space keys go cleanly to our overlay
        // without leaking into the user's underlying editor or terminal.
        NSApp.activate(ignoringOtherApps: true)

        let activeScreen = screenContaining(point: currentMouseGlobal) ?? screens.first
        for panel in createdPanels {
            if panel.targetScreen == activeScreen {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }

        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func cancel() {
        finish(with: .cancelled)
    }

    func toggleShadow() {
        includeShadow.toggle()
        toolbar?.isShadowEnabled = includeShadow
        refreshAllViews()
    }

    func toggleAspectRatioLock() {
        selectionModel.toggleAspectRatioLock()
        updateControlsVisibilityAndPositions()
        refreshAllViews()
    }

    func applyAspectRatioPreset(_ preset: AspectRatioPreset) {
        guard let currentRect = selectionModel.selectionRect else { return }
        selectionModel.lockToAspectRatio(preset.ratio, within: clampBounds(for: currentRect))
        updateControlsVisibilityAndPositions()
        refreshAllViews()
    }

    func toggleAnnotationTool(_ tool: AnnotationTool) {
        commitInlineTextIfNeeded()
        isAnnotatingStroke = false
        annotationDocument.toggleTool(tool)
        syncAnnotationToolbarState()
        updateControlsVisibilityAndPositions()
        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func selectStrokeSize(_ size: AnnotationStrokeSize) {
        annotationDocument.selectedStrokeSize = size
        styleBar?.selectedStrokeSize = size
        if let field = inlineTextField {
            field.font = NSFont.systemFont(ofSize: size.fontSizePoints, weight: .semibold)
            field.resizeToFitText()
        }
    }

    func selectColor(_ color: AnnotationColor) {
        annotationDocument.selectedColor = color
        styleBar?.selectedColor = color
        if let field = inlineTextField {
            field.textColor = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        }
    }

    func undoAnnotation() {
        commitInlineTextIfNeeded()
        isAnnotatingStroke = false
        if annotationDocument.undo() {
            syncAnnotationToolbarState()
            refreshAllViews()
        }
    }

    func redoAnnotation() {
        commitInlineTextIfNeeded()
        isAnnotatingStroke = false
        if annotationDocument.redo() {
            syncAnnotationToolbarState()
            refreshAllViews()
        }
    }

    func confirmCopy() {
        resolutionBar?.finishEditing(commit: true)
        commitInlineTextIfNeeded()
        guard let rect = selectionModel.confirmSelection() else { return }
        finish(with: .copyToClipboard(rect, includeShadow: includeShadow, annotations: annotationDocument.items))
    }

    func confirmSave() {
        resolutionBar?.finishEditing(commit: true)
        commitInlineTextIfNeeded()
        guard let rect = selectionModel.confirmSelection() else { return }
        finish(with: .saveToFile(rect, includeShadow: includeShadow, annotations: annotationDocument.items))
    }

    func confirmScrollCapture() {
        resolutionBar?.finishEditing(commit: true)
        commitInlineTextIfNeeded()
        guard let rect = selectionModel.confirmSelection() else { return }
        finish(with: .startScrollCapture(rect, includeShadow: includeShadow))
    }

    // MARK: - Shared State for Overlay Views

    var phase: SelectionPhase {
        selectionModel.phase
    }

    var isAspectRatioLocked: Bool {
        selectionModel.isAspectRatioLocked
    }

    var renderableAnnotations: [AnnotationItem] {
        annotationDocument.renderableItems
    }

    var activeDraftAnnotationID: UUID? {
        annotationDocument.activeDraft?.id
    }

    var hiddenAnnotationID: UUID? {
        editingTextAnnotationID
    }

    var selectedAnnotation: AnnotationItem? {
        annotationDocument.selectedAnnotation
    }

    var hoveredAnnotation: AnnotationItem? {
        guard phase == .adjusting,
              !isAnnotatingStroke,
              !annotationDocument.isMovingAnnotation,
              inlineTextField == nil,
              !isPointInsideFloatingControl(toolbar),
              !isPointInsideFloatingControl(styleBar),
              !isPointInsideFloatingControl(resolutionBar) else {
            return nil
        }
        guard case .inside = selectionModel.hitTest(point: currentMouseGlobal) else {
            return nil
        }
        return movableAnnotation(at: currentMouseGlobal)
    }

    private func movableAnnotation(at globalPoint: CGPoint) -> AnnotationItem? {
        if let activeTool = annotationDocument.selectedTool, activeTool.prefersDrawingOverExisting {
            return nil
        }
        return annotationDocument.hitTestAnnotation(
            at: globalPoint,
            textMeasure: AnnotationRenderer.measureTextSize
        )
    }

    var activeSelectionGlobalRect: CGRect? {
        selectionModel.selectionRect
    }

    var mouseGlobalLocation: CGPoint {
        currentMouseGlobal
    }

    var shouldShowMagnifier: Bool {
        selectionModel.shouldShowMagnifier
    }

    var hoveredWindow: WindowInfo? {
        guard selectionModel.phase == .idle || selectionModel.isPendingWindowClick else {
            return nil
        }
        return WindowDetector.topmostWindow(at: currentMouseGlobal, in: detectableWindows)
    }

    var hoveredHandle: SelectionHandle? {
        guard phase == .adjusting else { return nil }
        if case .handle(let handle) = selectionModel.hitTest(point: currentMouseGlobal) {
            return handle
        }
        return nil
    }

    func handleMouseMoved(to globalPoint: CGPoint) {
        currentMouseGlobal = globalPoint
        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func handleMouseDown(
        at globalPoint: CGPoint,
        modifierFlags: NSEvent.ModifierFlags,
        clickCount: Int
    ) {
        resolutionBar?.finishEditing(commit: true)
        let hadInlineText = (inlineTextField != nil)
        commitInlineTextIfNeeded()
        currentMouseGlobal = globalPoint
        isShiftPressed = modifierFlags.contains(.shift)

        if phase == .adjusting {
            let hit = selectionModel.hitTest(point: globalPoint)

            // Priority 1: Resize handles stay grabbable even while annotating.
            if case .handle = hit {
                annotationDocument.selectedAnnotationID = nil
                selectionModel.beginInteraction(
                    at: globalPoint,
                    hoveredWindowRect: nil,
                    shiftPressed: isShiftPressed
                )
                updateControlsVisibilityAndPositions()
                updateCursorForCurrentHover()
                refreshAllViews()
                return
            }

            // Priority 2: Grab & move existing annotations (blur, numbers, text, arrows, shapes).
            if hit == .inside, let hitItem = movableAnnotation(at: globalPoint) {
                if clickCount >= 2, case .text = hitItem.kind {
                    spawnInlineTextEditor(editingExisting: hitItem)
                    return
                }
                annotationDocument.beginMoveAnnotation(id: hitItem.id, from: globalPoint)
                updateCursorForCurrentHover()
                refreshAllViews()
                return
            }

            // Priority 3: Active drawing tool inside selection (or guard against accidental outside clicks).
            if let activeTool = annotationDocument.selectedTool {
                switch hit {
                case .inside:
                    annotationDocument.selectedAnnotationID = nil
                    switch activeTool {
                    case .stepNumber:
                        annotationDocument.addStepNumber(at: globalPoint)
                        syncAnnotationToolbarState()
                        refreshAllViews()
                        return
                    case .text:
                        if !hadInlineText {
                            spawnInlineTextEditor(at: globalPoint)
                        }
                        return
                    default:
                        isAnnotatingStroke = true
                        annotationDocument.beginDraft(at: globalPoint)
                        refreshAllViews()
                        return
                    }
                case .outside:
                    annotationDocument.selectedAnnotationID = nil
                    refreshAllViews()
                    return
                case .handle:
                    break
                }
            }

            // Priority 4: No tool active and clicked empty space inside selection.
            annotationDocument.selectedAnnotationID = nil
            if clickCount >= 2, hit == .inside {
                confirmCopy()
                return
            }
        }

        let targetWindow = WindowDetector.topmostWindow(at: globalPoint, in: detectableWindows)
        selectionModel.beginInteraction(
            at: globalPoint,
            hoveredWindowRect: targetWindow?.frameAppKit,
            shiftPressed: isShiftPressed
        )
        updateControlsVisibilityAndPositions()
        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func handleMouseDragged(to globalPoint: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        currentMouseGlobal = globalPoint
        isShiftPressed = modifierFlags.contains(.shift)

        if annotationDocument.isMovingAnnotation {
            annotationDocument.updateMoveAnnotation(to: globalPoint)
            NSCursor.closedHand.set()
            refreshAllViews()
            return
        }

        if isAnnotatingStroke {
            annotationDocument.updateDraft(to: globalPoint, shiftPressed: isShiftPressed)
            refreshAllViews()
            return
        }

        selectionModel.updateDrag(
            to: globalPoint,
            shiftPressed: isShiftPressed,
            spacePressed: isSpacePressed
        )
        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func handleMouseUp(at globalPoint: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        currentMouseGlobal = globalPoint
        isShiftPressed = modifierFlags.contains(.shift)

        if annotationDocument.isMovingAnnotation {
            annotationDocument.updateMoveAnnotation(to: globalPoint)
            annotationDocument.endMoveAnnotation()
            syncAnnotationToolbarState()
            updateCursorForCurrentHover()
            refreshAllViews()
            return
        }

        if isAnnotatingStroke {
            isAnnotatingStroke = false
            annotationDocument.updateDraft(to: globalPoint, shiftPressed: isShiftPressed)
            annotationDocument.commitDraft()
            syncAnnotationToolbarState()
            refreshAllViews()
            return
        }

        selectionModel.updateDrag(
            to: globalPoint,
            shiftPressed: isShiftPressed,
            spacePressed: isSpacePressed
        )
        selectionModel.endInteraction()
        updateControlsVisibilityAndPositions()
        updateCursorForCurrentHover()
        refreshAllViews()
    }

    func handleRightMouseDown() {
        cancel()
    }

    func updateCursorForCurrentHover() {
        if isPointInsideFloatingControl(toolbar)
            || isPointInsideFloatingControl(styleBar)
            || isPointInsideFloatingControl(resolutionBar)
            || isPointInsideFloatingControl(inlineTextField) {
            return
        }

        if annotationDocument.isMovingAnnotation {
            NSCursor.closedHand.set()
            return
        }

        if isAnnotatingStroke {
            NSCursor.crosshair.set()
            return
        }

        switch selectionModel.phase {
        case .idle, .creating:
            NSCursor.crosshair.set()
        case .moving:
            NSCursor.closedHand.set()
        case .resizing(let handle):
            cursor(for: handle).set()
        case .adjusting:
            switch selectionModel.hitTest(point: currentMouseGlobal) {
            case .handle(let handle):
                cursor(for: handle).set()
            case .inside:
                if movableAnnotation(at: currentMouseGlobal) != nil {
                    NSCursor.openHand.set()
                } else if let tool = annotationDocument.selectedTool {
                    switch tool {
                    case .text:
                        NSCursor.iBeam.set()
                    case .stepNumber:
                        NSCursor.pointingHand.set()
                    default:
                        NSCursor.crosshair.set()
                    }
                } else {
                    NSCursor.openHand.set()
                }
            case .outside:
                if annotationDocument.selectedTool != nil {
                    NSCursor.arrow.set()
                } else {
                    NSCursor.crosshair.set()
                }
            }
        }
    }

    func pixelDimensions(for globalSelection: CGRect) -> (width: Int, height: Int) {
        let scale = displayScale(for: globalSelection)
        let w = max(1, Int((globalSelection.width * scale).rounded()))
        let h = max(1, Int((globalSelection.height * scale).rounded()))
        return (w, h)
    }

    // MARK: - Private

    private func isPointInsideFloatingControl(_ control: NSView?) -> Bool {
        guard let control, !control.isHidden, let controlWindow = control.window else {
            return false
        }
        let local = control.convert(
            controlWindow.convertPoint(fromScreen: currentMouseGlobal),
            from: nil
        )
        return control.bounds.contains(local)
    }

    private func displayScale(for globalRect: CGRect) -> CGFloat {
        let topLeftProbe = CGPoint(x: globalRect.minX + 1, y: globalRect.maxY - 1)
        if let screen = screenContaining(point: topLeftProbe),
           let displayID = Self.displayID(for: screen),
           let snapshot = snapshotsByDisplayID[displayID] {
            return max(1.0, snapshot.scale)
        }
        if let snapshot = snapshotsByDisplayID.values.first(where: { $0.frameAppKit.intersects(globalRect) }) {
            return max(1.0, snapshot.scale)
        }
        if let screen = screenContaining(point: topLeftProbe) ?? NSScreen.main {
            return max(1.0, screen.backingScaleFactor)
        }
        return 1.0
    }

    private func clampBounds(for globalRect: CGRect) -> CGRect? {
        let topLeftProbe = CGPoint(x: globalRect.minX + 1, y: globalRect.maxY - 1)
        if let screen = screenContaining(point: topLeftProbe) {
            return screen.frame
        }
        return NSScreen.screens.map(\.frame).reduce(nil) { partial, next in
            partial.map { $0.union(next) } ?? next
        }
    }

    private func applyEditedWidthPixels(_ widthPx: Int) {
        guard let currentRect = selectionModel.selectionRect else { return }
        let scale = displayScale(for: currentRect)
        let widthPoints = CGFloat(widthPx) / scale
        selectionModel.setWidth(widthPoints, within: clampBounds(for: currentRect))
        updateControlsVisibilityAndPositions()
        refreshAllViews()
    }

    private func applyEditedHeightPixels(_ heightPx: Int) {
        guard let currentRect = selectionModel.selectionRect else { return }
        let scale = displayScale(for: currentRect)
        let heightPoints = CGFloat(heightPx) / scale
        selectionModel.setHeight(heightPoints, within: clampBounds(for: currentRect))
        updateControlsVisibilityAndPositions()
        refreshAllViews()
    }

    private func updateControlsVisibilityAndPositions() {
        syncAnnotationToolbarState()
        updateToolbarVisibilityAndPosition()
        updateStyleBarVisibilityAndPosition()
        updateResolutionBarVisibilityAndPosition()
    }

    private func syncAnnotationToolbarState() {
        toolbar?.selectedTool = annotationDocument.selectedTool
        toolbar?.canUndo = annotationDocument.canUndo
        toolbar?.canRedo = annotationDocument.canRedo
        toolbar?.isShadowEnabled = includeShadow
    }

    private func spawnInlineTextEditor(at globalPoint: CGPoint) {
        guard let selection = selectionModel.selectionRect else { return }
        guard let targetView = views.first(where: { $0.window?.frame.contains(globalPoint) == true }),
              let window = targetView.window else {
            return
        }

        let localPoint = window.convertPoint(fromScreen: globalPoint)
        let localSelection = window.convertFromScreen(selection).intersection(targetView.bounds)
        let fontSize = annotationDocument.selectedStrokeSize.fontSizePoints
        let initialHeight = ceil(fontSize * 1.45) + 6
        let maxAllowedWidth = max(90, localSelection.maxX - localPoint.x - 6)
        let initialWidth = min(140, maxAllowedWidth)

        let editorFrame = NSRect(
            x: floor(localPoint.x),
            y: floor(localPoint.y - initialHeight / 2.0),
            width: initialWidth,
            height: initialHeight
        )
        let topLeftGlobal = window.convertPoint(toScreen: NSPoint(x: editorFrame.minX, y: editorFrame.maxY))

        let chosenColor = annotationDocument.selectedColor
        let field = InlineAnnotationTextField(
            frame: editorFrame,
            anchorTopLeftGlobal: topLeftGlobal,
            maxAllowedWidth: maxAllowedWidth,
            color: chosenColor,
            fontSize: fontSize,
            onCommit: { [weak self] text in
                guard let self else { return }
                self.inlineTextField?.removeFromSuperview()
                self.inlineTextField = nil
                self.editingTextAnnotationID = nil
                self.annotationDocument.addText(
                    topLeft: topLeftGlobal,
                    text: text,
                    maxWidth: maxAllowedWidth,
                    color: self.annotationDocument.selectedColor,
                    strokeSize: self.annotationDocument.selectedStrokeSize
                )
                self.syncAnnotationToolbarState()
                self.refreshAllViews()
            },
            onCancel: { [weak self] in
                guard let self else { return }
                self.inlineTextField?.removeFromSuperview()
                self.inlineTextField = nil
                self.editingTextAnnotationID = nil
                self.refreshAllViews()
            }
        )
        editingTextAnnotationID = nil
        targetView.addSubview(field)
        inlineTextField = field
        window.makeKey()
        window.makeFirstResponder(field)
    }

    private func spawnInlineTextEditor(editingExisting item: AnnotationItem) {
        guard case .text(let topLeftGlobal, let existingText, let maxWidth) = item.kind else { return }
        guard let targetView = views.first(where: { $0.window?.frame.contains(topLeftGlobal) == true }),
              let window = targetView.window else {
            return
        }

        let localTopLeft = window.convertPoint(fromScreen: topLeftGlobal)
        let fontSize = item.strokeSize.fontSizePoints
        let measured = AnnotationRenderer.measureTextSize(existingText, fontSize: fontSize, maxWidth: maxWidth)
        let editorWidth = max(84, min(maxWidth, measured.width + 16))
        let editorHeight = max(ceil(fontSize * 1.45) + 6, measured.height + 10)

        let editorFrame = NSRect(
            x: floor(localTopLeft.x),
            y: floor(localTopLeft.y - editorHeight),
            width: editorWidth,
            height: editorHeight
        )

        editingTextAnnotationID = item.id
        annotationDocument.selectedColor = item.color
        annotationDocument.selectedStrokeSize = item.strokeSize
        styleBar?.selectedColor = item.color
        styleBar?.selectedStrokeSize = item.strokeSize

        let field = InlineAnnotationTextField(
            frame: editorFrame,
            anchorTopLeftGlobal: topLeftGlobal,
            maxAllowedWidth: maxWidth,
            color: item.color,
            fontSize: fontSize,
            initialText: existingText,
            onCommit: { [weak self] newText in
                guard let self else { return }
                self.inlineTextField?.removeFromSuperview()
                self.inlineTextField = nil
                self.editingTextAnnotationID = nil
                self.annotationDocument.updateTextAnnotation(
                    id: item.id,
                    newText: newText,
                    color: self.annotationDocument.selectedColor,
                    strokeSize: self.annotationDocument.selectedStrokeSize
                )
                self.syncAnnotationToolbarState()
                self.refreshAllViews()
            },
            onCancel: { [weak self] in
                guard let self else { return }
                self.inlineTextField?.removeFromSuperview()
                self.inlineTextField = nil
                self.editingTextAnnotationID = nil
                self.refreshAllViews()
            }
        )
        targetView.addSubview(field)
        inlineTextField = field
        window.makeKey()
        window.makeFirstResponder(field)
        field.selectText(nil)
        refreshAllViews()
    }

    private func commitInlineTextIfNeeded() {
        guard let field = inlineTextField else { return }
        field.commitNow()
    }

    private func cancelInlineTextIfNeeded() {
        guard let field = inlineTextField else { return }
        field.cancelNow()
    }

    private func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch handle {
            case .topLeft:     position = .topLeft
            case .top:         position = .top
            case .topRight:    position = .topRight
            case .right:       position = .right
            case .bottomRight: position = .bottomRight
            case .bottom:      position = .bottom
            case .bottomLeft:  position = .bottomLeft
            case .left:        position = .left
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }

        switch handle {
        case .top, .bottom:
            return .resizeUpDown
        case .left, .right:
            return .resizeLeftRight
        case .topLeft, .topRight, .bottomRight, .bottomLeft:
            return .crosshair
        }
    }

    private func updateToolbarVisibilityAndPosition() {
        guard let toolbar else { return }

        guard selectionModel.phase == .adjusting,
              let globalSelection = selectionModel.selectionRect else {
            toolbar.isHidden = true
            toolbar.removeFromSuperview()
            return
        }

        let anchorGlobal = CGPoint(x: globalSelection.maxX - 1, y: globalSelection.minY + 1)
        guard let targetView = views.first(where: { $0.window?.frame.contains(anchorGlobal) == true })
            ?? views.first(where: { $0.window?.frame.intersects(globalSelection) == true }),
              let window = targetView.window else {
            toolbar.isHidden = true
            toolbar.removeFromSuperview()
            return
        }

        let localSelection = window.convertFromScreen(globalSelection).intersection(targetView.bounds)
        let toolbarSize = toolbar.frame.size
        let margin: CGFloat = 10

        var x = localSelection.maxX - toolbarSize.width
        var y = localSelection.minY - toolbarSize.height - margin

        // Flip above selection if too close to bottom edge (e.g. near Dock).
        if y < targetView.bounds.minY + margin {
            y = localSelection.maxY + margin
        }
        // If full-height selection, place neatly inside bottom-right.
        if y + toolbarSize.height > targetView.bounds.maxY - margin {
            y = localSelection.minY + 14
            x = localSelection.maxX - toolbarSize.width - 14
        }

        x = max(
            targetView.bounds.minX + margin,
            min(targetView.bounds.maxX - toolbarSize.width - margin, x)
        )
        y = max(
            targetView.bounds.minY + margin,
            min(targetView.bounds.maxY - toolbarSize.height - margin, y)
        )

        if toolbar.superview !== targetView {
            toolbar.removeFromSuperview()
            targetView.addSubview(toolbar)
        }
        toolbar.isShadowEnabled = includeShadow
        toolbar.frame = NSRect(x: floor(x), y: floor(y), width: toolbarSize.width, height: toolbarSize.height)
        toolbar.isHidden = false
    }

    private func updateStyleBarVisibilityAndPosition() {
        guard let styleBar else { return }

        guard selectionModel.phase == .adjusting,
              let tool = annotationDocument.selectedTool,
              let toolbar, !toolbar.isHidden,
              let targetView = toolbar.superview else {
            styleBar.isHidden = true
            styleBar.removeFromSuperview()
            return
        }

        styleBar.showsColorPalette = tool.supportsColor
        styleBar.selectedStrokeSize = annotationDocument.selectedStrokeSize
        styleBar.selectedColor = annotationDocument.selectedColor

        let barSize = styleBar.preferredSize
        let gap: CGFloat = 6
        let margin: CGFloat = 10

        var x = toolbar.frame.minX
        var y = toolbar.frame.minY - barSize.height - gap

        // Flip neatly above the toolbar if near the bottom of the screen.
        if y < targetView.bounds.minY + margin {
            y = toolbar.frame.maxY + gap
        }

        x = max(
            targetView.bounds.minX + margin,
            min(targetView.bounds.maxX - barSize.width - margin, x)
        )
        y = max(
            targetView.bounds.minY + margin,
            min(targetView.bounds.maxY - barSize.height - margin, y)
        )

        if styleBar.superview !== targetView {
            styleBar.removeFromSuperview()
            targetView.addSubview(styleBar)
        }
        styleBar.frame = NSRect(x: floor(x), y: floor(y), width: barSize.width, height: barSize.height)
        styleBar.isHidden = false
    }

    private func updateResolutionBarVisibilityAndPosition() {
        guard let resolutionBar else { return }

        guard selectionModel.phase == .adjusting,
              let globalSelection = selectionModel.selectionRect else {
            resolutionBar.finishEditing(commit: false)
            resolutionBar.isHidden = true
            resolutionBar.removeFromSuperview()
            return
        }

        let topLeftAnchor = CGPoint(x: globalSelection.minX + 1, y: globalSelection.maxY - 1)
        guard let targetView = views.first(where: { $0.window?.frame.contains(topLeftAnchor) == true })
            ?? views.first(where: { $0.window?.frame.intersects(globalSelection) == true }),
              let window = targetView.window else {
            resolutionBar.isHidden = true
            resolutionBar.removeFromSuperview()
            return
        }

        let localSelection = window.convertFromScreen(globalSelection).intersection(targetView.bounds)
        let barSize = SelectionResolutionBar.preferredSize
        let margin: CGFloat = 8

        var x = localSelection.minX
        var y = localSelection.maxY + margin

        // If too close to the top of the screen, nest cleanly inside the top-left corner.
        if y + barSize.height > targetView.bounds.maxY - margin {
            y = localSelection.maxY - barSize.height - margin
            x = localSelection.minX + margin
        }

        x = max(
            targetView.bounds.minX + margin,
            min(targetView.bounds.maxX - barSize.width - margin, x)
        )
        y = max(
            targetView.bounds.minY + margin,
            min(targetView.bounds.maxY - barSize.height - margin, y)
        )

        if resolutionBar.superview !== targetView {
            resolutionBar.removeFromSuperview()
            targetView.addSubview(resolutionBar)
        }

        let dims = pixelDimensions(for: globalSelection)
        resolutionBar.update(
            widthPixels: dims.width,
            heightPixels: dims.height,
            lockedAspectRatio: selectionModel.lockedAspectRatio
        )
        resolutionBar.frame = NSRect(x: floor(x), y: floor(y), width: barSize.width, height: barSize.height)
        resolutionBar.isHidden = false
        if !window.isKeyWindow {
            window.makeKey()
        }
    }

    private func installMonitors() {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyEvent(event)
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
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
    }

    private func handleLocalKeyEvent(_ event: NSEvent) -> NSEvent? {
        if let resolutionBar, resolutionBar.isShowingPresetMenu {
            return event
        }

        if let field = inlineTextField {
            switch event.type {
            case .keyDown:
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if event.keyCode == 53 { // Escape cancels current text annotation
                    field.cancelNow()
                    return nil
                }
                if (event.keyCode == 36 || event.keyCode == 76) && !flags.contains(.shift) {
                    field.commitNow()
                    return nil
                }
                return event
            case .keyUp, .flagsChanged:
                return event
            default:
                return event
            }
        }

        if let resolutionBar, resolutionBar.isEditingText {
            switch event.type {
            case .keyDown:
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if event.keyCode == 53 { // Escape exits field editing without closing overlay
                    resolutionBar.finishEditing(commit: false)
                    return nil
                }
                if event.keyCode == 36 || event.keyCode == 76 { // Enter commits edited size
                    resolutionBar.finishEditing(commit: true)
                    return nil
                }
                if event.keyCode == 48 { // Tab switches between width and height inputs
                    resolutionBar.focusNextField(reverse: flags.contains(.shift))
                    return nil
                }
                return event
            case .keyUp, .flagsChanged:
                return event
            default:
                return event
            }
        }

        switch event.type {
        case .keyDown:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Escape -> cancel move/draft, deselect annotation/tool, or dismiss overlay
            if event.keyCode == 53 {
                if annotationDocument.isMovingAnnotation {
                    annotationDocument.cancelMove()
                    updateCursorForCurrentHover()
                    refreshAllViews()
                } else if isAnnotatingStroke {
                    isAnnotatingStroke = false
                    annotationDocument.cancelDraft()
                    refreshAllViews()
                } else if annotationDocument.selectedAnnotationID != nil {
                    annotationDocument.selectedAnnotationID = nil
                    refreshAllViews()
                } else if annotationDocument.selectedTool != nil {
                    annotationDocument.selectedTool = nil
                    updateControlsVisibilityAndPositions()
                    updateCursorForCurrentHover()
                    refreshAllViews()
                } else {
                    cancel()
                }
                return nil
            }

            // Backspace (51) / Forward Delete (117) -> delete selected annotation
            if event.keyCode == 51 || event.keyCode == 117 {
                if selectionModel.phase == .adjusting, annotationDocument.deleteSelectedAnnotation() {
                    syncAnnotationToolbarState()
                    updateCursorForCurrentHover()
                    refreshAllViews()
                }
                return nil
            }

            // Cmd+Z / Shift+Cmd+Z -> Undo / Redo annotations
            if event.keyCode == 6, flags.contains(.command) {
                if selectionModel.phase == .adjusting {
                    if flags.contains(.shift) {
                        redoAnnotation()
                    } else {
                        undoAnnotation()
                    }
                }
                return nil
            }

            // Return / Enter -> confirm copy in adjusting mode
            if event.keyCode == 36 || event.keyCode == 76 {
                if selectionModel.phase == .adjusting {
                    confirmCopy()
                }
                return nil
            }

            // Cmd+C -> confirm copy in adjusting mode
            if event.keyCode == 8, flags.contains(.command) {
                if selectionModel.phase == .adjusting {
                    confirmCopy()
                }
                return nil
            }

            // Cmd+S -> save PNG in adjusting mode
            if event.keyCode == 1, flags.contains(.command) {
                if selectionModel.phase == .adjusting {
                    confirmSave()
                }
                return nil
            }

            // Space -> hold while creating to translate the selection box
            if event.keyCode == 49 {
                if selectionModel.phase == .creating, !isSpacePressed {
                    isSpacePressed = true
                    selectionModel.updateModifiers(
                        shiftPressed: isShiftPressed,
                        spacePressed: true,
                        pointer: NSEvent.mouseLocation
                    )
                    refreshAllViews()
                }
                return nil
            }

            // Arrow keys in adjusting mode: nudge position (or Option+Arrow to resize)
            if selectionModel.phase == .adjusting, handleArrowKey(event.keyCode, flags: flags) {
                updateControlsVisibilityAndPositions()
                refreshAllViews()
                return nil
            }

            return nil

        case .keyUp:
            if event.keyCode == 49 {
                isSpacePressed = false
                selectionModel.updateModifiers(
                    shiftPressed: isShiftPressed,
                    spacePressed: false,
                    pointer: NSEvent.mouseLocation
                )
                refreshAllViews()
                return nil
            }
            return nil

        case .flagsChanged:
            let shiftNow = event.modifierFlags.contains(.shift)
            let optionNow = event.modifierFlags.contains(.option)
            var needsRefresh = false

            if shiftNow != isShiftPressed {
                isShiftPressed = shiftNow
                selectionModel.updateModifiers(
                    shiftPressed: isShiftPressed,
                    spacePressed: isSpacePressed,
                    pointer: NSEvent.mouseLocation
                )
                needsRefresh = true
            }

            if optionNow != isOptionPressed {
                isOptionPressed = optionNow
                if optionNow {
                    includeShadow.toggle()
                    optionToggledShadowDuringCurrentHold = true
                    toolbar?.isShadowEnabled = includeShadow
                    needsRefresh = true
                } else {
                    optionToggledShadowDuringCurrentHold = false
                }
            }

            if needsRefresh {
                refreshAllViews()
            }
            return event

        default:
            return event
        }
    }

    private func handleArrowKey(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        let isArrow = (keyCode == 123 || keyCode == 124 || keyCode == 125 || keyCode == 126)
        guard isArrow else { return false }

        let step: CGFloat = flags.contains(.shift) ? 10.0 : 1.0
        let isResize = flags.contains(.option)

        // If an annotation is selected (and not Option-resizing selection), nudge the annotation cleanly.
        if !isResize, annotationDocument.selectedAnnotationID != nil {
            let moved: Bool
            switch keyCode {
            case 123: moved = annotationDocument.nudgeSelectedAnnotation(dx: -step, dy: 0)
            case 124: moved = annotationDocument.nudgeSelectedAnnotation(dx: step, dy: 0)
            case 125: moved = annotationDocument.nudgeSelectedAnnotation(dx: 0, dy: -step)
            case 126: moved = annotationDocument.nudgeSelectedAnnotation(dx: 0, dy: step)
            default:  moved = false
            }
            if moved {
                syncAnnotationToolbarState()
            }
            return moved
        }

        // If Option was held specifically for Option+Arrow resize, undo the shadow toggle from that Option press.
        if isResize, optionToggledShadowDuringCurrentHold {
            includeShadow.toggle()
            optionToggledShadowDuringCurrentHold = false
            toolbar?.isShadowEnabled = includeShadow
        }

        switch keyCode {
        case 123: // Left
            if isResize { selectionModel.resizeBy(dWidth: -step, dHeight: 0) }
            else { selectionModel.nudge(dx: -step, dy: 0) }
            return true
        case 124: // Right
            if isResize { selectionModel.resizeBy(dWidth: step, dHeight: 0) }
            else { selectionModel.nudge(dx: step, dy: 0) }
            return true
        case 125: // Down
            if isResize { selectionModel.resizeBy(dWidth: 0, dHeight: step) }
            else { selectionModel.nudge(dx: 0, dy: -step) }
            return true
        case 126: // Up
            if isResize { selectionModel.resizeBy(dWidth: 0, dHeight: -step) }
            else { selectionModel.nudge(dx: 0, dy: step) }
            return true
        default:
            return false
        }
    }

    private func finish(with outcome: SelectionOverlayOutcome) {
        guard isActive else { return }

        removeMonitors()
        NSCursor.arrow.set()

        toolbar?.removeFromSuperview()
        toolbar = nil
        styleBar?.removeFromSuperview()
        styleBar = nil
        cancelInlineTextIfNeeded()
        inlineTextField?.removeFromSuperview()
        inlineTextField = nil
        editingTextAnnotationID = nil
        resolutionBar?.finishEditing(commit: false)
        resolutionBar?.removeFromSuperview()
        resolutionBar = nil

        let activePanels = panels
        panels = []
        views = []
        snapshotsByDisplayID = [:]
        detectableWindows = []
        selectionModel.reset()
        annotationDocument.reset()
        isAnnotatingStroke = false
        isSpacePressed = false
        isShiftPressed = false
        isOptionPressed = false
        optionToggledShadowDuringCurrentHold = false
        includeShadow = false

        for panel in activePanels {
            panel.orderOut(nil)
            panel.close()
        }

        let appToRestore = previousFrontmostApp
        previousFrontmostApp = nil
        if case .saveToFile = outcome {
            // Keep app active so NSSavePanel presents cleanly in front.
        } else if let appToRestore,
                  appToRestore.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            appToRestore.activate()
        }

        let callback = completion
        completion = nil
        callback?(outcome)
    }

    private func refreshAllViews() {
        for view in views {
            view.needsDisplay = true
        }
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

// MARK: - Overlay Panel

private final class SelectionOverlayPanel: NSPanel {
    let targetScreen: NSScreen

    init(screen: NSScreen) {
        self.targetScreen = screen
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        // Stay above Menu Bar (24), Status Bar (25), Dock (20), and fullscreen apps,
        // while keeping strictly below popUpMenu (101) so NSMenu popups always appear in front.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Prevent macOS from pushing the borderless window down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        (contentView as? SelectionOverlayView)?.cancelFromPanel()
    }
}

// MARK: - Overlay Drawing & Input View

private final class SelectionOverlayView: NSView {
    private let snapshot: FrozenDisplaySnapshot?
    private weak var controller: SelectionOverlayController?
    private var trackingArea: NSTrackingArea?

    init(
        frame frameRect: NSRect,
        snapshot: FrozenDisplaySnapshot?,
        controller: SelectionOverlayController
    ) {
        self.snapshot = snapshot
        self.controller = controller
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { snapshot != nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        controller?.updateCursorForCurrentHover()
    }

    override func mouseEntered(with event: NSEvent) {
        controller?.handleMouseMoved(to: NSEvent.mouseLocation)
    }

    override func mouseMoved(with event: NSEvent) {
        controller?.handleMouseMoved(to: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        controller?.handleMouseDown(
            at: NSEvent.mouseLocation,
            modifierFlags: event.modifierFlags,
            clickCount: event.clickCount
        )
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.handleMouseDragged(
            to: NSEvent.mouseLocation,
            modifierFlags: event.modifierFlags
        )
    }

    override func mouseUp(with event: NSEvent) {
        controller?.handleMouseUp(
            at: NSEvent.mouseLocation,
            modifierFlags: event.modifierFlags
        )
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.handleRightMouseDown()
    }

    func cancelFromPanel() {
        controller?.cancel()
    }

    // MARK: - Rendering

    override func draw(_ dirtyRect: NSRect) {
        guard let controller, let window else { return }

        // 1. Frozen display background (1:1 crisp Retina snapshot)
        if let snapshot, let cgContext = NSGraphicsContext.current?.cgContext {
            cgContext.saveGState()
            cgContext.interpolationQuality = .none
            cgContext.draw(snapshot.image, in: bounds)
            cgContext.restoreGState()
        }

        // 2. Heavy dimming exterior + bright cutout for selection or hovered window + annotations
        if let globalSelection = controller.activeSelectionGlobalRect {
            drawSelectionOverlay(
                globalSelection: globalSelection,
                phase: controller.phase,
                hoveredHandle: controller.hoveredHandle,
                includeShadow: controller.includeShadow,
                isAspectRatioLocked: controller.isAspectRatioLocked,
                pixelDimensions: controller.pixelDimensions(for: globalSelection),
                annotations: controller.renderableAnnotations,
                activeDraftID: controller.activeDraftAnnotationID,
                hiddenAnnotationID: controller.hiddenAnnotationID,
                selectedAnnotation: controller.selectedAnnotation,
                hoveredAnnotation: controller.hoveredAnnotation,
                window: window
            )
        } else if let hoveredWindow = controller.hoveredWindow {
            drawHoveredWindowOverlay(
                hoveredWindow: hoveredWindow,
                includeShadow: controller.includeShadow,
                window: window
            )
        } else {
            // Only show the crosshair over a heavily dimmed backdrop.
            NSColor.black.withAlphaComponent(0.60).setFill()
            bounds.fill()
        }

        // 3. Clean pixel magnifier box (no coordinates or color footer)
        if controller.shouldShowMagnifier,
           let snapshot,
           window.frame.contains(controller.mouseGlobalLocation) {
            drawMagnifierBox(
                snapshot: snapshot,
                mouseGlobal: controller.mouseGlobalLocation,
                window: window
            )
        }
    }

    private func drawHoveredWindowOverlay(
        hoveredWindow: WindowInfo,
        includeShadow: Bool,
        window: NSWindow
    ) {
        let localWindowRaw = window.convertFromScreen(hoveredWindow.frameAppKit)
        let clippedLocalWindow = localWindowRaw.intersection(bounds)

        // Heavy dimming outside hovered window so it stands out sharply.
        let dimPath = NSBezierPath(rect: bounds)
        if !clippedLocalWindow.isNull, !clippedLocalWindow.isEmpty {
            if includeShadow {
                let radius = min(10.0, min(clippedLocalWindow.width, clippedLocalWindow.height) * 0.25)
                dimPath.append(NSBezierPath(roundedRect: clippedLocalWindow, xRadius: radius, yRadius: radius))
            } else {
                dimPath.appendRect(clippedLocalWindow)
            }
        }
        dimPath.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.70).setFill()
        dimPath.fill()

        guard !clippedLocalWindow.isNull, !clippedLocalWindow.isEmpty else { return }

        if includeShadow {
            drawShadowPreviewBorder(around: clippedLocalWindow)
        } else {
            let outerBorder = NSBezierPath(rect: clippedLocalWindow.insetBy(dx: 0.75, dy: 0.75))
            outerBorder.lineWidth = 1.5
            NSColor(calibratedRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.96).setStroke()
            outerBorder.stroke()
        }
    }

    private func drawSelectionOverlay(
        globalSelection: CGRect,
        phase: SelectionPhase,
        hoveredHandle: SelectionHandle?,
        includeShadow: Bool,
        isAspectRatioLocked: Bool,
        pixelDimensions: (width: Int, height: Int),
        annotations: [AnnotationItem],
        activeDraftID: UUID?,
        hiddenAnnotationID: UUID?,
        selectedAnnotation: AnnotationItem?,
        hoveredAnnotation: AnnotationItem?,
        window: NSWindow
    ) {
        let localRectRaw = window.convertFromScreen(globalSelection)
        let clippedLocalRect = localRectRaw.intersection(bounds)

        // Render live annotations (and subtle hover/selection outlines) clipped cleanly inside the selection cutout.
        if !annotations.isEmpty,
           !clippedLocalRect.isNull, !clippedLocalRect.isEmpty,
           let cgContext = NSGraphicsContext.current?.cgContext {
            cgContext.saveGState()
            cgContext.clip(to: clippedLocalRect)
            cgContext.translateBy(x: -window.frame.origin.x, y: -window.frame.origin.y)
            AnnotationRenderer.draw(
                annotations: annotations,
                draftID: activeDraftID,
                hiddenID: hiddenAnnotationID,
                in: cgContext,
                sourceImage: snapshot?.image,
                sourceFrameAppKit: snapshot?.frameAppKit,
                displayScale: snapshot?.scale ?? window.backingScaleFactor
            )
            if let selectedAnnotation, selectedAnnotation.id != hiddenAnnotationID {
                AnnotationRenderer.drawSelectionHighlight(
                    for: selectedAnnotation,
                    isSelected: true,
                    in: cgContext
                )
            }
            if let hoveredAnnotation,
               hoveredAnnotation.id != selectedAnnotation?.id,
               hoveredAnnotation.id != hiddenAnnotationID {
                AnnotationRenderer.drawSelectionHighlight(
                    for: hoveredAnnotation,
                    isSelected: false,
                    in: cgContext
                )
            }
            cgContext.restoreGState()
        }

        // Heavy dimming outside selection with even-odd fill so selected pixels stay 100% clear.
        let dimPath = NSBezierPath(rect: bounds)
        if !clippedLocalRect.isNull, !clippedLocalRect.isEmpty {
            if includeShadow {
                let radius = min(10.0, min(clippedLocalRect.width, clippedLocalRect.height) * 0.25)
                dimPath.append(NSBezierPath(roundedRect: clippedLocalRect, xRadius: radius, yRadius: radius))
            } else {
                dimPath.appendRect(clippedLocalRect)
            }
        }
        dimPath.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.75).setFill()
        dimPath.fill()

        guard !clippedLocalRect.isNull, !clippedLocalRect.isEmpty else { return }

        if includeShadow {
            drawShadowPreviewBorder(around: clippedLocalRect)
        } else {
            let borderRect = clippedLocalRect.insetBy(dx: 0.5, dy: 0.5)
            if borderRect.width > 0, borderRect.height > 0 {
                let outerShadow = NSBezierPath(rect: clippedLocalRect.insetBy(dx: -0.5, dy: -0.5))
                outerShadow.lineWidth = 1.0
                NSColor.black.withAlphaComponent(0.60).setStroke()
                outerShadow.stroke()

                let innerBorder = NSBezierPath(rect: borderRect)
                innerBorder.lineWidth = 1.0
                NSColor.white.withAlphaComponent(0.95).setStroke()
                innerBorder.stroke()
            }
        }

        switch phase {
        case .adjusting, .resizing:
            drawResizeHandles(around: clippedLocalRect, hoveredHandle: hoveredHandle, activePhase: phase)
        case .creating, .moving:
            if !includeShadow, clippedLocalRect.width >= 24, clippedLocalRect.height >= 24 {
                drawCornerBrackets(around: clippedLocalRect)
            }
        case .idle:
            break
        }

        // While actively dragging (creating/moving/resizing), render a live readout at the top-left vertex
        // in the same spot where the editable SelectionResolutionBar appears upon release.
        if phase != .adjusting {
            let topLeftAnchor = CGPoint(x: globalSelection.minX + 1, y: globalSelection.maxY - 1)
            let isOwnerScreen = window.frame.contains(topLeftAnchor)
                || !NSScreen.screens.contains(where: { $0.frame.contains(topLeftAnchor) })
            if isOwnerScreen {
                drawLiveResolutionBadge(
                    localSelection: clippedLocalRect,
                    pixelDimensions: pixelDimensions,
                    isLocked: isAspectRatioLocked
                )
            }
        }
    }

    private func drawLiveResolutionBadge(
        localSelection: CGRect,
        pixelDimensions: (width: Int, height: Int),
        isLocked: Bool
    ) {
        let label = "\(pixelDimensions.width) × \(pixelDimensions.height)"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attributed = NSAttributedString(string: label, attributes: attributes)
        let textSize = attributed.size()

        let lockIconWidth: CGFloat = isLocked ? 16.0 : 0.0
        let paddingX: CGFloat = 10.0
        let badgeW = ceil(textSize.width) + paddingX * 2 + lockIconWidth
        let badgeH: CGFloat = 26.0
        let margin: CGFloat = 8.0

        var badgeX = localSelection.minX
        var badgeY = localSelection.maxY + margin

        if badgeY + badgeH > bounds.maxY - margin {
            badgeY = localSelection.maxY - badgeH - margin
            badgeX = localSelection.minX + margin
        }

        badgeX = max(bounds.minX + margin, min(bounds.maxX - badgeW - margin, badgeX))
        badgeY = max(bounds.minY + margin, min(bounds.maxY - badgeH - margin, badgeY))

        let rect = NSRect(x: floor(badgeX), y: floor(badgeY), width: badgeW, height: badgeH)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)

        NSColor(calibratedWhite: 0.09, alpha: 0.88).setFill()
        path.fill()

        NSColor.white.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let textOrigin = NSPoint(
            x: rect.minX + paddingX,
            y: rect.midY - textSize.height / 2.0
        )
        attributed.draw(at: textOrigin)

        if isLocked,
           let lockImg = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
               .withSymbolConfiguration(
                   NSImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
                       .applying(.init(paletteColors: [NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 1.0)]))
               ) {
            let iconRect = NSRect(
                x: rect.maxX - paddingX - lockImg.size.width,
                y: rect.midY - lockImg.size.height / 2.0,
                width: lockImg.size.width,
                height: lockImg.size.height
            )
            lockImg.draw(in: iconRect)
        }
    }

    private func drawShadowPreviewBorder(around rect: CGRect) {
        let radius = min(10.0, min(rect.width, rect.height) * 0.25)
        let borderPath = NSBezierPath(
            roundedRect: rect.insetBy(dx: 0.75, dy: 0.75),
            xRadius: radius,
            yRadius: radius
        )

        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = NSColor(calibratedRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.65)
        glow.shadowBlurRadius = 14
        glow.shadowOffset = NSSize(width: 0, height: -4)
        glow.set()
        borderPath.lineWidth = 1.75
        NSColor(calibratedRed: 0.35, green: 0.74, blue: 1.0, alpha: 0.98).setStroke()
        borderPath.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawResizeHandles(
        around rect: CGRect,
        hoveredHandle: SelectionHandle?,
        activePhase: SelectionPhase
    ) {
        let showMidpoints = rect.width >= 32 && rect.height >= 32
        let handles: [SelectionHandle] = showMidpoints
            ? SelectionHandle.allCases
            : [.topLeft, .topRight, .bottomRight, .bottomLeft]

        let activeResizeHandle: SelectionHandle? = {
            if case .resizing(let h) = activePhase { return h }
            return nil
        }()

        for handle in handles {
            let center = handle.position(in: rect)
            let isEmphasized = (handle == hoveredHandle) || (handle == activeResizeHandle)
            let diameter: CGFloat = isEmphasized ? 10.0 : 8.0
            let handleRect = CGRect(
                x: center.x - diameter / 2.0,
                y: center.y - diameter / 2.0,
                width: diameter,
                height: diameter
            )
            let circle = NSBezierPath(ovalIn: handleRect)

            if isEmphasized {
                NSColor(calibratedRed: 0.06, green: 0.52, blue: 1.0, alpha: 1.0).setFill()
            } else {
                NSColor.white.setFill()
            }
            circle.fill()

            NSColor.black.withAlphaComponent(0.55).setStroke()
            circle.lineWidth = 1.25
            circle.stroke()
        }
    }

    private func drawCornerBrackets(around rect: CGRect) {
        let arm: CGFloat = min(10, min(rect.width, rect.height) * 0.25)
        let insetRect = rect.insetBy(dx: 1.0, dy: 1.0)
        let path = NSBezierPath()
        path.lineWidth = 2.0
        path.lineCapStyle = .square

        path.move(to: NSPoint(x: insetRect.minX, y: insetRect.maxY - arm))
        path.line(to: NSPoint(x: insetRect.minX, y: insetRect.maxY))
        path.line(to: NSPoint(x: insetRect.minX + arm, y: insetRect.maxY))

        path.move(to: NSPoint(x: insetRect.maxX - arm, y: insetRect.maxY))
        path.line(to: NSPoint(x: insetRect.maxX, y: insetRect.maxY))
        path.line(to: NSPoint(x: insetRect.maxX, y: insetRect.maxY - arm))

        path.move(to: NSPoint(x: insetRect.minX, y: insetRect.minY + arm))
        path.line(to: NSPoint(x: insetRect.minX, y: insetRect.minY))
        path.line(to: NSPoint(x: insetRect.minX + arm, y: insetRect.minY))

        path.move(to: NSPoint(x: insetRect.maxX - arm, y: insetRect.minY))
        path.line(to: NSPoint(x: insetRect.maxX, y: insetRect.minY))
        path.line(to: NSPoint(x: insetRect.maxX, y: insetRect.minY + arm))

        NSColor.white.setStroke()
        path.stroke()
    }

    // MARK: - Pure Pixel Magnifier Box

    private func drawMagnifierBox(
        snapshot: FrozenDisplaySnapshot,
        mouseGlobal: CGPoint,
        window: NSWindow
    ) {
        let gridCols = 15
        let gridRows = 15
        guard let sample = MagnifierSampler.sample(
            from: snapshot.image,
            displayFrameAppKit: snapshot.frameAppKit,
            cursorAppKit: mouseGlobal,
            gridWidth: gridCols,
            gridHeight: gridRows
        ) else {
            return
        }

        let cellSize: CGFloat = 8.0
        let boxW = CGFloat(sample.gridWidth) * cellSize   // 120
        let boxH = CGFloat(sample.gridHeight) * cellSize  // 120

        let localMouse = window.convertPoint(fromScreen: mouseGlobal)
        let offset: CGFloat = 20.0
        let screenMargin: CGFloat = 12.0

        var boxX = localMouse.x + offset
        var boxY = localMouse.y - offset - boxH

        if boxX + boxW > bounds.maxX - screenMargin {
            boxX = localMouse.x - offset - boxW
        }
        if boxY < bounds.minY + screenMargin {
            boxY = localMouse.y + offset
        }

        boxX = max(bounds.minX + screenMargin, min(bounds.maxX - boxW - screenMargin, boxX))
        boxY = max(bounds.minY + screenMargin, min(bounds.maxY - boxH - screenMargin, boxY))

        let boxRect = NSRect(x: floor(boxX), y: floor(boxY), width: boxW, height: boxH)
        let cornerRadius: CGFloat = 10.0
        let boxPath = NSBezierPath(roundedRect: boxRect, xRadius: cornerRadius, yRadius: cornerRadius)

        // Drop shadow behind magnifier box
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        NSColor(calibratedWhite: 0.10, alpha: 1.0).setFill()
        boxPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Clip interior to rounded magnifier box
        NSGraphicsContext.saveGraphicsState()
        boxPath.addClip()

        if let cgContext = NSGraphicsContext.current?.cgContext {
            cgContext.saveGState()
            cgContext.interpolationQuality = .none
            cgContext.draw(sample.zoomedImage, in: boxRect)
            cgContext.restoreGState()
        }

        // Hairline pixel grid
        NSColor.white.withAlphaComponent(0.11).setStroke()
        let gridPath = NSBezierPath()
        gridPath.lineWidth = 0.5
        for col in 1..<sample.gridWidth {
            let x = boxRect.minX + CGFloat(col) * cellSize
            gridPath.move(to: NSPoint(x: x, y: boxRect.minY))
            gridPath.line(to: NSPoint(x: x, y: boxRect.maxY))
        }
        for row in 1..<sample.gridHeight {
            let y = boxRect.minY + CGFloat(row) * cellSize
            gridPath.move(to: NSPoint(x: boxRect.minX, y: y))
            gridPath.line(to: NSPoint(x: boxRect.maxX, y: y))
        }
        gridPath.stroke()

        // Center crosshair band & target pixel highlight
        let centerCol = sample.gridWidth / 2
        let centerRow = sample.gridHeight / 2
        let centerCellRect = NSRect(
            x: boxRect.minX + CGFloat(centerCol) * cellSize,
            y: boxRect.minY + CGFloat(centerRow) * cellSize,
            width: cellSize,
            height: cellSize
        )

        NSColor(calibratedRed: 0.06, green: 0.52, blue: 1.0, alpha: 0.22).setFill()
        NSRect(x: centerCellRect.minX, y: boxRect.minY, width: cellSize, height: boxH).fill()
        NSRect(x: boxRect.minX, y: centerCellRect.minY, width: boxW, height: cellSize).fill()

        let targetOuter = NSBezierPath(rect: centerCellRect.insetBy(dx: -0.5, dy: -0.5))
        targetOuter.lineWidth = 1.5
        NSColor(calibratedRed: 0.06, green: 0.52, blue: 1.0, alpha: 0.95).setStroke()
        targetOuter.stroke()

        let targetInner = NSBezierPath(rect: centerCellRect.insetBy(dx: 0.75, dy: 0.75))
        targetInner.lineWidth = 0.75
        NSColor.white.withAlphaComponent(0.95).setStroke()
        targetInner.stroke()

        NSGraphicsContext.restoreGraphicsState()

        // Crisp outer rim
        NSColor.white.withAlphaComponent(0.32).setStroke()
        boxPath.lineWidth = 1.0
        boxPath.stroke()
    }
}
