import CoreGraphics
import Foundation

public struct MagnifierColor: Sendable, Equatable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }
}

public struct MagnifierSample: @unchecked Sendable {
    public let zoomedImage: CGImage
    public let centerPixel: (x: Int, y: Int)
    public let centerColor: MagnifierColor
    public let gridWidth: Int
    public let gridHeight: Int

    public init(
        zoomedImage: CGImage,
        centerPixel: (x: Int, y: Int),
        centerColor: MagnifierColor,
        gridWidth: Int,
        gridHeight: Int
    ) {
        self.zoomedImage = zoomedImage
        self.centerPixel = centerPixel
        self.centerColor = centerColor
        self.gridWidth = gridWidth
        self.gridHeight = gridHeight
    }
}

public enum MagnifierSampler {
    /// Samples an odd-sized pixel grid (`gridWidth x gridHeight`) centered on the display pixel under
    /// `cursorAppKit` inside `displayImage` (covering `displayFrameAppKit`).
    /// Safely pads out-of-bounds areas near screen edges so the target pixel always stays centered.
    public static func sample(
        from displayImage: CGImage,
        displayFrameAppKit: CGRect,
        cursorAppKit: CGPoint,
        gridWidth: Int = 17,
        gridHeight: Int = 13
    ) -> MagnifierSample? {
        guard
            displayFrameAppKit.width > 0,
            displayFrameAppKit.height > 0,
            displayImage.width > 0,
            displayImage.height > 0,
            gridWidth > 0,
            gridHeight > 0
        else {
            return nil
        }

        let oddW = gridWidth.isMultiple(of: 2) ? gridWidth + 1 : gridWidth
        let oddH = gridHeight.isMultiple(of: 2) ? gridHeight + 1 : gridHeight

        // Convert AppKit global point (bottom-left origin, Y up) to display image pixel coords (top-left origin, Y down).
        let localX = cursorAppKit.x - displayFrameAppKit.origin.x
        let localYFromBottom = cursorAppKit.y - displayFrameAppKit.origin.y
        let localYFromTop = displayFrameAppKit.height - localYFromBottom

        let scaleX = CGFloat(displayImage.width) / displayFrameAppKit.width
        let scaleY = CGFloat(displayImage.height) / displayFrameAppKit.height

        let rawPixelX = Int(floor(localX * scaleX))
        let rawPixelY = Int(floor(localYFromTop * scaleY))

        let pixelX = max(0, min(displayImage.width - 1, rawPixelX))
        let pixelY = max(0, min(displayImage.height - 1, rawPixelY))

        let halfW = oddW / 2
        let halfH = oddH / 2

        let srcOriginX = pixelX - halfW
        let srcOriginY = pixelY - halfH
        let desiredSrcRect = CGRect(
            x: srcOriginX,
            y: srcOriginY,
            width: oddW,
            height: oddH
        )
        let imageBounds = CGRect(
            x: 0,
            y: 0,
            width: displayImage.width,
            height: displayImage.height
        )
        let validSrcRect = desiredSrcRect.intersection(imageBounds)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: oddW * oddH * 4)

        let builtImage: CGImage? = pixels.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: oddW,
                      height: oddH,
                      bitsPerComponent: 8,
                      bytesPerRow: oddW * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return nil
            }

            // Fill out-of-bounds area with neutral dark slate.
            context.setFillColor(CGColor(colorSpace: colorSpace, components: [0.10, 0.10, 0.12, 1.0])!)
            context.fill(CGRect(x: 0, y: 0, width: oddW, height: oddH))

            if !validSrcRect.isNull, !validSrcRect.isEmpty,
               let cropped = displayImage.cropping(to: validSrcRect) {
                let destX = validSrcRect.origin.x - CGFloat(srcOriginX)
                let topOffset = validSrcRect.origin.y - CGFloat(srcOriginY)
                // CGContext uses bottom-left origin; srcRect uses top-left origin.
                let destY = CGFloat(oddH) - (topOffset + validSrcRect.height)

                context.interpolationQuality = .none
                context.draw(
                    cropped,
                    in: CGRect(x: destX, y: destY, width: validSrcRect.width, height: validSrcRect.height)
                )
            }

            return context.makeImage()
        }

        guard let zoomedImage = builtImage else { return nil }

        // In CGBitmapContext backing memory, row 0 is the top row.
        let centerOffset = (halfH * oddW + halfW) * 4
        let color = MagnifierColor(
            red: pixels[centerOffset],
            green: pixels[centerOffset + 1],
            blue: pixels[centerOffset + 2]
        )

        return MagnifierSample(
            zoomedImage: zoomedImage,
            centerPixel: (x: pixelX, y: pixelY),
            centerColor: color,
            gridWidth: oddW,
            gridHeight: oddH
        )
    }
}
