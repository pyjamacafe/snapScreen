import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct DisplayCaptureTile {
    public let image: CGImage
    public let frameCG: CGRect

    public init(image: CGImage, frameCG: CGRect) {
        self.image = image
        self.frameCG = frameCG
    }
}

public enum ImageEncoder {
    /// Crops a single display's `CGImage` to the intersection of `selectionCG` and `displayFrameCG`.
    public static func cropDisplayImage(
        _ fullImage: CGImage,
        displayFrameCG: CGRect,
        selectionCG: CGRect
    ) -> CGImage? {
        guard let cropRect = DisplayCoordinateConverter.pixelCropRect(
            for: selectionCG,
            in: displayFrameCG,
            imageWidth: fullImage.width,
            imageHeight: fullImage.height
        ) else {
            return nil
        }
        return fullImage.cropping(to: cropRect)
    }

    /// Composites one or more display tiles (each representing the cropped image for its `frameCG` intersection)
    /// into a single `CGImage` covering `selectionCG` at `targetScale` pixels per point.
    public static func compositeTiles(
        _ tiles: [DisplayCaptureTile],
        selectionCG: CGRect,
        targetScale: CGFloat
    ) -> CGImage? {
        let normalizedSelection = selectionCG.standardized
        guard normalizedSelection.width > 0, normalizedSelection.height > 0, targetScale > 0 else {
            return nil
        }

        let pixelWidth = max(1, Int((normalizedSelection.width * targetScale).rounded()))
        let pixelHeight = max(1, Int((normalizedSelection.height * targetScale).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .high

        for tile in tiles {
            let intersection = tile.frameCG.standardized.intersection(normalizedSelection)
            guard !intersection.isNull, !intersection.isEmpty else { continue }

            let offsetX = (intersection.origin.x - normalizedSelection.origin.x) * targetScale
            let topOffsetY = (intersection.origin.y - normalizedSelection.origin.y) * targetScale
            let destW = intersection.width * targetScale
            let destH = intersection.height * targetScale
            // CGContext draws with bottom-left origin, whereas selectionCG/frameCG use top-left origin.
            let destY = CGFloat(pixelHeight) - (topOffsetY + destH)

            let destRect = CGRect(x: offsetX, y: destY, width: destW, height: destH)
            context.draw(tile.image, in: destRect)
        }

        return context.makeImage()
    }

    /// Wraps `cgImage` with macOS-style rounded corners and a soft layered drop shadow
    /// on a transparent canvas, scaled appropriately for Retina displays.
    public static func addingShadow(
        to cgImage: CGImage,
        scale: CGFloat = 1.0,
        cornerRadiusPoints: CGFloat = 10.0
    ) -> CGImage? {
        let effectiveScale = max(1.0, scale)
        let imageW = CGFloat(cgImage.width)
        let imageH = CGFloat(cgImage.height)
        guard imageW > 0, imageH > 0 else { return nil }

        let padHorizontal = (36.0 * effectiveScale).rounded()
        let padTop = (24.0 * effectiveScale).rounded()
        let padBottom = (48.0 * effectiveScale).rounded()

        let canvasW = Int(imageW + padHorizontal * 2.0)
        let canvasH = Int(imageH + padTop + padBottom)

        let colorSpace: CGColorSpace
        if let sourceSpace = cgImage.colorSpace, sourceSpace.model == .rgb {
            colorSpace = sourceSpace
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context: CGContext
        if let preferred = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) {
            context = preferred
        } else if let fallback = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) {
            context = fallback
        } else {
            return nil
        }

        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        // CGContext uses bottom-left origin: bottom padding sits below the image.
        let imageRect = CGRect(x: padHorizontal, y: padBottom, width: imageW, height: imageH)
        let radius = min(cornerRadiusPoints * effectiveScale, min(imageW, imageH) * 0.25)
        let roundedPath = CGPath(
            roundedRect: imageRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let opaqueFill = CGColor(colorSpace: srgb, components: [0, 0, 0, 1])!

        // Layer 1: Wide soft ambient drop shadow
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -12.0 * effectiveScale),
            blur: 28.0 * effectiveScale,
            color: CGColor(colorSpace: srgb, components: [0, 0, 0, 0.34])!
        )
        context.addPath(roundedPath)
        context.setFillColor(opaqueFill)
        context.fillPath()
        context.restoreGState()

        // Layer 2: Closer contact shadow for crisp separation
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -3.0 * effectiveScale),
            blur: 8.0 * effectiveScale,
            color: CGColor(colorSpace: srgb, components: [0, 0, 0, 0.22])!
        )
        context.addPath(roundedPath)
        context.setFillColor(opaqueFill)
        context.fillPath()
        context.restoreGState()

        // Clipped captured image with smooth rounded corners
        context.saveGState()
        context.addPath(roundedPath)
        context.clip()
        context.draw(cgImage, in: imageRect)
        context.restoreGState()

        // Subtle outer hairline border so white captures stay crisp on light backgrounds
        context.saveGState()
        context.addPath(roundedPath)
        context.setStrokeColor(CGColor(colorSpace: srgb, components: [0, 0, 0, 0.14])!)
        context.setLineWidth(max(1.0, 0.5 * effectiveScale))
        context.strokePath()
        context.restoreGState()

        return context.makeImage()
    }

    /// Encodes a `CGImage` as PNG data with DPI metadata matching the display scale factor (e.g., 144 DPI for 2x Retina).
    public static func pngData(from cgImage: CGImage, scale: CGFloat = 1.0) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        let effectiveScale = max(1.0, scale)
        let dpi = 72.0 * effectiveScale
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]

        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }

        return data as Data
    }

    /// Encodes a `CGImage` as TIFF data with logical point dimensions set for Retina-aware AppKit consumers.
    public static func tiffData(from cgImage: CGImage, logicalSize: CGSize) -> Data? {
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        if logicalSize.width > 0, logicalSize.height > 0 {
            bitmapRep.size = logicalSize
        }
        return bitmapRep.tiffRepresentation
    }
}
