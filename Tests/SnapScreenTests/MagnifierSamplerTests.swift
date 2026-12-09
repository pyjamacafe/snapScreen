import CoreGraphics
import Testing
@testable import SnapScreenCore

@Suite("MagnifierSampler")
struct MagnifierSamplerTests {
    /// Creates a 200x200 image representing a 100x100 pt 2x Retina display:
    /// Top-Left = Red (#FF0000), Top-Right = Green (#00FF00),
    /// Bottom-Left = Blue (#0000FF), Bottom-Right = Yellow (#FFFF00).
    private func makeFourQuadrantDisplayImage() throws -> CGImage {
        let width = 200
        let height = 200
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

        context.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))

        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 0, 1])!)
        context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))

        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 100, width: 100, height: 100))

        context.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 1, 0, 1])!)
        context.fill(CGRect(x: 100, y: 100, width: 100, height: 100))

        return try #require(context.makeImage())
    }

    private func readPixelRGB(
        in image: CGImage,
        x: Int,
        yFromTop: Int
    ) throws -> MagnifierColor {
        let width = image.width
        let height = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: width * height * 4)

        let context = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let offset = (yFromTop * width + x) * 4
        return MagnifierColor(
            red: pixels[offset],
            green: pixels[offset + 1],
            blue: pixels[offset + 2]
        )
    }

    @Test("Samples exact quadrant color and hex string on a Retina display")
    func samplesExactQuadrantColors() throws {
        let image = try makeFourQuadrantDisplayImage()
        let displayFrame = CGRect(x: 0, y: 0, width: 100, height: 100)

        // Top-Left in AppKit (x=25, y=75) -> Red (#FF0000)
        let redSample = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 25, y: 75),
                gridWidth: 17,
                gridHeight: 13
            )
        )
        #expect(redSample.zoomedImage.width == 17)
        #expect(redSample.zoomedImage.height == 13)
        #expect(redSample.centerColor.hexString == "#FF0000")

        // Bottom-Left in AppKit (x=25, y=25) -> Blue (#0000FF)
        let blueSample = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 25, y: 25)
            )
        )
        #expect(blueSample.centerColor.hexString == "#0000FF")

        // Top-Right in AppKit (x=75, y=75) -> Green (#00FF00)
        let greenSample = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 75, y: 75)
            )
        )
        #expect(greenSample.centerColor.hexString == "#00FF00")

        // Bottom-Right in AppKit (x=75, y=25) -> Yellow (#FFFF00)
        let yellowSample = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 75, y: 25)
            )
        )
        #expect(yellowSample.centerColor.hexString == "#FFFF00")
    }

    @Test("Preserves vertical orientation across the top/bottom boundary")
    func preservesVerticalOrientation() throws {
        let image = try makeFourQuadrantDisplayImage()
        let displayFrame = CGRect(x: 0, y: 0, width: 100, height: 100)

        // Right on the boundary between Top-Left (Red) and Bottom-Left (Blue): x=25, y=50
        let sample = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 25, y: 50),
                gridWidth: 11,
                gridHeight: 11
            )
        )

        // Top row of the zoomed loupe must be Red; bottom row must be Blue.
        let topPixel = try readPixelRGB(in: sample.zoomedImage, x: 5, yFromTop: 0)
        let bottomPixel = try readPixelRGB(in: sample.zoomedImage, x: 5, yFromTop: 10)
        #expect(topPixel.hexString == "#FF0000")
        #expect(bottomPixel.hexString == "#0000FF")
    }

    @Test("Safely pads out-of-bounds areas when hovering display corners")
    func safelyHandlesScreenEdges() throws {
        let image = try makeFourQuadrantDisplayImage()
        let displayFrame = CGRect(x: 0, y: 0, width: 100, height: 100)

        // Exact top-left screen corner in AppKit: (0, 100) -> pixel (0, 0) = Red
        let topLeftCorner = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 0, y: 100),
                gridWidth: 17,
                gridHeight: 13
            )
        )
        #expect(topLeftCorner.centerPixel == (0, 0))
        #expect(topLeftCorner.centerColor.hexString == "#FF0000")
        #expect(topLeftCorner.zoomedImage.width == 17)
        #expect(topLeftCorner.zoomedImage.height == 13)

        // Exact bottom-right screen corner in AppKit: (100, 0) -> pixel (199, 199) = Yellow
        let bottomRightCorner = try #require(
            MagnifierSampler.sample(
                from: image,
                displayFrameAppKit: displayFrame,
                cursorAppKit: CGPoint(x: 100, y: 0),
                gridWidth: 17,
                gridHeight: 13
            )
        )
        #expect(bottomRightCorner.centerPixel == (199, 199))
        #expect(bottomRightCorner.centerColor.hexString == "#FFFF00")
    }
}
