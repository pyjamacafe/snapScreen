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
}

/// Pure, unit-testable state machine for managing annotations, active draft strokes,
/// tool/style selection, numbered step counters, and Undo/Redo history.
/// All coordinates are stored in AppKit global screen coordinates (origin bottom-left, Y up).
public struct AnnotationDocument: Sendable, Equatable {
    public private(set) var items: [AnnotationItem] = []
    private var redoStack: [AnnotationItem] = []

    public private(set) var activeDraft: AnnotationItem?
    private var draftStartPoint: CGPoint = .zero

    public var selectedTool: AnnotationTool?
    public var selectedColor: AnnotationColor = .red
    public var selectedStrokeSize: AnnotationStrokeSize = .medium

    public init() {}

    public var canUndo: Bool { !items.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isDrawingDraft: Bool { activeDraft != nil }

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
        if selectedTool == tool {
            selectedTool = nil
        } else {
            selectedTool = tool
        }
    }

    public mutating func beginDraft(at point: CGPoint) {
        guard let tool = selectedTool else { return }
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

        items.append(draft)
        redoStack.removeAll()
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
        items.append(item)
        redoStack.removeAll()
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
        items.append(item)
        redoStack.removeAll()
        return item
    }

    @discardableResult
    public mutating func undo() -> Bool {
        cancelDraft()
        guard let removed = items.popLast() else { return false }
        redoStack.append(removed)
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        cancelDraft()
        guard let restored = redoStack.popLast() else { return false }
        items.append(restored)
        return true
    }

    public mutating func reset(clearToolSelection: Bool = true) {
        items.removeAll()
        redoStack.removeAll()
        activeDraft = nil
        if clearToolSelection {
            selectedTool = nil
        }
    }

    // MARK: - Geometry Helpers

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
