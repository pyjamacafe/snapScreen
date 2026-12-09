import CoreGraphics
import Foundation

public enum DisplayCoordinateConverter {
    /// Converts a rectangle from AppKit global screen coordinates (origin at bottom-left of primary display, Y up)
    /// to CoreGraphics/Quartz global display coordinates (origin at top-left of primary display, Y down).
    public static func appKitToCoreGraphics(
        rect: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> CGRect {
        let normalized = rect.standardized
        return CGRect(
            x: normalized.origin.x,
            y: primaryDisplayHeight - normalized.maxY,
            width: normalized.width,
            height: normalized.height
        )
    }

    /// Converts a rectangle from CoreGraphics/Quartz global display coordinates (origin at top-left of primary display, Y down)
    /// back to AppKit global screen coordinates (origin at bottom-left of primary display, Y up).
    public static func coreGraphicsToAppKit(
        rect: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> CGRect {
        let normalized = rect.standardized
        return CGRect(
            x: normalized.origin.x,
            y: primaryDisplayHeight - normalized.maxY,
            width: normalized.width,
            height: normalized.height
        )
    }

    /// Computes the pixel crop rectangle inside a display's captured `CGImage` (top-left pixel origin, Y down)
    /// corresponding to the intersection of `selectionCG` with `displayFrameCG` (both in Quartz global points).
    public static func pixelCropRect(
        for selectionCG: CGRect,
        in displayFrameCG: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> CGRect? {
        guard
            displayFrameCG.width > 0,
            displayFrameCG.height > 0,
            imageWidth > 0,
            imageHeight > 0
        else {
            return nil
        }

        let intersection = selectionCG.standardized.intersection(displayFrameCG.standardized)
        guard !intersection.isNull, !intersection.isEmpty else {
            return nil
        }

        let localX = intersection.origin.x - displayFrameCG.origin.x
        let localY = intersection.origin.y - displayFrameCG.origin.y

        let scaleX = CGFloat(imageWidth) / displayFrameCG.width
        let scaleY = CGFloat(imageHeight) / displayFrameCG.height

        let maxPixelX = CGFloat(imageWidth)
        let maxPixelY = CGFloat(imageHeight)

        let cropX = max(0, min(maxPixelX - 1, (localX * scaleX).rounded()))
        let cropY = max(0, min(maxPixelY - 1, (localY * scaleY).rounded()))
        let cropW = max(1, min(maxPixelX - cropX, (intersection.width * scaleX).rounded()))
        let cropH = max(1, min(maxPixelY - cropY, (intersection.height * scaleY).rounded()))

        return CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
    }
}
