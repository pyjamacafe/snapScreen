import AppKit
import CoreGraphics
import Foundation

public enum AnnotationRenderer {
    /// Renders `annotations` onto `baseImage` (which covers `selectionAppKitRect` at `scale`),
    /// returning a new Retina `CGImage` with all annotations clipped cleanly to the image bounds.
    /// If `annotations` is empty, returns `baseImage` directly with zero extra allocation.
    public static func renderExportImage(
        baseImage: CGImage,
        selectionAppKitRect: CGRect,
        scale: CGFloat,
        annotations: [AnnotationItem]
    ) -> CGImage? {
        guard !annotations.isEmpty else { return baseImage }

        let pixelW = baseImage.width
        let pixelH = baseImage.height
        guard pixelW > 0, pixelH > 0, selectionAppKitRect.width > 0, selectionAppKitRect.height > 0 else {
            return baseImage
        }

        let colorSpace: CGColorSpace
        if let sourceSpace = baseImage.colorSpace, sourceSpace.model == .rgb {
            colorSpace = sourceSpace
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context: CGContext
        if let preferred = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) {
            context = preferred
        } else if let fallback = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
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
        context.draw(baseImage, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        let scaleX = CGFloat(pixelW) / selectionAppKitRect.width
        let scaleY = CGFloat(pixelH) / selectionAppKitRect.height

        // Switch CGContext coordinate system into AppKit global logical points covering selectionAppKitRect.
        context.saveGState()
        context.scaleBy(x: scaleX, y: scaleY)
        context.translateBy(x: -selectionAppKitRect.origin.x, y: -selectionAppKitRect.origin.y)

        draw(
            annotations: annotations,
            draftID: nil,
            in: context,
            sourceImage: baseImage,
            sourceFrameAppKit: selectionAppKitRect,
            displayScale: max(1.0, scale)
        )

        context.restoreGState()
        return context.makeImage()
    }

    /// Measures the exact bounding size of a rendered text annotation so hit-testing matches glyphs 1:1.
    public static func measureTextSize(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraph]
        )
        let bounding = attributed.boundingRect(
            with: NSSize(width: max(40, maxWidth), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: ceil(bounding.width) + 4, height: ceil(bounding.height) + 2)
    }

    /// Draws a subtle live hover or selection outline around an annotation (live overlay only, never exported).
    public static func drawSelectionHighlight(
        for item: AnnotationItem,
        isSelected: Bool,
        in context: CGContext
    ) {
        let bounds = item.boundingRect(textMeasure: measureTextSize).insetBy(dx: -3.0, dy: -3.0)
        guard bounds.width > 1, bounds.height > 1 else { return }

        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let path = CGPath(roundedRect: bounds, cornerWidth: 4, cornerHeight: 4, transform: nil)

        context.saveGState()
        // Soft dark backing stroke for contrast on white backgrounds
        context.setStrokeColor(CGColor(colorSpace: srgb, components: [0, 0, 0, isSelected ? 0.45 : 0.25])!)
        context.setLineWidth(isSelected ? 2.2 : 1.6)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.addPath(path)
        context.strokePath()

        // Crisp accent dashed stroke
        context.setStrokeColor(
            CGColor(colorSpace: srgb, components: [0.22, 0.64, 1.0, isSelected ? 0.96 : 0.65])!
        )
        context.setLineWidth(isSelected ? 1.4 : 1.0)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    /// Draws `annotations` into `context`, expecting `context`'s CTM to be in AppKit global logical coordinates
    /// (origin bottom-left, Y upward). Used identically for both live overlay preview and final Retina export.
    public static func draw(
        annotations: [AnnotationItem],
        draftID: UUID?,
        hiddenID: UUID? = nil,
        in context: CGContext,
        sourceImage: CGImage?,
        sourceFrameAppKit: CGRect?,
        displayScale: CGFloat
    ) {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        for item in annotations {
            if item.id == hiddenID { continue }
            let isDraft = (item.id == draftID)
            let cgColor = CGColor(
                colorSpace: srgb,
                components: [item.color.red, item.color.green, item.color.blue, 1.0]
            )!

            switch item.kind {
            case .rectangle(let rect):
                drawRectangle(rect, color: cgColor, lineWidth: item.strokeSize.lineWidthPoints, in: context)

            case .ellipse(let rect):
                drawEllipse(rect, color: cgColor, lineWidth: item.strokeSize.lineWidthPoints, in: context)

            case .line(let start, let end):
                drawLine(from: start, to: end, color: cgColor, lineWidth: item.strokeSize.lineWidthPoints, in: context)

            case .arrow(let start, let end):
                drawArrow(from: start, to: end, color: cgColor, lineWidth: item.strokeSize.lineWidthPoints, in: context)

            case .pen(let points):
                drawSmoothStroke(
                    points: points,
                    color: cgColor,
                    lineWidth: item.strokeSize.lineWidthPoints,
                    alpha: 1.0,
                    in: context
                )

            case .highlighter(let points):
                drawSmoothStroke(
                    points: points,
                    color: cgColor,
                    lineWidth: item.strokeSize.highlighterWidthPoints,
                    alpha: 0.38,
                    in: context
                )

            case .mosaic(let rect):
                drawMosaic(
                    rect: rect,
                    blockSizePoints: item.strokeSize.mosaicBlockSizePoints,
                    sourceImage: sourceImage,
                    sourceFrameAppKit: sourceFrameAppKit,
                    displayScale: displayScale,
                    showDraftOutline: isDraft,
                    in: context
                )

            case .text(let topLeft, let text, let maxWidth):
                drawText(
                    text,
                    topLeft: topLeft,
                    maxWidth: maxWidth,
                    color: item.color,
                    fontSize: item.strokeSize.fontSizePoints,
                    in: context
                )

            case .stepNumber(let center, let number):
                drawStepBadge(
                    number: number,
                    center: center,
                    color: item.color,
                    diameter: item.strokeSize.stepBadgeDiameterPoints,
                    in: context
                )
            }
        }
    }

    // MARK: - Shape Renderers

    private static func drawRectangle(
        _ rect: CGRect,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let normalized = rect.standardized
        guard normalized.width > 0.5, normalized.height > 0.5 else { return }
        let radius = min(2.5, min(normalized.width, normalized.height) * 0.2)
        let path = CGPath(roundedRect: normalized, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    private static func drawEllipse(
        _ rect: CGRect,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let normalized = rect.standardized
        guard normalized.width > 0.5, normalized.height > 0.5 else { return }

        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.strokeEllipse(in: normalized)
        context.restoreGState()
    }

    private static func drawLine(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        guard hypot(end.x - start.x, end.y - start.y) > 0.5 else { return }

        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
        context.restoreGState()
    }

    /// Sculpted Xnip-style tapered shaft + solid filled barbed arrowhead.
    private static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2.0 else { return }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        let headLength = min(length * 0.55, max(14.0, lineWidth * 4.2))
        let headHalfWidth = max(6.5, lineWidth * 1.75)
        let tailHalfWidth = max(1.0, lineWidth * 0.28)
        let neckHalfWidth = max(2.0, lineWidth * 0.62)

        // Slightly inset neck creates crisp sculpted barbs on the arrowhead.
        let neckDistance = max(0, length - headLength * 0.80)
        let barbDistance = max(0, length - headLength)

        let neckCenter = CGPoint(x: start.x + ux * neckDistance, y: start.y + uy * neckDistance)
        let barbCenter = CGPoint(x: start.x + ux * barbDistance, y: start.y + uy * barbDistance)

        let tailL = CGPoint(x: start.x + px * tailHalfWidth, y: start.y + py * tailHalfWidth)
        let tailR = CGPoint(x: start.x - px * tailHalfWidth, y: start.y - py * tailHalfWidth)
        let neckL = CGPoint(x: neckCenter.x + px * neckHalfWidth, y: neckCenter.y + py * neckHalfWidth)
        let neckR = CGPoint(x: neckCenter.x - px * neckHalfWidth, y: neckCenter.y - py * neckHalfWidth)
        let barbL = CGPoint(x: barbCenter.x + px * headHalfWidth, y: barbCenter.y + py * headHalfWidth)
        let barbR = CGPoint(x: barbCenter.x - px * headHalfWidth, y: barbCenter.y - py * headHalfWidth)

        let path = CGMutablePath()
        path.move(to: tailL)
        path.addLine(to: neckL)
        path.addLine(to: barbL)
        path.addLine(to: end)
        path.addLine(to: barbR)
        path.addLine(to: neckR)
        path.addLine(to: tailR)
        path.closeSubpath()

        context.saveGState()
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        // Round off tail tip cleanly
        context.fillEllipse(in: CGRect(
            x: start.x - tailHalfWidth,
            y: start.y - tailHalfWidth,
            width: tailHalfWidth * 2,
            height: tailHalfWidth * 2
        ))
        context.restoreGState()
    }

    private static func drawSmoothStroke(
        points: [CGPoint],
        color: CGColor,
        lineWidth: CGFloat,
        alpha: CGFloat,
        in context: CGContext
    ) {
        guard let first = points.first else { return }

        context.saveGState()
        context.setAlpha(alpha)
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if points.count == 1 {
            let r = lineWidth / 2.0
            context.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: lineWidth, height: lineWidth))
            context.restoreGState()
            return
        }

        context.beginPath()
        context.move(to: first)

        if points.count == 2 {
            context.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let current = points[i]
                let next = points[i + 1]
                let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
                context.addQuadCurve(to: mid, control: current)
            }
            if let last = points.last {
                context.addLine(to: last)
            }
        }

        context.strokePath()
        context.restoreGState()
    }

    /// Irreversible pixelate/mosaic redaction rendered purely with CoreGraphics (zero CIFilter flip issues).
    private static func drawMosaic(
        rect: CGRect,
        blockSizePoints: CGFloat,
        sourceImage: CGImage?,
        sourceFrameAppKit: CGRect?,
        displayScale: CGFloat,
        showDraftOutline: Bool,
        in context: CGContext
    ) {
        let normalized = rect.standardized
        guard normalized.width >= 2.0, normalized.height >= 2.0 else { return }

        if let sourceImage, let sourceFrameAppKit,
           sourceFrameAppKit.width > 0, sourceFrameAppKit.height > 0 {
            let intersection = normalized.intersection(sourceFrameAppKit)
            if !intersection.isNull, !intersection.isEmpty {
                let scaleX = CGFloat(sourceImage.width) / sourceFrameAppKit.width
                let scaleY = CGFloat(sourceImage.height) / sourceFrameAppKit.height

                // Convert AppKit global rect (bottom-left origin) to CGImage top-left pixel coordinates.
                let localX = intersection.origin.x - sourceFrameAppKit.origin.x
                let localYFromTop = sourceFrameAppKit.maxY - intersection.maxY

                let cropX = max(0, min(CGFloat(sourceImage.width - 1), (localX * scaleX).rounded(.down)))
                let cropY = max(0, min(CGFloat(sourceImage.height - 1), (localYFromTop * scaleY).rounded(.down)))
                let cropW = max(1, min(CGFloat(sourceImage.width) - cropX, (intersection.width * scaleX).rounded(.up)))
                let cropH = max(1, min(CGFloat(sourceImage.height) - cropY, (intersection.height * scaleY).rounded(.up)))

                if let regionCrop = sourceImage.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) {
                    let blockPx = max(4.0, blockSizePoints * max(1.0, displayScale))
                    let cols = max(1, Int(ceil(cropW / blockPx)))
                    let rows = max(1, Int(ceil(cropH / blockPx)))

                    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

                    if let downContext = CGContext(
                        data: nil,
                        width: cols,
                        height: rows,
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                    ) {
                        downContext.interpolationQuality = .medium
                        downContext.draw(regionCrop, in: CGRect(x: 0, y: 0, width: cols, height: rows))

                        if let pixelated = downContext.makeImage() {
                            context.saveGState()
                            context.interpolationQuality = .none
                            context.draw(pixelated, in: intersection)
                            context.restoreGState()
                        }
                    }
                }
            }
        }

        if showDraftOutline {
            context.saveGState()
            let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            context.setStrokeColor(CGColor(colorSpace: srgb, components: [1, 1, 1, 0.85])!)
            context.setLineWidth(1.0)
            context.setLineDash(phase: 0, lengths: [4, 3])
            context.stroke(normalized.insetBy(dx: 0.5, dy: 0.5))
            context.restoreGState()
        }
    }

    private static func drawText(
        _ text: String,
        topLeft: CGPoint,
        maxWidth: CGFloat,
        color: AnnotationColor,
        fontSize: CGFloat,
        in context: CGContext
    ) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let nsColor = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)

        let shadow = NSShadow()
        shadow.shadowColor = color.isLight
            ? NSColor.black.withAlphaComponent(0.65)
            : (color == .black
                ? NSColor.white.withAlphaComponent(0.55)
                : NSColor.black.withAlphaComponent(0.45))
        shadow.shadowBlurRadius = 3.0
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: nsColor,
            .shadow: shadow,
            .paragraphStyle: paragraph
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let bounding = attributed.boundingRect(
            with: NSSize(width: maxWidth, height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let drawWidth = ceil(bounding.width) + 4
        let drawHeight = ceil(bounding.height) + 2
        let drawRect = NSRect(
            x: topLeft.x,
            y: topLeft.y - drawHeight,
            width: drawWidth,
            height: drawHeight
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        attributed.draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawStepBadge(
        number: Int,
        center: CGPoint,
        color: AnnotationColor,
        diameter: CGFloat,
        in context: CGContext
    ) {
        let radius = diameter / 2.0
        let circleRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: diameter,
            height: diameter
        )
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let fillColor = CGColor(colorSpace: srgb, components: [color.red, color.green, color.blue, 1.0])!

        // Soft drop shadow + solid circle fill
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -1.5),
            blur: 4.0,
            color: CGColor(colorSpace: srgb, components: [0, 0, 0, 0.45])!
        )
        context.setFillColor(fillColor)
        context.fillEllipse(in: circleRect)
        context.restoreGState()

        // Crisp white outer ring
        context.saveGState()
        context.setStrokeColor(CGColor(colorSpace: srgb, components: [1, 1, 1, 0.95])!)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: circleRect.insetBy(dx: 0.75, dy: 0.75))
        context.restoreGState()

        // Bold centered number
        let label = "\(number)"
        let fontSize = diameter * (label.count >= 2 ? 0.46 : 0.54)
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        let textColor: NSColor = color.isLight
            ? NSColor(calibratedWhite: 0.08, alpha: 1.0)
            : .white

        let attributed = NSAttributedString(
            string: label,
            attributes: [
                .font: font,
                .foregroundColor: textColor
            ]
        )
        let textSize = attributed.size()
        let textOrigin = NSPoint(
            x: center.x - textSize.width / 2.0,
            y: center.y - textSize.height / 2.0
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        attributed.draw(at: textOrigin)
        NSGraphicsContext.restoreGraphicsState()
    }
}
