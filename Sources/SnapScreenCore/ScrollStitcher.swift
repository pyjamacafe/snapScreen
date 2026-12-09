import CoreGraphics
import Foundation

public enum ScrollStitchOutcome: Sendable, Equatable {
    case initialized(width: Int, height: Int)
    case appended(deltaPixels: Int, totalWidth: Int, totalHeight: Int)
    case unchanged
    case noMatch
    case heightLimitReached(totalWidth: Int, totalHeight: Int)
}

/// Stateful, pure CoreGraphics vertical scroll-capture stitcher.
/// - Ignores the rightmost scrollbar strip during row correlation.
/// - Detects and preserves sticky top headers and sticky bottom footers without duplicating them.
/// - Keeps lossless cropped `CGImage` strips and composites once on demand.
public final class ScrollStitcher {
    public struct Configuration: Sendable {
        public let maxTotalHeightPixels: Int
        public let sampleColumns: Int
        public let minShiftPixels: Int
        public let maxMatchMAD: Double
        public let staticRowMADThreshold: Double

        public init(
            maxTotalHeightPixels: Int = 32_000,
            sampleColumns: Int = 64,
            minShiftPixels: Int = 4,
            maxMatchMAD: Double = 8.5,
            staticRowMADThreshold: Double = 2.5
        ) {
            self.maxTotalHeightPixels = maxTotalHeightPixels
            self.sampleColumns = sampleColumns
            self.minShiftPixels = minShiftPixels
            self.maxMatchMAD = maxMatchMAD
            self.staticRowMADThreshold = staticRowMADThreshold
        }
    }

    private struct RowProfile {
        let width: Int
        let height: Int
        let columns: Int
        /// Row-major RGB bytes (`height * columns * 3`), row 0 = top row of image.
        let rgb: [UInt8]
    }

    private let config: Configuration

    private var frameWidth: Int = 0
    private var frameHeight: Int = 0
    private var bodyStrips: [CGImage] = []
    private var bodyHeight: Int = 0

    private var activeFooterHeight: Int = 0
    private var latestFooterStrip: CGImage?

    private var lastFrame: CGImage?
    private var lastProfile: RowProfile?
    private var hasStitchedOnce = false

    public private(set) var stitchedFrameCount: Int = 0

    public var totalWidth: Int { frameWidth }
    public var totalHeight: Int { bodyHeight + activeFooterHeight }

    public init(configuration: Configuration = Configuration()) {
        self.config = configuration
    }

    public func append(frame: CGImage) -> ScrollStitchOutcome {
        let w = frame.width
        let h = frame.height
        guard w > 8, h > 16 else { return .noMatch }

        guard let currProfile = Self.makeRowProfile(for: frame, targetColumns: config.sampleColumns) else {
            return .noMatch
        }

        // First frame seeds the stitcher.
        guard let prevFrame = lastFrame, let prevProfile = lastProfile else {
            frameWidth = w
            frameHeight = h
            bodyStrips = [frame]
            bodyHeight = h
            activeFooterHeight = 0
            latestFooterStrip = nil
            lastFrame = frame
            lastProfile = currProfile
            hasStitchedOnce = false
            stitchedFrameCount = 1
            return .initialized(width: w, height: h)
        }

        guard w == frameWidth, h == frameHeight else {
            return .noMatch
        }

        if totalHeight >= config.maxTotalHeightPixels {
            return .heightLimitReached(totalWidth: totalWidth, totalHeight: totalHeight)
        }

        // Fast check: ignore stationary frames.
        let overallMAD = Self.wholeFrameMAD(prevProfile, currProfile)
        if overallMAD < 1.2 {
            return .unchanged
        }

        // Detect unchanged top (sticky header) and bottom (sticky footer) strips for this pair.
        let maxTopCap = Int(Double(h) * 0.45)
        let maxBottomCap = Int(Double(h) * 0.40)

        let detectedTop = Self.detectStaticTopRows(
            prev: prevProfile,
            curr: currProfile,
            maxRows: maxTopCap,
            threshold: config.staticRowMADThreshold
        )
        let detectedBottom = Self.detectStaticBottomRows(
            prev: prevProfile,
            curr: currProfile,
            maxRows: min(maxBottomCap, max(0, h - detectedTop - 40)),
            threshold: config.staticRowMADThreshold
        )

        let effectiveFooter: Int
        if !hasStitchedOnce {
            effectiveFooter = detectedBottom
        } else {
            // A true sticky footer cannot grow taller than content that already scrolled in earlier frames.
            effectiveFooter = min(activeFooterHeight, detectedBottom)
        }

        let bandTop = detectedTop
        let bandBottom = h - effectiveFooter
        let bandHeight = bandBottom - bandTop
        guard bandHeight >= 40 else {
            return .unchanged
        }

        guard let shift = Self.findDownwardShift(
            prev: prevProfile,
            curr: currProfile,
            bandTop: bandTop,
            bandBottom: bandBottom,
            minShift: config.minShiftPixels,
            maxMatchMAD: config.maxMatchMAD
        ) else {
            return .noMatch
        }

        let remainingCapacity = max(0, config.maxTotalHeightPixels - totalHeight)
        let effectiveShift = min(shift, remainingCapacity)
        guard effectiveShift > 0 else {
            return .heightLimitReached(totalWidth: totalWidth, totalHeight: totalHeight)
        }

        // Reconcile footer height against the previously stored body/footer split.
        if !hasStitchedOnce {
            if effectiveFooter > 0,
               let trimmedFirst = prevFrame.cropping(to: CGRect(x: 0, y: 0, width: w, height: h - effectiveFooter)) {
                bodyStrips = [trimmedFirst]
                bodyHeight = trimmedFirst.height
                activeFooterHeight = effectiveFooter
            }
        } else if effectiveFooter < activeFooterHeight {
            // Part of the previous footer actually contained scrollable content (e.g. blank padding);
            // flush those rows back onto the body before shrinking the sticky footer.
            let flushRows = activeFooterHeight - effectiveFooter
            if let prevFooter = latestFooterStrip,
               let flushed = prevFooter.cropping(to: CGRect(x: 0, y: 0, width: w, height: flushRows)) {
                bodyStrips.append(flushed)
                bodyHeight += flushed.height
            }
            activeFooterHeight = effectiveFooter
        }

        // Append only the newly revealed rows immediately above the sticky footer.
        let stripY = bandBottom - effectiveShift
        guard let newStrip = frame.cropping(
            to: CGRect(x: 0, y: stripY, width: w, height: effectiveShift)
        ) else {
            return .noMatch
        }

        bodyStrips.append(newStrip)
        bodyHeight += newStrip.height

        if activeFooterHeight > 0 {
            latestFooterStrip = frame.cropping(
                to: CGRect(x: 0, y: h - activeFooterHeight, width: w, height: activeFooterHeight)
            )
        } else {
            latestFooterStrip = nil
        }

        lastFrame = frame
        lastProfile = currProfile
        hasStitchedOnce = true
        stitchedFrameCount += 1

        return .appended(deltaPixels: newStrip.height, totalWidth: totalWidth, totalHeight: totalHeight)
    }

    /// Renders the full-resolution stitched `CGImage` losslessly from all accumulated strips.
    public func makeStitchedImage() -> CGImage? {
        guard frameWidth > 0, totalHeight > 0 else { return nil }

        // Fast path: only 1 frame with no extra strips.
        if bodyStrips.count == 1 && activeFooterHeight == 0 {
            return bodyStrips[0]
        }

        let targetW = frameWidth
        let targetH = totalHeight

        let colorSpace: CGColorSpace
        if let firstSpace = bodyStrips.first?.colorSpace, firstSpace.model == .rgb {
            colorSpace = firstSpace
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context: CGContext
        if let preferred = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) {
            context = preferred
        } else if let fallback = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) {
            context = fallback
        } else {
            return nil
        }

        context.interpolationQuality = .none

        // Draw top-to-bottom (CGContext origin is bottom-left, so track yFromTop).
        var yFromTop = 0
        for strip in bodyStrips {
            let stripH = strip.height
            let destY = targetH - yFromTop - stripH
            context.draw(strip, in: CGRect(x: 0, y: destY, width: targetW, height: stripH))
            yFromTop += stripH
        }

        if let footer = latestFooterStrip, activeFooterHeight > 0 {
            let footerH = footer.height
            let destY = targetH - yFromTop - footerH
            context.draw(footer, in: CGRect(x: 0, y: destY, width: targetW, height: footerH))
        }

        return context.makeImage()
    }

    /// Builds a lightweight downscaled preview `CGImage` suitable for live display during scrolling.
    public func makePreviewImage(maxWidth: Int = 360) -> CGImage? {
        guard frameWidth > 0, totalHeight > 0 else { return nil }
        let previewW = min(frameWidth, max(64, maxWidth))
        let scale = CGFloat(previewW) / CGFloat(frameWidth)
        let previewH = max(1, Int((CGFloat(totalHeight) * scale).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: nil,
            width: previewW,
            height: previewH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .medium

        var yFromTop: CGFloat = 0
        for strip in bodyStrips {
            let scaledH = CGFloat(strip.height) * scale
            let destY = CGFloat(previewH) - yFromTop - scaledH
            context.draw(strip, in: CGRect(x: 0, y: destY, width: CGFloat(previewW), height: scaledH))
            yFromTop += scaledH
        }

        if let footer = latestFooterStrip, activeFooterHeight > 0 {
            let scaledH = CGFloat(footer.height) * scale
            let destY = CGFloat(previewH) - yFromTop - scaledH
            context.draw(footer, in: CGRect(x: 0, y: destY, width: CGFloat(previewW), height: scaledH))
        }

        return context.makeImage()
    }

    // MARK: - Profile Extraction & Correlation

    /// Samples `targetColumns` evenly across `[4% ... 88%]` of width (excluding left borders and right scrollbars).
    private static func makeRowProfile(for image: CGImage, targetColumns: Int) -> RowProfile? {
        let w = image.width
        let h = image.height
        let leftMargin = Int(Double(w) * 0.04)
        let rightEdge = max(leftMargin + 1, Int(Double(w) * 0.88))
        let cropWidth = rightEdge - leftMargin

        guard let cropped = image.cropping(to: CGRect(x: leftMargin, y: 0, width: cropWidth, height: h)) else {
            return nil
        }

        let cols = max(8, min(targetColumns, cropWidth))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var rgba = [UInt8](repeating: 0, count: cols * h * 4)

        let rendered: Bool = rgba.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: cols,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: cols * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.interpolationQuality = .low
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: cols, height: h))
            return true
        }
        guard rendered else { return nil }

        // Pack into compact RGB bytes (row 0 = top row of image).
        var rgb = [UInt8](repeating: 0, count: cols * h * 3)
        let pixelCount = cols * h
        for i in 0..<pixelCount {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }

        return RowProfile(width: w, height: h, columns: cols, rgb: rgb)
    }

    private static func rowMAD(_ a: RowProfile, rowA: Int, _ b: RowProfile, rowB: Int) -> Double {
        let stride = a.columns * 3
        let offsetA = rowA * stride
        let offsetB = rowB * stride
        var sum = 0
        for i in 0..<stride {
            let diff = Int(a.rgb[offsetA + i]) - Int(b.rgb[offsetB + i])
            sum += diff >= 0 ? diff : -diff
        }
        return Double(sum) / Double(stride)
    }

    private static func wholeFrameMAD(_ a: RowProfile, _ b: RowProfile) -> Double {
        let h = min(a.height, b.height)
        guard h > 0 else { return 0 }
        let sampleCount = min(48, h)
        let step = max(1, h / sampleCount)
        var total = 0.0
        var count = 0
        var y = 0
        while y < h {
            total += rowMAD(a, rowA: y, b, rowB: y)
            count += 1
            y += step
        }
        return count > 0 ? (total / Double(count)) : 0
    }

    private static func detectStaticTopRows(
        prev: RowProfile,
        curr: RowProfile,
        maxRows: Int,
        threshold: Double
    ) -> Int {
        var count = 0
        while count < maxRows {
            if rowMAD(prev, rowA: count, curr, rowB: count) <= threshold {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private static func detectStaticBottomRows(
        prev: RowProfile,
        curr: RowProfile,
        maxRows: Int,
        threshold: Double
    ) -> Int {
        let h = prev.height
        var count = 0
        while count < maxRows {
            let y = h - 1 - count
            if rowMAD(prev, rowA: y, curr, rowB: y) <= threshold {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    /// Finds the downward scroll offset `dy` (in pixels) such that
    /// `prev[bandTop + dy ..< bandBottom]` best matches `curr[bandTop ..< bandBottom - dy]`.
    private static func findDownwardShift(
        prev: RowProfile,
        curr: RowProfile,
        bandTop: Int,
        bandBottom: Int,
        minShift: Int,
        maxMatchMAD: Double
    ) -> Int? {
        let bandHeight = bandBottom - bandTop
        let maxShift = Int(Double(bandHeight) * 0.82)
        guard maxShift >= minShift else { return nil }

        let zeroShiftMAD = evaluateShiftMAD(
            prev: prev,
            curr: curr,
            bandTop: bandTop,
            bandBottom: bandBottom,
            shift: 0,
            maxSamples: 48
        )
        guard zeroShiftMAD >= 2.0 else { return nil }

        // Stage 1: Coarse scan (step 2px) collecting all candidate shifts.
        var coarseScores: [(dy: Int, mad: Double)] = []
        coarseScores.reserveCapacity((maxShift - minShift) / 2 + 2)

        var bestCoarseMAD = Double.greatestFiniteMagnitude
        var dy = minShift
        while dy <= maxShift {
            let mad = evaluateShiftMAD(
                prev: prev,
                curr: curr,
                bandTop: bandTop,
                bandBottom: bandBottom,
                shift: dy,
                maxSamples: 32
            )
            coarseScores.append((dy, mad))
            if mad < bestCoarseMAD {
                bestCoarseMAD = mad
            }
            dy += 2
        }

        // Among near-optimal matches (e.g., repeating table stripes), prefer the smallest downward shift.
        let tieCeiling = min(maxMatchMAD + 2.0, bestCoarseMAD + 1.5)
        guard let chosenCoarse = coarseScores.first(where: { $0.mad <= tieCeiling }) else {
            return nil
        }

        // Stage 2: Fine 1px refinement around the chosen coarse candidate with dense row sampling.
        let refineStart = max(minShift, chosenCoarse.dy - 3)
        let refineEnd = min(maxShift, chosenCoarse.dy + 3)

        var bestDy = chosenCoarse.dy
        var bestMAD = Double.greatestFiniteMagnitude

        for candidate in refineStart...refineEnd {
            let mad = evaluateShiftMAD(
                prev: prev,
                curr: curr,
                bandTop: bandTop,
                bandBottom: bandBottom,
                shift: candidate,
                maxSamples: 96
            )
            if mad < bestMAD {
                bestMAD = mad
                bestDy = candidate
            }
        }

        // Verify confidence: strong absolute match AND dramatically better than zero shift.
        guard bestMAD <= maxMatchMAD, bestMAD < zeroShiftMAD * 0.45 else {
            return nil
        }

        return bestDy
    }

    private static func evaluateShiftMAD(
        prev: RowProfile,
        curr: RowProfile,
        bandTop: Int,
        bandBottom: Int,
        shift: Int,
        maxSamples: Int
    ) -> Double {
        let overlap = (bandBottom - bandTop) - shift
        guard overlap > 0 else { return Double.greatestFiniteMagnitude }

        let samples = min(maxSamples, overlap)
        var total = 0.0
        if samples == overlap {
            for k in 0..<overlap {
                total += rowMAD(prev, rowA: bandTop + shift + k, curr, rowB: bandTop + k)
            }
        } else {
            let denom = Double(max(1, samples - 1))
            let span = Double(overlap - 1)
            for i in 0..<samples {
                let k = Int((Double(i) * span / denom).rounded())
                total += rowMAD(prev, rowA: bandTop + shift + k, curr, rowB: bandTop + k)
            }
        }
        return total / Double(samples)
    }
}
