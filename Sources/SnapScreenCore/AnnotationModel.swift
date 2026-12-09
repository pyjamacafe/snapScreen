import CoreGraphics
import Foundation

public enum AnnotationTool: String, CaseIterable, Sendable, Equatable {
    case rectangle
    case ellipse
    case arrow
    case line
    case pen
    case highlighter
    case mosaic
    case text
    case stepNumber

    public var supportsColor: Bool {
        self != .mosaic
    }

    /// True for freehand tools where dragging over existing annotations should always draw
    /// rather than picking up annotations underneath.
    public var prefersDrawingOverExisting: Bool {
        self == .pen || self == .highlighter
    }

    public var displayName: String {
        switch self {
        case .rectangle:   return "Rectangle"
        case .ellipse:     return "Ellipse"
        case .arrow:       return "Arrow"
        case .line:        return "Line"
        case .pen:         return "Pen"
        case .highlighter: return "Highlighter"
        case .mosaic:      return "Mosaic"
        case .text:        return "Text"
        case .stepNumber:  return "Step Number"
        }
    }
}

public struct AnnotationColor: Sendable, Equatable, Hashable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let name: String

    public init(red: Double, green: Double, blue: Double, name: String) {
        self.red = red
        self.green = green
        self.blue = blue
        self.name = name
    }

    /// Relative perceptual luminance in [0, 1] used to pick contrasting text on step badges/halos.
    public var isLight: Bool {
        (0.299 * red + 0.587 * green + 0.114 * blue) > 0.68
    }

    public static let red = AnnotationColor(red: 0.96, green: 0.24, blue: 0.20, name: "Red")
    public static let orange = AnnotationColor(red: 1.00, green: 0.58, blue: 0.00, name: "Orange")
    public static let yellow = AnnotationColor(red: 1.00, green: 0.84, blue: 0.04, name: "Yellow")
    public static let green = AnnotationColor(red: 0.20, green: 0.78, blue: 0.35, name: "Green")
    public static let blue = AnnotationColor(red: 0.06, green: 0.52, blue: 1.00, name: "Blue")
    public static let white = AnnotationColor(red: 1.00, green: 1.00, blue: 1.00, name: "White")
    public static let black = AnnotationColor(red: 0.10, green: 0.10, blue: 0.12, name: "Black")

    public static let palette: [AnnotationColor] = [
        .red, .orange, .yellow, .green, .blue, .white, .black
    ]
}

public enum AnnotationStrokeSize: Int, CaseIterable, Sendable, Equatable {
    case small = 0
    case medium = 1
    case large = 2

    public var lineWidthPoints: CGFloat {
        switch self {
        case .small:  return 2.0
        case .medium: return 4.0
        case .large:  return 7.0
        }
    }

    public var highlighterWidthPoints: CGFloat {
        switch self {
        case .small:  return 12.0
        case .medium: return 20.0
        case .large:  return 30.0
        }
    }

    public var fontSizePoints: CGFloat {
        switch self {
        case .small:  return 14.0
        case .medium: return 19.0
        case .large:  return 27.0
        }
    }

    public var mosaicBlockSizePoints: CGFloat {
        switch self {
        case .small:  return 7.0
        case .medium: return 12.0
        case .large:  return 18.0
        }
    }

    public var stepBadgeDiameterPoints: CGFloat {
        switch self {
        case .small:  return 22.0
        case .medium: return 28.0
        case .large:  return 36.0
        }
    }
}

public enum AnnotationKind: Sendable, Equatable {
    case rectangle(CGRect)
    case ellipse(CGRect)
    case line(start: CGPoint, end: CGPoint)
    case arrow(start: CGPoint, end: CGPoint)
    case pen(points: [CGPoint])
    case highlighter(points: [CGPoint])
    case mosaic(CGRect)
    case text(topLeft: CGPoint, text: String, maxWidth: CGFloat)
    case stepNumber(center: CGPoint, number: Int)

    public func translated(by delta: CGPoint) -> AnnotationKind {
        let dx = delta.x
        let dy = delta.y
        switch self {
        case .rectangle(let rect):
            return .rectangle(rect.offsetBy(dx: dx, dy: dy))
        case .ellipse(let rect):
            return .ellipse(rect.offsetBy(dx: dx, dy: dy))
        case .mosaic(let rect):
            return .mosaic(rect.offsetBy(dx: dx, dy: dy))
        case .line(let start, let end):
            return .line(
                start: CGPoint(x: start.x + dx, y: start.y + dy),
                end: CGPoint(x: end.x + dx, y: end.y + dy)
            )
        case .arrow(let start, let end):
            return .arrow(
                start: CGPoint(x: start.x + dx, y: start.y + dy),
                end: CGPoint(x: end.x + dx, y: end.y + dy)
            )
        case .pen(let points):
            return .pen(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
        case .highlighter(let points):
            return .highlighter(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
        case .text(let topLeft, let text, let maxWidth):
            return .text(
                topLeft: CGPoint(x: topLeft.x + dx, y: topLeft.y + dy),
                text: text,
                maxWidth: maxWidth
            )
        case .stepNumber(let center, let number):
            return .stepNumber(
                center: CGPoint(x: center.x + dx, y: center.y + dy),
                number: number
            )
        }
    }
}

public struct AnnotationItem: Sendable, Equatable {
    public let id: UUID
    public let kind: AnnotationKind
    public let color: AnnotationColor
    public let strokeSize: AnnotationStrokeSize

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        color: AnnotationColor,
        strokeSize: AnnotationStrokeSize
    ) {
        self.id = id
        self.kind = kind
        self.color = color
        self.strokeSize = strokeSize
    }

    public func translated(by delta: CGPoint) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: kind.translated(by: delta),
            color: color,
            strokeSize: strokeSize
        )
    }

    /// Computes a tight visual bounding box in AppKit global points for hit-testing & selection outlines.
    public func boundingRect(textMeasure: ((String, CGFloat, CGFloat) -> CGSize)? = nil) -> CGRect {
        switch kind {
        case .rectangle(let rect), .ellipse(let rect):
            let pad = strokeSize.lineWidthPoints / 2.0 + 2.0
            return rect.standardized.insetBy(dx: -pad, dy: -pad)

        case .mosaic(let rect):
            return rect.standardized

        case .line(let start, let end):
            let pad = strokeSize.lineWidthPoints / 2.0 + 3.0
            let minX = min(start.x, end.x)
            let minY = min(start.y, end.y)
            return CGRect(
                x: minX,
                y: minY,
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            ).insetBy(dx: -pad, dy: -pad)

        case .arrow(let start, let end):
            let pad = max(8.0, strokeSize.lineWidthPoints * 1.8)
            let minX = min(start.x, end.x)
            let minY = min(start.y, end.y)
            return CGRect(
                x: minX,
                y: minY,
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            ).insetBy(dx: -pad, dy: -pad)

        case .pen(let points):
            let pad = strokeSize.lineWidthPoints / 2.0 + 3.0
            return Self.polylineBounds(points).insetBy(dx: -pad, dy: -pad)

        case .highlighter(let points):
            let pad = strokeSize.highlighterWidthPoints / 2.0 + 2.0
            return Self.polylineBounds(points).insetBy(dx: -pad, dy: -pad)

        case .text(let topLeft, let text, let maxWidth):
            let size: CGSize
            if let textMeasure {
                size = textMeasure(text, strokeSize.fontSizePoints, maxWidth)
            } else {
                let lines = max(1, text.split(separator: "\n", omittingEmptySubsequences: false).count)
                let approxW = min(maxWidth, CGFloat(max(4, text.count)) * strokeSize.fontSizePoints * 0.58)
                let approxH = CGFloat(lines) * strokeSize.fontSizePoints * 1.3
                size = CGSize(width: approxW, height: approxH)
            }
            return CGRect(
                x: topLeft.x,
                y: topLeft.y - size.height,
                width: max(20, size.width),
                height: max(18, size.height)
            )

        case .stepNumber(let center, _):
            let r = strokeSize.stepBadgeDiameterPoints / 2.0 + 2.0
            return CGRect(x: center.x - r, y: center.y - r, width: r * 2.0, height: r * 2.0)
        }
    }

    /// Returns true if `point` (in AppKit global points) directly hits this annotation.
    public func hitTest(
        point: CGPoint,
        textMeasure: ((String, CGFloat, CGFloat) -> CGSize)? = nil
    ) -> Bool {
        switch kind {
        case .stepNumber(let center, _):
            let radius = strokeSize.stepBadgeDiameterPoints / 2.0 + 4.0
            return hypot(point.x - center.x, point.y - center.y) <= radius

        case .mosaic(let rect):
            return rect.standardized.insetBy(dx: -3.0, dy: -3.0).contains(point)

        case .text:
            return boundingRect(textMeasure: textMeasure).insetBy(dx: -4.0, dy: -4.0).contains(point)

        case .rectangle(let rect):
            let r = rect.standardized
            let tol = max(8.0, strokeSize.lineWidthPoints / 2.0 + 5.0)
            let outer = r.insetBy(dx: -tol, dy: -tol)
            guard outer.contains(point) else { return false }
            let inner = r.insetBy(dx: tol, dy: tol)
            if inner.width > 0 && inner.height > 0 && inner.contains(point) {
                return false
            }
            return true

        case .ellipse(let rect):
            let r = rect.standardized
            let rx = r.width / 2.0
            let ry = r.height / 2.0
            guard rx > 0.5, ry > 0.5 else { return false }
            let tol = max(8.0, strokeSize.lineWidthPoints / 2.0 + 5.0)
            let dx = point.x - r.midX
            let dy = point.y - r.midY
            let norm = hypot(dx / rx, dy / ry)
            if norm < 0.001 {
                return min(rx, ry) <= tol
            }
            let approxDist = abs(1.0 - 1.0 / norm) * hypot(dx, dy)
            return approxDist <= tol

        case .line(let start, let end):
            let tol = max(8.0, strokeSize.lineWidthPoints / 2.0 + 5.0)
            return Self.distanceToSegment(point: point, start: start, end: end) <= tol

        case .arrow(let start, let end):
            let tol = max(10.0, strokeSize.lineWidthPoints + 6.0)
            return Self.distanceToSegment(point: point, start: start, end: end) <= tol

        case .pen(let points):
            let tol = max(8.0, strokeSize.lineWidthPoints / 2.0 + 4.0)
            return Self.hitsPolyline(point: point, points: points, tolerance: tol)

        case .highlighter(let points):
            let tol = max(10.0, strokeSize.highlighterWidthPoints / 2.0 + 3.0)
            return Self.hitsPolyline(point: point, points: points, tolerance: tol)
        }
    }

    private static func polylineBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func hitsPolyline(point: CGPoint, points: [CGPoint], tolerance: CGFloat) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 {
            return hypot(point.x - first.x, point.y - first.y) <= tolerance
        }
        for i in 0..<(points.count - 1) {
            if distanceToSegment(point: point, start: points[i], end: points[i + 1]) <= tolerance {
                return true
            }
        }
        return false
    }

    private static func distanceToSegment(point: CGPoint, start: CGPoint, end: CGPoint) -> CGFloat {
        let vx = end.x - start.x
        let vy = end.y - start.y
        let lenSq = vx * vx + vy * vy
        if lenSq < 0.0001 {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let t = max(0, min(1, ((point.x - start.x) * vx + (point.y - start.y) * vy) / lenSq))
        let projX = start.x + t * vx
        let projY = start.y + t * vy
        return hypot(point.x - projX, point.y - projY)
    }
}

/// Pure, unit-testable state machine for managing annotations, active draft strokes,
/// moving/re-editing/deleting existing annotations, tool/style selection, numbered step counters,
/// and snapshot-based Undo/Redo history.
/// All coordinates are stored in AppKit global screen coordinates (origin bottom-left, Y up).
public struct AnnotationDocument: Sendable, Equatable {
    private static let maxHistoryDepth = 100

    public private(set) var items: [AnnotationItem] = []
    private var undoHistory: [[AnnotationItem]] = []
    private var redoHistory: [[AnnotationItem]] = []

    public private(set) var activeDraft: AnnotationItem?
    private var draftStartPoint: CGPoint = .zero

    // Selection & moving state for existing annotations
    public var selectedAnnotationID: UUID?
    public private(set) var movingAnnotationID: UUID?
    private var moveStartPointer: CGPoint = .zero
    private var moveInitialSnapshot: [AnnotationItem] = []
    private var moveInitialItem: AnnotationItem?
    private var didMoveDuringDrag: Bool = false

    public var selectedTool: AnnotationTool?
    public var selectedColor: AnnotationColor = .red
    public var selectedStrokeSize: AnnotationStrokeSize = .medium

    public init() {}

    public var canUndo: Bool { !undoHistory.isEmpty }
    public var canRedo: Bool { !redoHistory.isEmpty }
    public var isDrawingDraft: Bool { activeDraft != nil }
    public var isMovingAnnotation: Bool { movingAnnotationID != nil }

    public var selectedAnnotation: AnnotationItem? {
        guard let id = selectedAnnotationID else { return nil }
        return items.first { $0.id == id }
    }

    /// All committed items plus the active in-progress draft (if any) in draw order.
    public var renderableItems: [AnnotationItem] {
        if let activeDraft {
            return items + [activeDraft]
        }
        return items
    }

    /// Computes the next auto-incrementing step badge number (reuses undone numbers cleanly).
    public var nextStepNumber: Int {
        var maxNumber = 0
        for item in items {
            if case .stepNumber(_, let number) = item.kind {
                maxNumber = max(maxNumber, number)
            }
        }
        return maxNumber + 1
    }

    public mutating func toggleTool(_ tool: AnnotationTool) {
        cancelDraft()
        cancelMove()
        if selectedTool == tool {
            selectedTool = nil
        } else {
            selectedTool = tool
            selectedAnnotationID = nil
        }
    }

    // MARK: - Hit-Testing & Moving Existing Annotations

    /// Finds the topmost existing annotation under `point` (searched front-to-back).
    public func hitTestAnnotation(
        at point: CGPoint,
        textMeasure: ((String, CGFloat, CGFloat) -> CGSize)? = nil
    ) -> AnnotationItem? {
        for item in items.reversed() {
            if item.hitTest(point: point, textMeasure: textMeasure) {
                return item
            }
        }
        return nil
    }

    /// Begins dragging an existing annotation by `id` from `pointer`.
    @discardableResult
    public mutating func beginMoveAnnotation(id: UUID, from pointer: CGPoint) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        cancelDraft()
        selectedAnnotationID = id
        movingAnnotationID = id
        moveStartPointer = pointer
        moveInitialSnapshot = items
        moveInitialItem = item
        didMoveDuringDrag = false
        return true
    }

    /// Updates the position of the annotation currently being dragged.
    public mutating func updateMoveAnnotation(to pointer: CGPoint) {
        guard let movingID = movingAnnotationID,
              let initialItem = moveInitialItem,
              let index = items.firstIndex(where: { $0.id == movingID }) else {
            return
        }
        let delta = CGPoint(x: pointer.x - moveStartPointer.x, y: pointer.y - moveStartPointer.y)
        if hypot(delta.x, delta.y) >= 0.5 {
            didMoveDuringDrag = true
        }
        items[index] = initialItem.translated(by: delta)
    }

    /// Finishes moving the annotation and records a single Undo step if it moved.
    @discardableResult
    public mutating func endMoveAnnotation() -> Bool {
        guard movingAnnotationID != nil else { return false }
        let moved = didMoveDuringDrag
        if moved {
            pushUndoSnapshot(moveInitialSnapshot)
        }
        movingAnnotationID = nil
        moveInitialSnapshot = []
        moveInitialItem = nil
        didMoveDuringDrag = false
        return moved
    }

    public mutating func cancelMove() {
        guard movingAnnotationID != nil else { return }
        items = moveInitialSnapshot
        movingAnnotationID = nil
        moveInitialSnapshot = []
        moveInitialItem = nil
        didMoveDuringDrag = false
    }

    /// Nudges the currently selected annotation by `(dx, dy)` points.
    @discardableResult
    public mutating func nudgeSelectedAnnotation(dx: CGFloat, dy: CGFloat) -> Bool {
        guard let id = selectedAnnotationID,
              let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        pushUndoSnapshot(items)
        items[index] = items[index].translated(by: CGPoint(x: dx, y: dy))
        return true
    }

    /// Deletes the currently selected annotation (with full Undo support).
    @discardableResult
    public mutating func deleteSelectedAnnotation() -> Bool {
        guard let id = selectedAnnotationID,
              let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        pushUndoSnapshot(items)
        items.remove(at: index)
        selectedAnnotationID = nil
        return true
    }

    /// Updates an existing text annotation's contents in place (or deletes it if emptied).
    @discardableResult
    public mutating func updateTextAnnotation(
        id: UUID,
        newText: String,
        color: AnnotationColor? = nil,
        strokeSize: AnnotationStrokeSize? = nil
    ) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        guard case .text(let topLeft, let oldText, let maxWidth) = items[index].kind else { return false }

        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetColor = color ?? items[index].color
        let targetSize = strokeSize ?? items[index].strokeSize

        if cleaned.isEmpty {
            pushUndoSnapshot(items)
            items.remove(at: index)
            if selectedAnnotationID == id { selectedAnnotationID = nil }
            return true
        }

        if cleaned == oldText && targetColor == items[index].color && targetSize == items[index].strokeSize {
            return false
        }

        pushUndoSnapshot(items)
        items[index] = AnnotationItem(
            id: id,
            kind: .text(topLeft: topLeft, text: cleaned, maxWidth: maxWidth),
            color: targetColor,
            strokeSize: targetSize
        )
        return true
    }

    // MARK: - Drawing Drafts

    public mutating func beginDraft(at point: CGPoint) {
        guard let tool = selectedTool else { return }
        selectedAnnotationID = nil
        draftStartPoint = point

        let kind: AnnotationKind
        switch tool {
        case .rectangle:
            kind = .rectangle(CGRect(origin: point, size: .zero))
        case .ellipse:
            kind = .ellipse(CGRect(origin: point, size: .zero))
        case .line:
            kind = .line(start: point, end: point)
        case .arrow:
            kind = .arrow(start: point, end: point)
        case .pen:
            kind = .pen(points: [point])
        case .highlighter:
            kind = .highlighter(points: [point])
        case .mosaic:
            kind = .mosaic(CGRect(origin: point, size: .zero))
        case .text, .stepNumber:
            return
        }

        activeDraft = AnnotationItem(
            kind: kind,
            color: selectedColor,
            strokeSize: selectedStrokeSize
        )
    }

    public mutating func updateDraft(to point: CGPoint, shiftPressed: Bool) {
        guard let draft = activeDraft else { return }

        let updatedKind: AnnotationKind
        switch draft.kind {
        case .rectangle:
            updatedKind = .rectangle(Self.dragRect(from: draftStartPoint, to: point, square: shiftPressed))
        case .ellipse:
            updatedKind = .ellipse(Self.dragRect(from: draftStartPoint, to: point, square: shiftPressed))
        case .mosaic:
            updatedKind = .mosaic(Self.dragRect(from: draftStartPoint, to: point, square: shiftPressed))
        case .line(let start, _):
            let end = shiftPressed ? Self.snapAngle45(from: start, to: point) : point
            updatedKind = .line(start: start, end: end)
        case .arrow(let start, _):
            let end = shiftPressed ? Self.snapAngle45(from: start, to: point) : point
            updatedKind = .arrow(start: start, end: end)
        case .pen(var points):
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                points.append(point)
            }
            updatedKind = .pen(points: points)
        case .highlighter(var points):
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                points.append(point)
            }
            updatedKind = .highlighter(points: points)
        case .text, .stepNumber:
            return
        }

        activeDraft = AnnotationItem(
            id: draft.id,
            kind: updatedKind,
            color: draft.color,
            strokeSize: draft.strokeSize
        )
    }

    @discardableResult
    public mutating func commitDraft() -> Bool {
        guard let draft = activeDraft else { return false }
        activeDraft = nil

        guard Self.isValidCommittedKind(draft.kind) else {
            return false
        }

        pushUndoSnapshot(items)
        items.append(draft)
        return true
    }

    public mutating func cancelDraft() {
        activeDraft = nil
    }

    @discardableResult
    public mutating func addStepNumber(at center: CGPoint) -> AnnotationItem {
        let item = AnnotationItem(
            kind: .stepNumber(center: center, number: nextStepNumber),
            color: selectedColor,
            strokeSize: selectedStrokeSize
        )
        pushUndoSnapshot(items)
        items.append(item)
        return item
    }

    @discardableResult
    public mutating func addText(
        topLeft: CGPoint,
        text: String,
        maxWidth: CGFloat = 600,
        color: AnnotationColor? = nil,
        strokeSize: AnnotationStrokeSize? = nil
    ) -> AnnotationItem? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let item = AnnotationItem(
            kind: .text(topLeft: topLeft, text: cleaned, maxWidth: max(40, maxWidth)),
            color: color ?? selectedColor,
            strokeSize: strokeSize ?? selectedStrokeSize
        )
        pushUndoSnapshot(items)
        items.append(item)
        return item
    }

    @discardableResult
    public mutating func undo() -> Bool {
        cancelDraft()
        cancelMove()
        guard let previous = undoHistory.popLast() else { return false }
        redoHistory.append(items)
        items = previous
        if let selID = selectedAnnotationID, !items.contains(where: { $0.id == selID }) {
            selectedAnnotationID = nil
        }
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        cancelDraft()
        cancelMove()
        guard let next = redoHistory.popLast() else { return false }
        undoHistory.append(items)
        items = next
        if let selID = selectedAnnotationID, !items.contains(where: { $0.id == selID }) {
            selectedAnnotationID = nil
        }
        return true
    }

    public mutating func reset(clearToolSelection: Bool = true) {
        items.removeAll()
        undoHistory.removeAll()
        redoHistory.removeAll()
        activeDraft = nil
        selectedAnnotationID = nil
        movingAnnotationID = nil
        moveInitialSnapshot = []
        moveInitialItem = nil
        didMoveDuringDrag = false
        if clearToolSelection {
            selectedTool = nil
        }
    }

    // MARK: - Private Helpers

    private mutating func pushUndoSnapshot(_ snapshot: [AnnotationItem]) {
        undoHistory.append(snapshot)
        if undoHistory.count > Self.maxHistoryDepth {
            undoHistory.removeFirst()
        }
        redoHistory.removeAll()
    }

    private static func isValidCommittedKind(_ kind: AnnotationKind) -> Bool {
        switch kind {
        case .rectangle(let rect), .ellipse(let rect), .mosaic(let rect):
            return rect.width >= 3.0 && rect.height >= 3.0
        case .line(let start, let end), .arrow(let start, let end):
            return hypot(end.x - start.x, end.y - start.y) >= 4.0
        case .pen(let points), .highlighter(let points):
            return !points.isEmpty
        case .text(_, let text, _):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .stepNumber:
            return true
        }
    }

    private static func dragRect(from start: CGPoint, to end: CGPoint, square: Bool) -> CGRect {
        let resolvedEnd: CGPoint
        if square {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let side = max(abs(dx), abs(dy))
            resolvedEnd = CGPoint(
                x: start.x + (dx >= 0 ? side : -side),
                y: start.y + (dy >= 0 ? side : -side)
            )
        } else {
            resolvedEnd = end
        }
        return CGRect(
            x: min(start.x, resolvedEnd.x),
            y: min(start.y, resolvedEnd.y),
            width: abs(resolvedEnd.x - start.x),
            height: abs(resolvedEnd.y - start.y)
        )
    }

    private static func snapAngle45(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = hypot(dx, dy)
        guard dist > 0.001 else { return end }
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4.0
        let snapped = (angle / step).rounded() * step
        return CGPoint(
            x: start.x + cos(snapped) * dist,
            y: start.y + sin(snapped) * dist
        )
    }
}
