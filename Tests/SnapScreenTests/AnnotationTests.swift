import CoreGraphics
import Foundation
import Testing
@testable import SnapScreenCore

@Suite("AnnotationDocument & AnnotationRenderer")
struct AnnotationTests {
    private func makeSolidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [red, green, blue, 1.0])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func makeFineStripedImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let isDark = ((x + y) % 2) == 0
                let v: UInt8 = isDark ? 0 : 255
                pixels[offset] = v
                pixels[offset + 1] = v
                pixels[offset + 2] = v
                pixels[offset + 3] = 255
            }
        }
        let img: CGImage? = pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return nil }
            return ctx.makeImage()
        }
        return try #require(img)
    }

    private func readPixelRGB(_ image: CGImage, x: Int, yFromTop: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let w = image.width
        let h = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try #require(
            CGContext(
                data: &pixels,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let offset = (yFromTop * w + x) * 4
        return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
    }

    @Test("Manages shape drafts, Shift constraints, auto-incrementing steps, and Undo/Redo cleanly")
    func documentLifecycleAndUndoRedo() {
        var doc = AnnotationDocument()
        #expect(doc.canUndo == false)
        #expect(doc.canRedo == false)
        #expect(doc.nextStepNumber == 1)

        // Rectangle with Shift -> 1:1 square
        doc.toggleTool(.rectangle)
        #expect(doc.selectedTool == .rectangle)
        doc.beginDraft(at: CGPoint(x: 100, y: 100))
        doc.updateDraft(to: CGPoint(x: 200, y: 140), shiftPressed: true)
        #expect(doc.commitDraft() == true)
        if case .rectangle(let rect) = doc.items.last?.kind {
            #expect(rect == CGRect(x: 100, y: 100, width: 100, height: 100))
        } else {
            Issue.record("Expected rectangle annotation")
        }

        // Line with Shift -> snaps horizontally (0 degrees)
        doc.toggleTool(.line)
        doc.beginDraft(at: CGPoint(x: 100, y: 200))
        doc.updateDraft(to: CGPoint(x: 200, y: 208), shiftPressed: true)
        #expect(doc.commitDraft() == true)
        if case .line(_, let end) = doc.items.last?.kind {
            #expect(abs(end.y - 200) < 0.01)
        } else {
            Issue.record("Expected line annotation")
        }

        // Step badges auto-increment 1, 2 and reuse undone number cleanly
        doc.toggleTool(.stepNumber)
        let s1 = doc.addStepNumber(at: CGPoint(x: 50, y: 50))
        let s2 = doc.addStepNumber(at: CGPoint(x: 90, y: 50))
        #expect(s1.kind == .stepNumber(center: CGPoint(x: 50, y: 50), number: 1))
        #expect(s2.kind == .stepNumber(center: CGPoint(x: 90, y: 50), number: 2))
        #expect(doc.nextStepNumber == 3)

        // Undo removes step 2 -> nextStepNumber returns to 2
        #expect(doc.undo() == true)
        #expect(doc.canRedo == true)
        #expect(doc.nextStepNumber == 2)

        // Redo restores step 2 -> nextStepNumber returns to 3
        #expect(doc.redo() == true)
        #expect(doc.nextStepNumber == 3)

        // Blank text rejected; valid text committed and clears redo stack
        #expect(doc.addText(topLeft: CGPoint(x: 10, y: 80), text: "   \n ") == nil)
        #expect(doc.undo() == true)
        #expect(doc.canRedo == true)
        #expect(doc.addText(topLeft: CGPoint(x: 10, y: 80), text: "Hello") != nil)
        #expect(doc.canRedo == false)
    }

    @Test("Renders vector annotations, step callouts, and text at exact Retina AppKit coordinates")
    func rendersAnnotationsAtExactRetinaCoordinates() throws {
        // 200x200 pt selection rendered at 2x Retina (400x400 px), global origin at (500, 300)
        let selectionAppKit = CGRect(x: 500, y: 300, width: 200, height: 200)
        let base = try makeSolidImage(width: 400, height: 400, red: 1, green: 1, blue: 1)

        var doc = AnnotationDocument()
        doc.selectedColor = .red
        doc.selectedStrokeSize = .large
        // Place step badge #1 near top-left in AppKit: (530, 470) -> 30pt from left (px 60), 30pt from top (px 60)
        doc.addStepNumber(at: CGPoint(x: 530, y: 470))

        // Add blue arrow pointing to bottom-right quadrant: (600, 340) -> (670, 340)
        doc.selectedColor = .blue
        doc.toggleTool(.arrow)
        doc.beginDraft(at: CGPoint(x: 600, y: 340))
        doc.updateDraft(to: CGPoint(x: 670, y: 340), shiftPressed: false)
        doc.commitDraft()

        // Add green rectangle, yellow highlighter, and text
        doc.selectedColor = .green
        doc.toggleTool(.rectangle)
        doc.beginDraft(at: CGPoint(x: 520, y: 320))
        doc.updateDraft(to: CGPoint(x: 580, y: 380), shiftPressed: false)
        doc.commitDraft()

        doc.selectedColor = .yellow
        doc.toggleTool(.highlighter)
        doc.beginDraft(at: CGPoint(x: 600, y: 460))
        doc.updateDraft(to: CGPoint(x: 660, y: 460), shiftPressed: false)
        doc.commitDraft()

        doc.selectedColor = .black
        doc.addText(topLeft: CGPoint(x: 520, y: 420), text: "Note")

        let exported = try #require(
            AnnotationRenderer.renderExportImage(
                baseImage: base,
                selectionAppKitRect: selectionAppKit,
                scale: 2.0,
                annotations: doc.items
            )
        )
        #expect(exported.width == 400)
        #expect(exported.height == 400)

        // Step badge red ring area around (px 46, py 60) should be strongly red (not white)
        let badgeEdge = try readPixelRGB(exported, x: 46, yFromTop: 60)
        #expect(badgeEdge.r > 200 && badgeEdge.g < 100 && badgeEdge.b < 100)

        // Arrowhead body near tip (px 320, py 320 -> AppKit x=660, y=340) should be blue
        let arrowPixel = try readPixelRGB(exported, x: 320, yFromTop: 320)
        #expect(arrowPixel.b > 200 && arrowPixel.r < 60)

        // Untouched corner (px 390, py 10) should remain pure white
        let untouched = try readPixelRGB(exported, x: 390, yFromTop: 10)
        #expect(untouched.r > 250 && untouched.g > 250 && untouched.b > 250)
    }

    @Test("Pixelates mosaic region by averaging fine checkerboard detail while preserving outside pixels")
    func rendersMosaicRedaction() throws {
        let selectionAppKit = CGRect(x: 0, y: 0, width: 100, height: 100)
        // 200x200 alternating pure black (0) and pure white (255) 1px checkerboard
        let checkerboard = try makeFineStripedImage(width: 200, height: 200)

        var doc = AnnotationDocument()
        doc.selectedStrokeSize = .medium
        doc.toggleTool(.mosaic)
        // Mosaic over top-left 50x50 pt (AppKit y = 50..100 -> top-left pixels 0..<100, 0..<100)
        doc.beginDraft(at: CGPoint(x: 0, y: 50))
        doc.updateDraft(to: CGPoint(x: 50, y: 100), shiftPressed: false)
        doc.commitDraft()

        let exported = try #require(
            AnnotationRenderer.renderExportImage(
                baseImage: checkerboard,
                selectionAppKitRect: selectionAppKit,
                scale: 2.0,
                annotations: doc.items
            )
        )

        // Inside mosaic region (x=40, yFromTop=40): alternating 0/255 averages to mid-gray (~127)
        let redacted = try readPixelRGB(exported, x: 40, yFromTop: 40)
        #expect(redacted.r > 80 && redacted.r < 175)

        // Outside mosaic region (x=150, yFromTop=150): retains sharp pure black (0) or pure white (255)
        let outsideA = try readPixelRGB(exported, x: 150, yFromTop: 150)
        let outsideB = try readPixelRGB(exported, x: 151, yFromTop: 150)
        #expect((outsideA.r == 0 && outsideB.r == 255) || (outsideA.r == 255 && outsideB.r == 0))
    }

    @Test("Hit-tests, moves, nudges, re-edits, deletes, and undoes/redoes mosaic, step numbers, text, and shapes")
    func movingAndDeletingAnnotationsWithUndoRedo() throws {
        var doc = AnnotationDocument()

        // 1. Add a mosaic blur box at (100, 100, 80, 40)
        doc.toggleTool(.mosaic)
        doc.beginDraft(at: CGPoint(x: 100, y: 100))
        doc.updateDraft(to: CGPoint(x: 180, y: 140), shiftPressed: false)
        doc.commitDraft()
        let mosaicID = try #require(doc.items.last?.id)

        // 2. Add a hollow rectangle at (200, 200, 120, 100)
        doc.toggleTool(.rectangle)
        doc.beginDraft(at: CGPoint(x: 200, y: 200))
        doc.updateDraft(to: CGPoint(x: 320, y: 300), shiftPressed: false)
        doc.commitDraft()
        let rectID = try #require(doc.items.last?.id)

        // 3. Add step badge #1 at (400, 400)
        doc.toggleTool(.stepNumber)
        let stepItem = doc.addStepNumber(at: CGPoint(x: 400, y: 400))

        // 4. Add text annotation at topLeft (500, 500)
        let addedText = doc.addText(topLeft: CGPoint(x: 500, y: 500), text: "Label")
        let textItem = try #require(addedText)

        // Hit-testing: mosaic interior hits, hollow rectangle center does NOT hit, rectangle border hits
        #expect(doc.hitTestAnnotation(at: CGPoint(x: 140, y: 120))?.id == mosaicID)
        #expect(doc.hitTestAnnotation(at: CGPoint(x: 260, y: 250)) == nil)
        #expect(doc.hitTestAnnotation(at: CGPoint(x: 200, y: 250))?.id == rectID)
        #expect(doc.hitTestAnnotation(at: CGPoint(x: 405, y: 405))?.id == stepItem.id)
        #expect(doc.hitTestAnnotation(at: CGPoint(x: 515, y: 490), textMeasure: AnnotationRenderer.measureTextSize)?.id == textItem.id)

        // Move mosaic box by (+30, -20)
        #expect(doc.beginMoveAnnotation(id: mosaicID, from: CGPoint(x: 140, y: 120)) == true)
        doc.updateMoveAnnotation(to: CGPoint(x: 155, y: 110))
        doc.updateMoveAnnotation(to: CGPoint(x: 170, y: 100))
        #expect(doc.endMoveAnnotation() == true)
        if case .mosaic(let movedRect) = doc.items.first(where: { $0.id == mosaicID })?.kind {
            #expect(movedRect == CGRect(x: 130, y: 80, width: 80, height: 40))
        } else {
            Issue.record("Expected moved mosaic")
        }

        // Single Undo reverts the entire move back to (100, 100, 80, 40)
        #expect(doc.undo() == true)
        if case .mosaic(let undoneRect) = doc.items.first(where: { $0.id == mosaicID })?.kind {
            #expect(undoneRect == CGRect(x: 100, y: 100, width: 80, height: 40))
        } else {
            Issue.record("Expected undone mosaic")
        }

        // Redo re-applies the move
        #expect(doc.redo() == true)
        if case .mosaic(let redoneRect) = doc.items.first(where: { $0.id == mosaicID })?.kind {
            #expect(redoneRect == CGRect(x: 130, y: 80, width: 80, height: 40))
        } else {
            Issue.record("Expected redone mosaic")
        }

        // Move step badge and nudge with arrows
        #expect(doc.beginMoveAnnotation(id: stepItem.id, from: CGPoint(x: 400, y: 400)) == true)
        doc.updateMoveAnnotation(to: CGPoint(x: 450, y: 425))
        #expect(doc.endMoveAnnotation() == true)
        #expect(doc.nudgeSelectedAnnotation(dx: -10, dy: 5) == true)
        if case .stepNumber(let center, let num) = doc.items.first(where: { $0.id == stepItem.id })?.kind {
            #expect(center == CGPoint(x: 440, y: 430))
            #expect(num == 1)
        } else {
            Issue.record("Expected moved step number")
        }

        // Re-edit text in place and undo
        #expect(doc.updateTextAnnotation(id: textItem.id, newText: "Updated") == true)
        if case .text(_, let updatedText, _) = doc.items.first(where: { $0.id == textItem.id })?.kind {
            #expect(updatedText == "Updated")
        } else {
            Issue.record("Expected updated text")
        }

        // Delete selected annotation and undo to restore it
        doc.selectedAnnotationID = stepItem.id
        #expect(doc.deleteSelectedAnnotation() == true)
        #expect(doc.items.contains(where: { $0.id == stepItem.id }) == false)
        #expect(doc.undo() == true)
        #expect(doc.items.contains(where: { $0.id == stepItem.id }) == true)
    }
}
