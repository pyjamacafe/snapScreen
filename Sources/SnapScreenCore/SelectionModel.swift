import CoreGraphics
import Foundation

public struct AspectRatioPreset: Sendable, Equatable, Hashable {
    public let title: String
    public let subtitle: String
    public let widthRatio: CGFloat
    public let heightRatio: CGFloat

    public var ratio: CGFloat {
        widthRatio / heightRatio
    }

    public init(title: String, subtitle: String, widthRatio: CGFloat, heightRatio: CGFloat) {
        self.title = title
        self.subtitle = subtitle
        self.widthRatio = widthRatio
        self.heightRatio = heightRatio
    }

    public func matches(ratio otherRatio: CGFloat, tolerance: CGFloat = 0.005) -> Bool {
        abs(ratio - otherRatio) <= tolerance
    }

    public static let standardPresets: [AspectRatioPreset] = [
        AspectRatioPreset(title: "16:9", subtitle: "Widescreen", widthRatio: 16, heightRatio: 9),
        AspectRatioPreset(title: "16:10", subtitle: "Display", widthRatio: 16, heightRatio: 10),
        AspectRatioPreset(title: "4:3", subtitle: "Classic", widthRatio: 4, heightRatio: 3),
        AspectRatioPreset(title: "3:2", subtitle: "Photo", widthRatio: 3, heightRatio: 2),
        AspectRatioPreset(title: "1:1", subtitle: "Square", widthRatio: 1, heightRatio: 1),
        AspectRatioPreset(title: "4:5", subtitle: "Portrait", widthRatio: 4, heightRatio: 5),
        AspectRatioPreset(title: "9:16", subtitle: "Vertical", widthRatio: 9, heightRatio: 16)
    ]
}

public enum SelectionHandle: CaseIterable, Sendable, Equatable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    public var isCorner: Bool {
        switch self {
        case .topLeft, .topRight, .bottomRight, .bottomLeft:
            return true
        case .top, .right, .bottom, .left:
            return false
        }
    }

    public func position(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.maxY)
        case .top:         return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.minY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        }
    }
}

public enum SelectionHitZone: Sendable, Equatable {
    case handle(SelectionHandle)
    case inside
    case outside
}

public enum SelectionPhase: Sendable, Equatable {
    case idle
    case creating
    case adjusting
    case moving
    case resizing(SelectionHandle)
}

/// Pure state machine for interactive rectangular area & window selection, supporting:
/// - Click (without dragging past `dragThreshold`) on a hovered window to select it
/// - Click-and-drag to create a freeform or aspect-locked region (with Shift for 1:1 square, Space to reposition)
/// - Post-selection modification via 8 corner/edge resize handles, interior dragging,
///   edge-perimeter grabbing, direct width/height editing, aspect-ratio locking, and keyboard nudging
/// Operates in AppKit global screen coordinates (origin bottom-left, Y upward).
public struct SelectionModel: Sendable, Equatable {
    public static let defaultMinimumDimension: CGFloat = 3.0
    public static let defaultDragThreshold: CGFloat = 4.0

    public let minimumDimension: CGFloat
    public let dragThreshold: CGFloat
    public private(set) var phase: SelectionPhase = .idle

    // Aspect ratio lock (width / height)
    public private(set) var lockedAspectRatio: CGFloat?

    // Creation & click-vs-drag state
    public private(set) var anchorPoint: CGPoint = .zero
    public private(set) var rawEndPoint: CGPoint = .zero
    public private(set) var isSquareConstrained: Bool = false
    public private(set) var isRepositioning: Bool = false
    private var lastRepositionPointer: CGPoint = .zero
    private var pendingClickWindowRect: CGRect?
    private var hasExceededDragThreshold: Bool = false

    // Adjusting / moving / resizing state
    private var committedRect: CGRect?
    private var interactionInitialRect: CGRect = .zero
    private var interactionStartPointer: CGPoint = .zero
    private var activeResizePointer: CGPoint = .zero

    public init(
        minimumDimension: CGFloat = SelectionModel.defaultMinimumDimension,
        dragThreshold: CGFloat = SelectionModel.defaultDragThreshold
    ) {
        self.minimumDimension = minimumDimension
        self.dragThreshold = dragThreshold
    }

    public var isAspectRatioLocked: Bool {
        lockedAspectRatio != nil
    }

    /// True while a mouse drag is actively creating, moving, or resizing a selection.
    public var isDragging: Bool {
        switch phase {
        case .creating, .moving, .resizing:
            return true
        case .idle, .adjusting:
            return false
        }
    }

    /// True during mouseDown over a hovered window before the pointer has moved past `dragThreshold`.
    public var isPendingWindowClick: Bool {
        phase == .creating && !hasExceededDragThreshold && pendingClickWindowRect != nil
    }

    /// True when the magnifier loupe should be shown to assist pixel-accurate placement.
    public var shouldShowMagnifier: Bool {
        switch phase {
        case .idle, .creating, .resizing:
            return true
        case .adjusting, .moving:
            return false
        }
    }

    /// The current active selection rectangle in AppKit global coordinates, if any.
    public var selectionRect: CGRect? {
        switch phase {
        case .idle:
            return nil
        case .creating:
            if isPendingWindowClick {
                return nil
            }
            return computeCreatingRect()
        case .adjusting, .moving:
            return committedRect
        case .resizing(let handle):
            return computeResizedRect(
                initialRect: interactionInitialRect,
                handle: handle,
                pointer: activeResizePointer,
                constrainAspect: isSquareConstrained
            )
        }
    }

    // MARK: - Aspect Ratio Lock & Explicit Resolution Editing

    public mutating func toggleAspectRatioLock() {
        if lockedAspectRatio != nil {
            lockedAspectRatio = nil
        } else if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            lockedAspectRatio = rect.width / rect.height
        }
    }

    public mutating func setAspectRatioLocked(_ locked: Bool) {
        if locked {
            if let rect = selectionRect, rect.width > 0, rect.height > 0 {
                lockedAspectRatio = rect.width / rect.height
            }
        } else {
            lockedAspectRatio = nil
        }
    }

    /// Locks the selection to an explicit aspect ratio (`width / height`) and immediately resizes
    /// the current `.adjusting` rectangle cleanly to match it (anchored at the top-left vertex).
    public mutating func lockToAspectRatio(_ ratio: CGFloat, within bounds: CGRect? = nil) {
        guard ratio > 0 else { return }
        lockedAspectRatio = ratio
        guard phase == .adjusting, let rect = committedRect else { return }

        let targetWidth: CGFloat
        let targetHeight: CGFloat
        if ratio >= 1.0 {
            targetWidth = max(minimumDimension, rect.width)
            targetHeight = max(minimumDimension, targetWidth / ratio)
        } else {
            targetHeight = max(minimumDimension, rect.height)
            targetWidth = max(minimumDimension, targetHeight * ratio)
        }

        applyExplicitSize(width: targetWidth, height: targetHeight, within: bounds)
    }

    /// Sets an explicit width (in AppKit points) while in `.adjusting` mode.
    /// If aspect ratio is locked, proportionally updates height to match `lockedAspectRatio`.
    public mutating func setWidth(_ newWidth: CGFloat, within bounds: CGRect? = nil) {
        guard phase == .adjusting, let rect = committedRect else { return }
        let targetWidth = max(minimumDimension, newWidth)
        let targetHeight: CGFloat
        if let ratio = lockedAspectRatio, ratio > 0 {
            targetHeight = max(minimumDimension, targetWidth / ratio)
        } else {
            targetHeight = rect.height
        }
        applyExplicitSize(width: targetWidth, height: targetHeight, within: bounds)
    }

    /// Sets an explicit height (in AppKit points) while in `.adjusting` mode.
    /// If aspect ratio is locked, proportionally updates width to match `lockedAspectRatio`.
    public mutating func setHeight(_ newHeight: CGFloat, within bounds: CGRect? = nil) {
        guard phase == .adjusting, let rect = committedRect else { return }
        let targetHeight = max(minimumDimension, newHeight)
        let targetWidth: CGFloat
        if let ratio = lockedAspectRatio, ratio > 0 {
            targetWidth = max(minimumDimension, targetHeight * ratio)
        } else {
            targetWidth = rect.width
        }
        applyExplicitSize(width: targetWidth, height: targetHeight, within: bounds)
    }

    /// Sets both width and height (in AppKit points) anchored at the top-left vertex,
    /// optionally clamping inside `bounds`. Updates `lockedAspectRatio` if currently locked.
    public mutating func setSize(width: CGFloat, height: CGFloat, within bounds: CGRect? = nil) {
        guard phase == .adjusting else { return }
        let w = max(minimumDimension, width)
        let h = max(minimumDimension, height)
        if lockedAspectRatio != nil {
            lockedAspectRatio = w / h
        }
        applyExplicitSize(width: w, height: h, within: bounds)
    }

    private mutating func applyExplicitSize(width: CGFloat, height: CGFloat, within bounds: CGRect?) {
        guard let rect = committedRect else { return }
        var w = max(minimumDimension, width)
        var h = max(minimumDimension, height)

        if let bounds, bounds.width > 0, bounds.height > 0 {
            if let ratio = lockedAspectRatio, ratio > 0 {
                if w > bounds.width {
                    w = bounds.width
                    h = max(minimumDimension, w / ratio)
                }
                if h > bounds.height {
                    h = bounds.height
                    w = max(minimumDimension, h * ratio)
                }
            } else {
                w = min(w, bounds.width)
                h = min(h, bounds.height)
            }
        }

        // Keep top-left vertex (minX, maxY) anchored so the resolution pill stays steady.
        var originX = rect.minX
        var originY = rect.maxY - h

        if let bounds, bounds.width > 0, bounds.height > 0 {
            if originX + w > bounds.maxX {
                originX = bounds.maxX - w
            }
            if originX < bounds.minX {
                originX = bounds.minX
            }
            if originY < bounds.minY {
                originY = bounds.minY
            }
            if originY + h > bounds.maxY {
                originY = bounds.maxY - h
            }
        }

        committedRect = CGRect(x: originX, y: originY, width: w, height: h)
    }

    // MARK: - Hit Testing

    /// Hit-tests `point` against the current selection's handles, edges, interior, or exterior.
    public func hitTest(
        point: CGPoint,
        handleTolerance: CGFloat = 9.0,
        edgeTolerance: CGFloat = 5.0
    ) -> SelectionHitZone {
        guard let rect = selectionRect, phase == .adjusting else {
            return .outside
        }

        // Priority 1: Corner handles (always grabbable even on small boxes)
        let corners: [SelectionHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        for corner in corners {
            let pos = corner.position(in: rect)
            if abs(point.x - pos.x) <= handleTolerance && abs(point.y - pos.y) <= handleTolerance {
                return .handle(corner)
            }
        }

        // Priority 2: Midpoint edge handles
        let midpoints: [SelectionHandle] = [.top, .right, .bottom, .left]
        for midpoint in midpoints {
            let pos = midpoint.position(in: rect)
            if abs(point.x - pos.x) <= handleTolerance && abs(point.y - pos.y) <= handleTolerance {
                return .handle(midpoint)
            }
        }

        // Priority 3: Entire perimeter lines for effortless edge grabbing
        if point.x >= rect.minX - edgeTolerance && point.x <= rect.maxX + edgeTolerance {
            if abs(point.y - rect.maxY) <= edgeTolerance { return .handle(.top) }
            if abs(point.y - rect.minY) <= edgeTolerance { return .handle(.bottom) }
        }
        if point.y >= rect.minY - edgeTolerance && point.y <= rect.maxY + edgeTolerance {
            if abs(point.x - rect.minX) <= edgeTolerance { return .handle(.left) }
            if abs(point.x - rect.maxX) <= edgeTolerance { return .handle(.right) }
        }

        // Priority 4: Interior (drag to move)
        if rect.contains(point) {
            return .inside
        }

        return .outside
    }

    // MARK: - Pointer Lifecycle

    /// Begins creating, clicking a window, moving, or resizing depending on current phase and hit-test zone.
    public mutating func beginInteraction(
        at point: CGPoint,
        hoveredWindowRect: CGRect? = nil,
        shiftPressed: Bool = false,
        handleTolerance: CGFloat = 9.0,
        edgeTolerance: CGFloat = 5.0
    ) {
        switch phase {
        case .idle, .creating, .moving, .resizing:
            beginDrag(at: point, hoveredWindowRect: hoveredWindowRect, shiftPressed: shiftPressed)

        case .adjusting:
            guard let currentRect = committedRect else {
                beginDrag(at: point, hoveredWindowRect: hoveredWindowRect, shiftPressed: shiftPressed)
                return
            }

            switch hitTest(point: point, handleTolerance: handleTolerance, edgeTolerance: edgeTolerance) {
            case .handle(let handle):
                phase = .resizing(handle)
                interactionInitialRect = currentRect
                interactionStartPointer = point
                activeResizePointer = point
                isSquareConstrained = shiftPressed
                pendingClickWindowRect = nil
                hasExceededDragThreshold = false

            case .inside:
                phase = .moving
                interactionInitialRect = currentRect
                interactionStartPointer = point
                pendingClickWindowRect = nil
                hasExceededDragThreshold = false

            case .outside:
                beginDrag(at: point, hoveredWindowRect: hoveredWindowRect, shiftPressed: shiftPressed)
            }
        }
    }

    /// Starts a fresh rectangular selection drag (or potential window click) at `point`.
    public mutating func beginDrag(
        at point: CGPoint,
        hoveredWindowRect: CGRect? = nil,
        shiftPressed: Bool = false
    ) {
        phase = .creating
        committedRect = nil
        anchorPoint = point
        rawEndPoint = point
        isSquareConstrained = shiftPressed
        isRepositioning = false
        lastRepositionPointer = point
        pendingClickWindowRect = hoveredWindowRect?.standardized
        hasExceededDragThreshold = false
    }

    public mutating func updateDrag(
        to point: CGPoint,
        shiftPressed: Bool,
        spacePressed: Bool
    ) {
        switch phase {
        case .creating:
            isSquareConstrained = shiftPressed

            if !hasExceededDragThreshold {
                let distance = hypot(point.x - anchorPoint.x, point.y - anchorPoint.y)
                if distance >= dragThreshold {
                    hasExceededDragThreshold = true
                    pendingClickWindowRect = nil
                }
            }

            if spacePressed {
                if !isRepositioning {
                    isRepositioning = true
                    lastRepositionPointer = point
                } else {
                    let dx = point.x - lastRepositionPointer.x
                    let dy = point.y - lastRepositionPointer.y
                    anchorPoint.x += dx
                    anchorPoint.y += dy
                    rawEndPoint.x += dx
                    rawEndPoint.y += dy
                    lastRepositionPointer = point
                }
            } else {
                isRepositioning = false
                rawEndPoint = point
            }

        case .moving:
            let dx = point.x - interactionStartPointer.x
            let dy = point.y - interactionStartPointer.y
            committedRect = interactionInitialRect.offsetBy(dx: dx, dy: dy)

        case .resizing:
            isSquareConstrained = shiftPressed
            activeResizePointer = point

        case .idle, .adjusting:
            break
        }
    }

    public mutating func updateModifiers(
        shiftPressed: Bool,
        spacePressed: Bool,
        pointer: CGPoint
    ) {
        switch phase {
        case .creating:
            isSquareConstrained = shiftPressed
            if spacePressed && !isRepositioning {
                isRepositioning = true
                lastRepositionPointer = pointer
            } else if !spacePressed && isRepositioning {
                isRepositioning = false
            }

        case .resizing:
            isSquareConstrained = shiftPressed

        case .idle, .adjusting, .moving:
            break
        }
    }

    /// Completes the active pointer drag or click:
    /// - Click (distance < `dragThreshold`) on a hovered window selects that window into `.adjusting`
    /// - Dragging a region >= `minimumDimension` enters `.adjusting`
    /// - Tiny click on empty desktop returns to `.idle`
    @discardableResult
    public mutating func endInteraction() -> SelectionPhase {
        switch phase {
        case .creating:
            let clickedWindow = (!hasExceededDragThreshold) ? pendingClickWindowRect : nil
            pendingClickWindowRect = nil
            hasExceededDragThreshold = false
            isRepositioning = false
            isSquareConstrained = false

            if let windowRect = clickedWindow,
               windowRect.width >= minimumDimension,
               windowRect.height >= minimumDimension {
                committedRect = windowRect
                lockedAspectRatio = nil
                phase = .adjusting
            } else {
                let rect = computeCreatingRect()
                if rect.width >= minimumDimension, rect.height >= minimumDimension {
                    committedRect = rect
                    phase = .adjusting
                } else {
                    reset(clearAspectLock: false)
                }
            }

        case .moving:
            phase = .adjusting

        case .resizing(let handle):
            let resized = computeResizedRect(
                initialRect: interactionInitialRect,
                handle: handle,
                pointer: activeResizePointer,
                constrainAspect: isSquareConstrained
            )
            isSquareConstrained = false
            if resized.width >= minimumDimension, resized.height >= minimumDimension {
                committedRect = resized
            } else {
                committedRect = interactionInitialRect
            }
            phase = .adjusting

        case .idle, .adjusting:
            break
        }
        return phase
    }

    /// Immediate finish helper (returns current selection if valid and resets state).
    public mutating func finishDrag() -> CGRect? {
        defer { reset() }
        guard let rect = selectionRect else { return nil }
        guard rect.width >= minimumDimension, rect.height >= minimumDimension else {
            return nil
        }
        return rect
    }

    /// Confirms the placed selection during `.adjusting` mode.
    public func confirmSelection() -> CGRect? {
        guard phase == .adjusting, let rect = committedRect else { return nil }
        guard rect.width >= minimumDimension, rect.height >= minimumDimension else {
            return nil
        }
        return rect
    }

    // MARK: - Keyboard Precision Adjustments

    /// Translates the selection by `(dx, dy)` points in AppKit coordinates while in `.adjusting` mode.
    public mutating func nudge(dx: CGFloat, dy: CGFloat) {
        guard phase == .adjusting, let rect = committedRect else { return }
        committedRect = rect.offsetBy(dx: dx, dy: dy)
    }

    /// Adjusts selection dimensions while keeping the top-left corner anchored (AppKit Y-up).
    /// Respects `lockedAspectRatio` when locked.
    public mutating func resizeBy(dWidth: CGFloat, dHeight: CGFloat) {
        guard phase == .adjusting, let rect = committedRect else { return }
        let newWidth: CGFloat
        let newHeight: CGFloat
        if let ratio = lockedAspectRatio, ratio > 0 {
            if dWidth != 0 {
                newWidth = max(minimumDimension, rect.width + dWidth)
                newHeight = max(minimumDimension, newWidth / ratio)
            } else {
                newHeight = max(minimumDimension, rect.height + dHeight)
                newWidth = max(minimumDimension, newHeight * ratio)
            }
        } else {
            newWidth = max(minimumDimension, rect.width + dWidth)
            newHeight = max(minimumDimension, rect.height + dHeight)
        }
        let topY = rect.maxY
        committedRect = CGRect(
            x: rect.minX,
            y: topY - newHeight,
            width: newWidth,
            height: newHeight
        )
    }

    public mutating func reset(clearAspectLock: Bool = true) {
        phase = .idle
        anchorPoint = .zero
        rawEndPoint = .zero
        isSquareConstrained = false
        isRepositioning = false
        lastRepositionPointer = .zero
        pendingClickWindowRect = nil
        hasExceededDragThreshold = false
        committedRect = nil
        interactionInitialRect = .zero
        interactionStartPointer = .zero
        activeResizePointer = .zero
        if clearAspectLock {
            lockedAspectRatio = nil
        }
    }

    // MARK: - Private Geometry

    private func computeCreatingRect() -> CGRect {
        let effectiveRatio: CGFloat? = lockedAspectRatio ?? (isSquareConstrained ? 1.0 : nil)
        let endPoint: CGPoint

        if let ratio = effectiveRatio, ratio > 0 {
            let dx = rawEndPoint.x - anchorPoint.x
            let dy = rawEndPoint.y - anchorPoint.y
            let signX: CGFloat = dx >= 0 ? 1 : -1
            let signY: CGFloat = dy >= 0 ? 1 : -1
            let absW = abs(dx)
            let absH = abs(dy)
            if absW / ratio >= absH {
                endPoint = CGPoint(
                    x: anchorPoint.x + signX * absW,
                    y: anchorPoint.y + signY * (absW / ratio)
                )
            } else {
                endPoint = CGPoint(
                    x: anchorPoint.x + signX * (absH * ratio),
                    y: anchorPoint.y + signY * absH
                )
            }
        } else {
            endPoint = rawEndPoint
        }

        return CGRect(
            x: min(anchorPoint.x, endPoint.x),
            y: min(anchorPoint.y, endPoint.y),
            width: abs(endPoint.x - anchorPoint.x),
            height: abs(endPoint.y - anchorPoint.y)
        )
    }

    private func computeResizedRect(
        initialRect r: CGRect,
        handle: SelectionHandle,
        pointer: CGPoint,
        constrainAspect: Bool
    ) -> CGRect {
        let lockedRatio = lockedAspectRatio

        switch handle {
        case .left:
            let newW = abs(r.maxX - pointer.x)
            let newX = min(pointer.x, r.maxX)
            if let ratio = lockedRatio, ratio > 0 {
                let newH = newW / ratio
                return CGRect(x: newX, y: r.midY - newH / 2.0, width: newW, height: newH)
            }
            return CGRect(x: newX, y: r.minY, width: newW, height: r.height)

        case .right:
            let newW = abs(pointer.x - r.minX)
            let newX = min(r.minX, pointer.x)
            if let ratio = lockedRatio, ratio > 0 {
                let newH = newW / ratio
                return CGRect(x: newX, y: r.midY - newH / 2.0, width: newW, height: newH)
            }
            return CGRect(x: newX, y: r.minY, width: newW, height: r.height)

        case .top:
            let newH = abs(pointer.y - r.minY)
            let newY = min(r.minY, pointer.y)
            if let ratio = lockedRatio, ratio > 0 {
                let newW = newH * ratio
                return CGRect(x: r.midX - newW / 2.0, y: newY, width: newW, height: newH)
            }
            return CGRect(x: r.minX, y: newY, width: r.width, height: newH)

        case .bottom:
            let newH = abs(r.maxY - pointer.y)
            let newY = min(pointer.y, r.maxY)
            if let ratio = lockedRatio, ratio > 0 {
                let newW = newH * ratio
                return CGRect(x: r.midX - newW / 2.0, y: newY, width: newW, height: newH)
            }
            return CGRect(x: r.minX, y: newY, width: r.width, height: newH)

        case .topLeft, .topRight, .bottomRight, .bottomLeft:
            let fixed: CGPoint
            switch handle {
            case .topLeft:     fixed = CGPoint(x: r.maxX, y: r.minY)
            case .topRight:    fixed = CGPoint(x: r.minX, y: r.minY)
            case .bottomRight: fixed = CGPoint(x: r.minX, y: r.maxY)
            case .bottomLeft:  fixed = CGPoint(x: r.maxX, y: r.maxY)
            default:           fixed = r.origin
            }

            let effectiveAspect: CGFloat? = lockedRatio
                ?? ((constrainAspect && r.width > 0 && r.height > 0) ? (r.width / r.height) : nil)

            var moving = pointer
            if let aspect = effectiveAspect, aspect > 0 {
                let dx = pointer.x - fixed.x
                let dy = pointer.y - fixed.y
                let signX: CGFloat = dx >= 0 ? 1 : -1
                let signY: CGFloat = dy >= 0 ? 1 : -1

                let absW = abs(dx)
                let absH = abs(dy)
                if absW / aspect >= absH {
                    moving = CGPoint(x: fixed.x + signX * absW, y: fixed.y + signY * (absW / aspect))
                } else {
                    moving = CGPoint(x: fixed.x + signX * (absH * aspect), y: fixed.y + signY * absH)
                }
            }

            return CGRect(
                x: min(fixed.x, moving.x),
                y: min(fixed.y, moving.y),
                width: abs(moving.x - fixed.x),
                height: abs(moving.y - fixed.y)
            )
        }
    }
}
