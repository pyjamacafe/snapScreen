import AppKit
import CoreGraphics
import ImageIO
import Testing
@testable import SnapScreenCore

@Suite("ImageEncoder & ClipboardService")
struct ImageAndClipboardTests {
    /// Creates a 200x200 image with four distinct colored 100x100 quadrants:
    /// Top-Left = Red, Top-Right = Green, Bottom-Left = Blue, Bottom-Right = Yellow.
    private func makeFourQuadrantImage() throws -> CGImage {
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

        // CGContext uses bottom-left origin:
        // Bottom-Left (y: 0..<100, x: 0..<100) -> Blue
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))

        // Bottom-Right (y: 0..<100, x: 100..<200) -> Yellow
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 0, 1])!)
        context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))

        // Top-Left (y: 100..<200, x: 0..<100) -> Red
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 100, width: 100, height: 100))

        // Top-Right (y: 100..<200, x: 100..<200) -> Green
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 1, 0, 1])!)
        context.fill(CGRect(x: 100, y: 100, width: 100, height: 100))

        return try #require(context.makeImage())
    }

    private func sampleCenterRGB(of image: CGImage) throws -> (r: UInt8, g: UInt8, b: UInt8) {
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

        let cx = width / 2
        let cy = height / 2
        let offset = (cy * width + cx) * 4
        return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
    }

    @Test("Crops exact Retina quadrants matching AppKit visual coordinates")
    func cropsExactQuadrantsFromAppKitRects() throws {
        // 100x100 pt Retina 2x display (200x200 pixels)
        let displayImage = try makeFourQuadrantImage()
        let displayFrameCG = CGRect(x: 0, y: 0, width: 100, height: 100)
        let primaryHeight: CGFloat = 100

        // Top-Left in AppKit: x=0..50, y=50..100 -> must crop RED
        let topLeftCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: CGRect(x: 0, y: 50, width: 50, height: 50),
            primaryDisplayHeight: primaryHeight
        )
        let topLeftCrop = try #require(
            ImageEncoder.cropDisplayImage(displayImage, displayFrameCG: displayFrameCG, selectionCG: topLeftCG)
        )
        #expect(topLeftCrop.width == 100)
        #expect(topLeftCrop.height == 100)
        let tlColor = try sampleCenterRGB(of: topLeftCrop)
        #expect(tlColor.r > 240 && tlColor.g < 15 && tlColor.b < 15)

        // Bottom-Left in AppKit: x=0..50, y=0..50 -> must crop BLUE
        let bottomLeftCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: CGRect(x: 0, y: 0, width: 50, height: 50),
            primaryDisplayHeight: primaryHeight
        )
        let bottomLeftCrop = try #require(
            ImageEncoder.cropDisplayImage(displayImage, displayFrameCG: displayFrameCG, selectionCG: bottomLeftCG)
        )
        let blColor = try sampleCenterRGB(of: bottomLeftCrop)
        #expect(blColor.r < 15 && blColor.g < 15 && blColor.b > 240)

        // Top-Right in AppKit: x=50..100, y=50..100 -> must crop GREEN
        let topRightCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: CGRect(x: 50, y: 50, width: 50, height: 50),
            primaryDisplayHeight: primaryHeight
        )
        let topRightCrop = try #require(
            ImageEncoder.cropDisplayImage(displayImage, displayFrameCG: displayFrameCG, selectionCG: topRightCG)
        )
        let trColor = try sampleCenterRGB(of: topRightCrop)
        #expect(trColor.r < 15 && trColor.g > 240 && trColor.b < 15)

        // Bottom-Right in AppKit: x=50..100, y=0..50 -> must crop YELLOW
        let bottomRightCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: CGRect(x: 50, y: 0, width: 50, height: 50),
            primaryDisplayHeight: primaryHeight
        )
        let bottomRightCrop = try #require(
            ImageEncoder.cropDisplayImage(displayImage, displayFrameCG: displayFrameCG, selectionCG: bottomRightCG)
        )
        let brColor = try sampleCenterRGB(of: bottomRightCrop)
        #expect(brColor.r > 240 && brColor.g > 240 && brColor.b < 15)
    }

    @Test("Composites two side-by-side display tiles cleanly")
    func compositesMultiDisplayTiles() throws {
        let full = try makeFourQuadrantImage()
        // Red tile (100x100 px -> 50x50 pt) on left, Blue tile (100x100 px -> 50x50 pt) on right
        let redTile = try #require(full.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 100)))
        let blueTile = try #require(full.cropping(to: CGRect(x: 0, y: 100, width: 100, height: 100)))

        let selectionCG = CGRect(x: 950, y: 100, width: 100, height: 50)
        let tiles = [
            DisplayCaptureTile(image: redTile, frameCG: CGRect(x: 950, y: 100, width: 50, height: 50)),
            DisplayCaptureTile(image: blueTile, frameCG: CGRect(x: 1000, y: 100, width: 50, height: 50))
        ]

        let composited = try #require(
            ImageEncoder.compositeTiles(tiles, selectionCG: selectionCG, targetScale: 2.0)
        )
        #expect(composited.width == 200)
        #expect(composited.height == 100)

        let leftHalf = try #require(composited.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 100)))
        let rightHalf = try #require(composited.cropping(to: CGRect(x: 100, y: 0, width: 100, height: 100)))

        let leftRGB = try sampleCenterRGB(of: leftHalf)
        let rightRGB = try sampleCenterRGB(of: rightHalf)
        #expect(leftRGB.r > 240 && leftRGB.b < 15)
        #expect(rightRGB.r < 15 && rightRGB.b > 240)
    }

    @Test("Writes Retina PNG (144 DPI) and TIFF representations onto NSPasteboard")
    func clipboardRoundTrip() throws {
        let image = try makeFourQuadrantImage()
        let logicalSize = CGSize(width: 100, height: 100)
        let isolatedBoard = NSPasteboard.withUniqueName()
        defer { isolatedBoard.releaseGlobally() }

        let captured = try ClipboardService.copyToClipboard(
            cgImage: image,
            logicalSize: logicalSize,
            scale: 2.0,
            pasteboard: isolatedBoard
        )

        #expect(captured.pixelWidth == 200)
        #expect(captured.pixelHeight == 200)
        #expect(captured.logicalSize == logicalSize)

        let pngData = try #require(isolatedBoard.data(forType: .png))
        let imageSource = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any])
        let dpiWidth = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        let dpiHeight = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 0
        #expect(abs(dpiWidth - 144.0) < 1.0)
        #expect(abs(dpiHeight - 144.0) < 1.0)

        let decodedPNG = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(decodedPNG.width == 200)
        #expect(decodedPNG.height == 200)

        let tiffData = try #require(isolatedBoard.data(forType: .tiff))
        let rep = try #require(NSBitmapImageRep(data: tiffData))
        #expect(rep.pixelsWide == 200)
        #expect(rep.pixelsHigh == 200)
        #expect(abs(rep.size.width - 100.0) < 0.5)
        #expect(abs(rep.size.height - 100.0) < 0.5)
    }

    @Test("Adds transparent Retina drop shadow padding around captured image")
    func addsMacOSDropShadow() throws {
        let image = try makeFourQuadrantImage() // 200x200 px at 2x scale (100x100 pt)
        let shadowed = try #require(ImageEncoder.addingShadow(to: image, scale: 2.0))

        // Horizontal padding: 36*2*2 = 144 px; Vertical padding: (24+48)*2 = 144 px
        #expect(shadowed.width == 344)
        #expect(shadowed.height == 344)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: shadowed.width * shadowed.height * 4)
        let context = try #require(
            CGContext(
                data: &pixels,
                width: shadowed.width,
                height: shadowed.height,
                bitsPerComponent: 8,
                bytesPerRow: shadowed.width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.draw(shadowed, in: CGRect(x: 0, y: 0, width: shadowed.width, height: shadowed.height))

        // Extreme top-left corner pixel (0, 0) must be fully transparent.
        #expect(pixels[3] == 0)

        // Pixel centered just below the image bottom edge (row = topPad(48) + 200 + 12 = 260, col = 172)
        // must have visible dark shadow alpha.
        let shadowOffset = (260 * shadowed.width + 172) * 4
        #expect(pixels[shadowOffset + 3] > 20)
        #expect(pixels[shadowOffset] < 20)

        // Top-left quadrant inside the framed image (row = 48 + 40 = 88, col = 72 + 40 = 112) must remain Red.
        let redOffset = (88 * shadowed.width + 112) * 4
        #expect(pixels[redOffset] > 240)
        #expect(pixels[redOffset + 1] < 15)
        #expect(pixels[redOffset + 2] < 15)
        #expect(pixels[redOffset + 3] == 255)
    }
}
