import CoreGraphics
import Testing
@testable import SnapScreenCore

@Suite("SelectionModel")
struct SelectionModelTests {
    @Test("Handles dragging in all directions")
    func dragAllDirections() {
        var model = SelectionModel()

        // Drag up-left from anchor
        model.beginDrag(at: CGPoint(x: 300, y: 200))
        model.updateDrag(to: CGPoint(x: 120, y: 450), shiftPressed: false, spacePressed: false)
        #expect(model.selectionRect == CGRect(x: 120, y: 200, width: 180, height: 250))

        let finalRect = model.finishDrag()
        #expect(finalRect == CGRect(x: 120, y: 200, width: 180, height: 250))
        #expect(model.isDragging == false)
        #expect(model.selectionRect == nil)
    }

    @Test("Rejects accidental tiny clicks below minimum dimension")
    func tinyClickReturnsNil() {
        var model = SelectionModel(minimumDimension: 3.0)
        model.beginInteraction(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 102, y: 101), shiftPressed: false, spacePressed: false)
        #expect(model.endInteraction() == .idle)
        #expect(model.selectionRect == nil)
    }

    @Test("Constrains to 1:1 square when Shift is held")
    func shiftConstrainsSquare() {
        var model = SelectionModel()
        model.beginDrag(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 260, y: 170), shiftPressed: true, spacePressed: false)
        #expect(model.selectionRect == CGRect(x: 100, y: 100, width: 160, height: 160))

        // Releasing Shift restores non-square dimensions
        model.updateModifiers(shiftPressed: false, spacePressed: false, pointer: CGPoint(x: 260, y: 170))
        #expect(model.selectionRect == CGRect(x: 100, y: 100, width: 160, height: 70))

        // Negative quadrant square
        model.updateDrag(to: CGPoint(x: 40, y: 80), shiftPressed: true, spacePressed: false)
        #expect(model.selectionRect == CGRect(x: 40, y: 40, width: 60, height: 60))
    }

    @Test("Holding Space translates the selection box without changing its size")
    func spaceRepositionsBox() {
        var model = SelectionModel()
        model.beginDrag(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 250, y: 180), shiftPressed: false, spacePressed: false)
        #expect(model.selectionRect == CGRect(x: 100, y: 100, width: 150, height: 80))

        // Press Space at current pointer, then drag by (+30, -20)
        model.updateModifiers(shiftPressed: false, spacePressed: true, pointer: CGPoint(x: 250, y: 180))
        model.updateDrag(to: CGPoint(x: 280, y: 160), shiftPressed: false, spacePressed: true)
        #expect(model.selectionRect == CGRect(x: 130, y: 80, width: 150, height: 80))

        // Release Space and continue resizing smoothly without jump
        model.updateModifiers(shiftPressed: false, spacePressed: false, pointer: CGPoint(x: 280, y: 160))
        model.updateDrag(to: CGPoint(x: 300, y: 190), shiftPressed: false, spacePressed: false)
        #expect(model.selectionRect == CGRect(x: 130, y: 80, width: 170, height: 110))
    }

    @Test("Enters adjusting mode after creation and supports hit-testing handles, edges, inside, and outside")
    func adjustingModeAndHitTesting() {
        var model = SelectionModel()
        #expect(model.shouldShowMagnifier == true) // idle

        model.beginInteraction(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 300, y: 250), shiftPressed: false, spacePressed: false)
        #expect(model.shouldShowMagnifier == true) // creating

        #expect(model.endInteraction() == .adjusting)
        #expect(model.shouldShowMagnifier == false) // adjusting
        #expect(model.selectionRect == CGRect(x: 100, y: 100, width: 200, height: 150))

        // Corner & midpoint handles
        #expect(model.hitTest(point: CGPoint(x: 100, y: 250)) == .handle(.topLeft))
        #expect(model.hitTest(point: CGPoint(x: 300, y: 250)) == .handle(.topRight))
        #expect(model.hitTest(point: CGPoint(x: 300, y: 100)) == .handle(.bottomRight))
        #expect(model.hitTest(point: CGPoint(x: 100, y: 100)) == .handle(.bottomLeft))
        #expect(model.hitTest(point: CGPoint(x: 200, y: 250)) == .handle(.top))
        #expect(model.hitTest(point: CGPoint(x: 300, y: 175)) == .handle(.right))

        // Edge line away from midpoint
        #expect(model.hitTest(point: CGPoint(x: 145, y: 250)) == .handle(.top))
        #expect(model.hitTest(point: CGPoint(x: 100, y: 140)) == .handle(.left))

        // Interior & exterior
        #expect(model.hitTest(point: CGPoint(x: 200, y: 175)) == .inside)
        #expect(model.hitTest(point: CGPoint(x: 50, y: 50)) == .outside)
    }

    @Test("Supports moving, resizing handles, aspect-locked corner resize, and flipping across edges")
    func modifyingSelectionByMovingAndResizing() {
        var model = SelectionModel()
        model.beginInteraction(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 300, y: 200), shiftPressed: false, spacePressed: false)
        model.endInteraction()

        // Drag inside to move by (+40, +60)
        model.beginInteraction(at: CGPoint(x: 200, y: 150))
        #expect(model.phase == .moving)
        #expect(model.shouldShowMagnifier == false)
        model.updateDrag(to: CGPoint(x: 240, y: 210), shiftPressed: false, spacePressed: false)
        #expect(model.endInteraction() == .adjusting)
        #expect(model.selectionRect == CGRect(x: 140, y: 160, width: 200, height: 100))

        // Resize right edge to x=390 -> width becomes 250
        model.beginInteraction(at: CGPoint(x: 340, y: 210))
        #expect(model.phase == .resizing(.right))
        #expect(model.shouldShowMagnifier == true)
        model.updateDrag(to: CGPoint(x: 390, y: 210), shiftPressed: false, spacePressed: false)
        #expect(model.endInteraction() == .adjusting)
        #expect(model.selectionRect == CGRect(x: 140, y: 160, width: 250, height: 100))

        // Drag topRight corner with Shift held to preserve 2.5:1 aspect ratio
        model.beginInteraction(at: CGPoint(x: 390, y: 260), shiftPressed: true)
        #expect(model.phase == .resizing(.topRight))
        model.updateDrag(to: CGPoint(x: 640, y: 260), shiftPressed: true, spacePressed: false)
        #expect(model.endInteraction() == .adjusting)
        // Fixed corner is bottomLeft (140, 160); dx=500 -> dy=500/2.5=200
        #expect(model.selectionRect == CGRect(x: 140, y: 160, width: 500, height: 200))

        // Flip left edge past right edge (x=700 > 640)
        model.beginInteraction(at: CGPoint(x: 140, y: 260))
        #expect(model.phase == .resizing(.left))
        model.updateDrag(to: CGPoint(x: 700, y: 260), shiftPressed: false, spacePressed: false)
        #expect(model.endInteraction() == .adjusting)
        #expect(model.selectionRect == CGRect(x: 640, y: 160, width: 60, height: 200))

        // Confirm returns final modified rect
        #expect(model.confirmSelection() == CGRect(x: 640, y: 160, width: 60, height: 200))
    }

    @Test("Supports keyboard nudge, Option+arrow resize, and dragging outside to start a new selection")
    func keyboardAdjustmentsAndRedrawOutside() {
        var model = SelectionModel()
        model.beginInteraction(at: CGPoint(x: 100, y: 100))
        model.updateDrag(to: CGPoint(x: 200, y: 200), shiftPressed: false, spacePressed: false)
        model.endInteraction()

        // Nudge right 10, down 5
        model.nudge(dx: 10, dy: -5)
        #expect(model.selectionRect == CGRect(x: 110, y: 95, width: 100, height: 100))

        // Expand width +20, height +10 (keeps top-left at (110, 195) anchored)
        model.resizeBy(dWidth: 20, dHeight: 10)
        #expect(model.selectionRect == CGRect(x: 110, y: 85, width: 120, height: 110))

        // Clicking outside starts a brand-new selection
        model.beginInteraction(at: CGPoint(x: 500, y: 500))
        #expect(model.phase == .creating)
        model.updateDrag(to: CGPoint(x: 580, y: 560), shiftPressed: false, spacePressed: false)
        #expect(model.endInteraction() == .adjusting)
        #expect(model.selectionRect == CGRect(x: 500, y: 500, width: 80, height: 60))
    }

    @Test("Clicking a hovered window selects it; dragging past threshold selects a custom region")
    func clickWindowVersusDragRegion() {
        let windowRect = CGRect(x: 200, y: 150, width: 700, height: 500)
        let secondWindowRect = CGRect(x: 950, y: 200, width: 400, height: 350)

        // 1. Single click (with slight < 4pt pointer jitter) selects the window into adjusting mode
        var clickModel = SelectionModel()
        clickModel.beginInteraction(at: CGPoint(x: 400, y: 300), hoveredWindowRect: windowRect)
        #expect(clickModel.isPendingWindowClick == true)
        #expect(clickModel.selectionRect == nil) // keeps hover preview without flicker
        clickModel.updateDrag(to: CGPoint(x: 402, y: 301), shiftPressed: false, spacePressed: false)
        #expect(clickModel.isPendingWindowClick == true)
        #expect(clickModel.endInteraction() == .adjusting)
        #expect(clickModel.selectionRect == windowRect)

        // Clicking outside onto another window switches selection cleanly to that window
        clickModel.beginInteraction(at: CGPoint(x: 1100, y: 350), hoveredWindowRect: secondWindowRect)
        #expect(clickModel.endInteraction() == .adjusting)
        #expect(clickModel.selectionRect == secondWindowRect)

        // 2. Clicking and dragging >= 4pt over a window switches to custom region capture
        var dragModel = SelectionModel()
        dragModel.beginInteraction(at: CGPoint(x: 400, y: 300), hoveredWindowRect: windowRect)
        dragModel.updateDrag(to: CGPoint(x: 520, y: 410), shiftPressed: false, spacePressed: false)
        #expect(dragModel.isPendingWindowClick == false)
        #expect(dragModel.selectionRect == CGRect(x: 400, y: 300, width: 120, height: 110))
        #expect(dragModel.endInteraction() == .adjusting)
        #expect(dragModel.selectionRect == CGRect(x: 400, y: 300, width: 120, height: 110))

        // 3. Dragging out past threshold then pulling back to 1pt cancels cleanly without selecting window
        var cancelDragModel = SelectionModel()
        cancelDragModel.beginInteraction(at: CGPoint(x: 400, y: 300), hoveredWindowRect: windowRect)
        cancelDragModel.updateDrag(to: CGPoint(x: 460, y: 350), shiftPressed: false, spacePressed: false)
        cancelDragModel.updateDrag(to: CGPoint(x: 401, y: 301), shiftPressed: false, spacePressed: false)
        #expect(cancelDragModel.endInteraction() == .idle)
        #expect(cancelDragModel.selectionRect == nil)
    }

    @Test("Edits width/height from top-left anchor and preserves locked aspect ratio across edits, handles, and fresh drags")
    func editableResolutionAndAspectRatioLock() {
        let screenBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var model = SelectionModel()

        // Create initial 320x200 box with top-left vertex at (100, 700)
        model.beginInteraction(at: CGPoint(x: 100, y: 500))
        model.updateDrag(to: CGPoint(x: 420, y: 700), shiftPressed: false, spacePressed: false)
        model.endInteraction()
        #expect(model.selectionRect == CGRect(x: 100, y: 500, width: 320, height: 200))

        // Edit width unlocked to 640 -> height stays 200, top-left stays at (100, 700)
        model.setWidth(640, within: screenBounds)
        #expect(model.selectionRect == CGRect(x: 100, y: 500, width: 640, height: 200))

        // Edit height unlocked to 360 -> 640x360 (16:9), top-left stays at (100, 700)
        model.setHeight(360, within: screenBounds)
        #expect(model.selectionRect == CGRect(x: 100, y: 340, width: 640, height: 360))

        // Lock 16:9 aspect ratio
        model.toggleAspectRatioLock()
        #expect(model.isAspectRatioLocked == true)

        // Edit width while locked -> 960 -> height automatically becomes 540 (16:9)
        model.setWidth(960, within: screenBounds)
        #expect(abs((model.selectionRect?.width ?? 0) - 960) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 540) < 0.01)
        #expect(abs((model.selectionRect?.maxY ?? 0) - 700) < 0.01)

        // Edit height while locked -> 450 -> width automatically becomes 800 (16:9)
        model.setHeight(450, within: screenBounds)
        #expect(abs((model.selectionRect?.width ?? 0) - 800) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 450) < 0.01)

        // Dragging right edge while locked preserves 16:9 symmetrically
        let current = model.selectionRect!
        model.beginInteraction(at: CGPoint(x: current.maxX, y: current.midY))
        #expect(model.phase == .resizing(.right))
        model.updateDrag(to: CGPoint(x: current.minX + 640, y: current.midY), shiftPressed: false, spacePressed: false)
        model.endInteraction()
        #expect(abs((model.selectionRect?.width ?? 0) - 640) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 360) < 0.01)

        // Dragging a fresh region outside while locked keeps 16:9 ratio
        model.beginInteraction(at: CGPoint(x: 50, y: 50))
        model.updateDrag(to: CGPoint(x: 370, y: 100), shiftPressed: false, spacePressed: false)
        model.endInteraction()
        #expect(abs((model.selectionRect?.width ?? 0) - 320) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 180) < 0.01)

        // Keyboard Option+Arrow resize while locked preserves 16:9
        model.resizeBy(dWidth: 160, dHeight: 0)
        #expect(abs((model.selectionRect?.width ?? 0) - 480) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 270) < 0.01)

        // Unlocking restores free editing
        model.toggleAspectRatioLock()
        #expect(model.isAspectRatioLocked == false)
        model.setWidth(500, within: screenBounds)
        #expect(abs((model.selectionRect?.width ?? 0) - 500) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 270) < 0.01)
    }

    @Test("Applies preset aspect ratios cleanly for landscape, square, and portrait selections within bounds")
    func aspectRatioPresets() throws {
        let screenBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var model = SelectionModel()

        // Start with 800x600 selection (top-left at 100, 800)
        model.beginInteraction(at: CGPoint(x: 100, y: 200))
        model.updateDrag(to: CGPoint(x: 900, y: 800), shiftPressed: false, spacePressed: false)
        model.endInteraction()

        // Apply 16:9 landscape preset -> keeps width 800, sets height 450
        let preset16x9 = try #require(AspectRatioPreset.standardPresets.first { $0.title == "16:9" })
        model.lockToAspectRatio(preset16x9.ratio, within: screenBounds)
        #expect(model.isAspectRatioLocked == true)
        #expect(preset16x9.matches(ratio: model.lockedAspectRatio ?? 0))
        #expect(abs((model.selectionRect?.width ?? 0) - 800) < 0.01)
        #expect(abs((model.selectionRect?.height ?? 0) - 450) < 0.01)

        // Apply 9:16 portrait preset -> keeps height 450, sets width 253.125
        let preset9x16 = try #require(AspectRatioPreset.standardPresets.first { $0.title == "9:16" })
        model.lockToAspectRatio(preset9x16.ratio, within: screenBounds)
        #expect(preset9x16.matches(ratio: model.lockedAspectRatio ?? 0))
        #expect(abs((model.selectionRect?.height ?? 0) - 450) < 0.01)
        #expect(abs((model.selectionRect?.width ?? 0) - (450 * 9.0 / 16.0)) < 0.01)

        // Apply 1:1 square preset -> matches 1:1 ratio and stays inside screen bounds
        let preset1x1 = try #require(AspectRatioPreset.standardPresets.first { $0.title == "1:1" })
        model.lockToAspectRatio(preset1x1.ratio, within: screenBounds)
        #expect(preset1x1.matches(ratio: model.lockedAspectRatio ?? 0))
        let square = try #require(model.selectionRect)
        #expect(abs(square.width - square.height) < 0.01)
        #expect(screenBounds.contains(square))
    }
}
