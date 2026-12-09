import CoreGraphics
import Foundation
import Testing
@testable import SnapScreenCore

@Suite("ScrollStitcher")
struct ScrollStitcherTests {
    /// Generates a rich `width x height` synthetic document with non-repeating horizontal bands,
    /// diagonal accents, and varying color blocks so every vertical offset is uniquely identifiable.
    private func makeRichDocument(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 255, count: width * height * 4)

        for y in 0..<height {
            let band = y / 28
            let baseR = UInt8((band * 53 + 37) % 210 + 25)
            let baseG = UInt8((band * 97 + 19) % 210 + 25)
            let baseB = UInt8((band * 131 + 71) % 210 + 25)
            let blockStart = (band * 37) % max(1, width - 90)
            let blockEnd = blockStart + 70

            for x in 0..<width {
                let offset = (y * width + x) * 4
                if x >= blockStart && x < blockEnd && (y % 28) >= 4 && (y % 28) <= 22 {
                    pixels[offset] = baseR
                    pixels[offset + 1] = baseG
                    pixels[offset + 2] = baseB
                } else {
                    // Subtle varying row tint + diagonal bar for 1px vertical uniqueness
                    let diag = ((x + y * 3) % 180) < 18
                    pixels[offset] = diag ? UInt8((y * 7) % 180 + 40) : UInt8(245 - (y % 15))
                    pixels[offset + 1] = diag ? UInt8((y * 11) % 180 + 40) : UInt8(246 - ((y / 3) % 15))
                    pixels[offset + 2] = diag ? UInt8((y * 13) % 180 + 40) : UInt8(250 - ((y / 5) % 15))
                }
                pixels[offset + 3] = 255
            }
        }

        let image: CGImage? = pixels.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return nil
            }
            return context.makeImage()
        }
        return try #require(image)
    }

    private func readRGBA(_ image: CGImage) throws -> [UInt8] {
        let w = image.width
        let h = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: w * h * 4)

        let context = try #require(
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
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return pixels
    }

    /// Composes a simulated viewport frame with fixed top header, fixed bottom footer,
    /// scrolled middle content from `doc`, and a moving right-edge scrollbar thumb.
    private func makeViewportFrame(
        doc: CGImage,
        viewportHeight: Int,
        scrollOffset: Int,
        headerHeight: Int,
        footerHeight: Int,
        scrollbarThumbY: Int?
    ) throws -> CGImage {
        let w = doc.width
        let scrollBandH = viewportHeight - headerHeight - footerHeight
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let context = try #require(
            CGContext(
                data: nil,
                width: w,
                height: viewportHeight,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )

        // Draw scrolling middle content from doc[scrollOffset ..< scrollOffset + scrollBandH]
        let slice = try #require(
            doc.cropping(to: CGRect(x: 0, y: scrollOffset, width: w, height: scrollBandH))
        )
        context.draw(slice, in: CGRect(x: 0, y: footerHeight, width: w, height: scrollBandH))

        // Fixed top sticky header (navy blue)
        if headerHeight > 0 {
            context.setFillColor(CGColor(colorSpace: colorSpace, components: [0.10, 0.14, 0.28, 1.0])!)
            context.fill(CGRect(x: 0, y: viewportHeight - headerHeight, width: w, height: headerHeight))
        }

        // Fixed bottom sticky footer (dark charcoal)
        if footerHeight > 0 {
            context.setFillColor(CGColor(colorSpace: colorSpace, components: [0.16, 0.16, 0.18, 1.0])!)
            context.fill(CGRect(x: 0, y: 0, width: w, height: footerHeight))
        }

        // Moving right-edge overlay scrollbar (14px wide at far right)
        if let thumbY = scrollbarThumbY {
            context.setFillColor(CGColor(colorSpace: colorSpace, components: [0.35, 0.35, 0.40, 1.0])!)
            let destY = viewportHeight - thumbY - 60
            context.fill(CGRect(x: w - 16, y: destY, width: 10, height: 60))
        }

        return try #require(context.makeImage())
    }

    @Test("Stitches variable downward scroll offsets pixel-accurately while ignoring pauses and upward jitter")
    func stitchesVariableScrollStepsExactly() throws {
        let doc = try makeRichDocument(width: 400, height: 2000)
        let viewportH = 500
        let stitcher = ScrollStitcher()

        // Frame 1 (offset 0)
        let f0 = try #require(doc.cropping(to: CGRect(x: 0, y: 0, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: f0) == .initialized(width: 400, height: 500))

        // Scroll down +140
        let f1 = try #require(doc.cropping(to: CGRect(x: 0, y: 140, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: f1) == .appended(deltaPixels: 140, totalWidth: 400, totalHeight: 640))

        // Stationary pause (duplicate frame) -> unchanged
        #expect(stitcher.append(frame: f1) == .unchanged)

        // Scroll down +155 (offset 295)
        let f2 = try #require(doc.cropping(to: CGRect(x: 0, y: 295, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: f2) == .appended(deltaPixels: 155, totalWidth: 400, totalHeight: 795))

        // Slight upward scroll (offset 240 < 295) -> rejected without corrupting state
        let fUp = try #require(doc.cropping(to: CGRect(x: 0, y: 240, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: fUp) == .noMatch)
        #expect(stitcher.totalHeight == 795)

        // Resume scrolling down to offset 510 (+215 past 295)
        let f3 = try #require(doc.cropping(to: CGRect(x: 0, y: 510, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: f3) == .appended(deltaPixels: 215, totalWidth: 400, totalHeight: 1010))

        // Scroll down to offset 790 (+280)
        let f4 = try #require(doc.cropping(to: CGRect(x: 0, y: 790, width: 400, height: viewportH)))
        #expect(stitcher.append(frame: f4) == .appended(deltaPixels: 280, totalWidth: 400, totalHeight: 1290))

        let stitched = try #require(stitcher.makeStitchedImage())
        #expect(stitched.width == 400)
        #expect(stitched.height == 1290)

        // Pixel-for-pixel comparison against ground-truth document[0..<1290]
        let expected = try #require(doc.cropping(to: CGRect(x: 0, y: 0, width: 400, height: 1290)))
        let stitchedPixels = try readRGBA(stitched)
        let expectedPixels = try readRGBA(expected)
        #expect(stitchedPixels == expectedPixels)
    }

    @Test("Handles sticky top header, sticky bottom footer, and moving right-edge scrollbar without duplication")
    func handlesStickyHeaderFooterAndScrollbar() throws {
        let doc = try makeRichDocument(width: 440, height: 1800)
        let viewportH = 520
        let headerH = 70
        let footerH = 60
        let stitcher = ScrollStitcher()

        let offsets = [0, 110, 255, 375]
        let thumbPositions = [90, 160, 240, 320]

        for (i, offset) in offsets.enumerated() {
            let frame = try makeViewportFrame(
                doc: doc,
                viewportHeight: viewportH,
                scrollOffset: offset,
                headerHeight: headerH,
                footerHeight: footerH,
                scrollbarThumbY: thumbPositions[i]
            )
            let outcome = stitcher.append(frame: frame)
            if i == 0 {
                #expect(outcome == .initialized(width: 440, height: 520))
            } else {
                let expectedDelta = offsets[i] - offsets[i - 1]
                #expect(
                    outcome == .appended(
                        deltaPixels: expectedDelta,
                        totalWidth: 440,
                        totalHeight: viewportH + offset
                    )
                )
            }
        }

        let stitched = try #require(stitcher.makeStitchedImage())
        // 520 + 375 = 895 total px: 70px header + 765px body + 60px footer
        #expect(stitched.width == 440)
        #expect(stitched.height == 895)

        let pixels = try readRGBA(stitched)
        // Top header row (y=35, x=100) must be navy blue
        let headerIdx = (35 * 440 + 100) * 4
        #expect(pixels[headerIdx] < 40 && pixels[headerIdx + 2] > 55)

        // Bottom footer row (y=865, x=100) must be dark charcoal
        let footerIdx = (865 * 440 + 100) * 4
        #expect(pixels[footerIdx] < 50 && pixels[footerIdx + 1] < 50 && pixels[footerIdx + 2] < 55)

        // Verify preview generation scales proportionally
        let preview = try #require(stitcher.makePreviewImage(maxWidth: 220))
        #expect(preview.width == 220)
        #expect(abs(preview.height - 448) <= 1)
    }

    @Test("Respects maxTotalHeightPixels cap cleanly")
    func respectsHeightLimit() throws {
        let doc = try makeRichDocument(width: 300, height: 1500)
        let stitcher = ScrollStitcher(configuration: .init(maxTotalHeightPixels: 500))

        let f0 = try #require(doc.cropping(to: CGRect(x: 0, y: 0, width: 300, height: 400)))
        #expect(stitcher.append(frame: f0) == .initialized(width: 300, height: 400))

        // Scroll by +160 -> capped to remaining +100 so total height hits 500
        let f1 = try #require(doc.cropping(to: CGRect(x: 0, y: 160, width: 300, height: 400)))
        #expect(stitcher.append(frame: f1) == .appended(deltaPixels: 100, totalWidth: 300, totalHeight: 500))

        let f2 = try #require(doc.cropping(to: CGRect(x: 0, y: 300, width: 300, height: 400)))
        #expect(stitcher.append(frame: f2) == .heightLimitReached(totalWidth: 300, totalHeight: 500))
    }
}
