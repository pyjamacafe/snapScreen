import AppKit
import CoreGraphics
import Foundation

public struct CapturedScreenshot: @unchecked Sendable {
    public let cgImage: CGImage
    public let logicalSize: CGSize
    public let scale: CGFloat
    public let pngData: Data

    public var pixelWidth: Int { cgImage.width }
    public var pixelHeight: Int { cgImage.height }

    public var nsImage: NSImage {
        let image = NSImage(cgImage: cgImage, size: logicalSize)
        return image
    }

    public init(cgImage: CGImage, logicalSize: CGSize, scale: CGFloat, pngData: Data) {
        self.cgImage = cgImage
        self.logicalSize = logicalSize
        self.scale = scale
        self.pngData = pngData
    }
}

public enum ClipboardError: Error, LocalizedError {
    case encodingFailed
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode the captured image as PNG."
        case .writeFailed:
            return "Failed to write the screenshot to the macOS clipboard."
        }
    }
}

public enum ClipboardService {
    /// Encodes `cgImage` to PNG (with Retina DPI) and TIFF, writes both to `pasteboard`,
    /// and returns a `CapturedScreenshot` snapshot for preview/re-copy/saving.
    @discardableResult
    public static func copyToClipboard(
        cgImage: CGImage,
        logicalSize: CGSize,
        scale: CGFloat,
        pasteboard: NSPasteboard = .general
    ) throws -> CapturedScreenshot {
        let effectiveScale = max(1.0, scale)
        let resolvedLogicalSize: CGSize
        if logicalSize.width > 0, logicalSize.height > 0 {
            resolvedLogicalSize = logicalSize
        } else {
            resolvedLogicalSize = CGSize(
                width: CGFloat(cgImage.width) / effectiveScale,
                height: CGFloat(cgImage.height) / effectiveScale
            )
        }

        guard let pngData = ImageEncoder.pngData(from: cgImage, scale: effectiveScale) else {
            throw ClipboardError.encodingFailed
        }

        let tiffData = ImageEncoder.tiffData(from: cgImage, logicalSize: resolvedLogicalSize)

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        if let tiffData {
            item.setData(tiffData, forType: .tiff)
        }

        guard pasteboard.writeObjects([item]) else {
            throw ClipboardError.writeFailed
        }

        return CapturedScreenshot(
            cgImage: cgImage,
            logicalSize: resolvedLogicalSize,
            scale: effectiveScale,
            pngData: pngData
        )
    }

    /// Re-copies an already captured screenshot back onto the clipboard.
    @discardableResult
    public static func copyToClipboard(
        screenshot: CapturedScreenshot,
        pasteboard: NSPasteboard = .general
    ) throws -> CapturedScreenshot {
        return try copyToClipboard(
            cgImage: screenshot.cgImage,
            logicalSize: screenshot.logicalSize,
            scale: screenshot.scale,
            pasteboard: pasteboard
        )
    }
}
