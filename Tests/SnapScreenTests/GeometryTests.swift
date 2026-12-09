import CoreGraphics
import Testing
@testable import SnapScreenCore

@Suite("DisplayCoordinateConverter")
struct GeometryTests {
    @Test("Converts AppKit primary display rect to CoreGraphics top-left coordinates")
    func primaryDisplayConversion() {
        let primaryHeight: CGFloat = 900
        // Top-left 200x100 region in AppKit sits at y = 800..900
        let appKitRect = CGRect(x: 50, y: 800, width: 200, height: 100)
        let cgRect = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: appKitRect,
            primaryDisplayHeight: primaryHeight
        )
        #expect(cgRect == CGRect(x: 50, y: 0, width: 200, height: 100))

        // Round-trip back to AppKit
        let roundTrip = DisplayCoordinateConverter.coreGraphicsToAppKit(
            rect: cgRect,
            primaryDisplayHeight: primaryHeight
        )
        #expect(roundTrip == appKitRect)
    }

    @Test("Converts multi-monitor secondary displays arranged right, below, and above primary")
    func multiDisplayConversions() {
        let primaryHeight: CGFloat = 900

        // Taller secondary display to the right, bottom-aligned: AppKit (1440, 0, 1920, 1080)
        // Its top-left 200x100 corner is at AppKit y=980..1080 -> CG y = 900 - 1080 = -180
        let rightDisplayTopLeft = CGRect(x: 1440, y: 980, width: 200, height: 100)
        #expect(
            DisplayCoordinateConverter.appKitToCoreGraphics(
                rect: rightDisplayTopLeft,
                primaryDisplayHeight: primaryHeight
            ) == CGRect(x: 1440, y: -180, width: 200, height: 100)
        )

        // Secondary display below primary: AppKit (0, -1080, 1920, 1080)
        // Its top-left 200x100 corner is at AppKit y=-100..0 -> CG y = 900 - 0 = 900
        let belowDisplayTopLeft = CGRect(x: 0, y: -100, width: 200, height: 100)
        #expect(
            DisplayCoordinateConverter.appKitToCoreGraphics(
                rect: belowDisplayTopLeft,
                primaryDisplayHeight: primaryHeight
            ) == CGRect(x: 0, y: 900, width: 200, height: 100)
        )

        // Secondary display above primary: AppKit (0, 900, 1920, 1080)
        // Its top-left 200x100 corner is at AppKit y=1880..1980 -> CG y = 900 - 1980 = -1080
        let aboveDisplayTopLeft = CGRect(x: 0, y: 1880, width: 200, height: 100)
        #expect(
            DisplayCoordinateConverter.appKitToCoreGraphics(
                rect: aboveDisplayTopLeft,
                primaryDisplayHeight: primaryHeight
            ) == CGRect(x: 0, y: -1080, width: 200, height: 100)
        )
    }

    @Test("Computes Retina 2x pixel crop rect and clips out-of-bounds selections")
    func pixelCropRectRetinaAndClipping() {
        let displayFrame = CGRect(x: 1440, y: -180, width: 1920, height: 1080)
        let selection = CGRect(x: 1540.25, y: -80.0, width: 200.0, height: 150.0)

        let crop = DisplayCoordinateConverter.pixelCropRect(
            for: selection,
            in: displayFrame,
            imageWidth: 3840,
            imageHeight: 2160
        )
        #expect(crop == CGRect(x: 201, y: 200, width: 400, height: 300))

        // Selection outside display returns nil
        let nonIntersecting = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(
            DisplayCoordinateConverter.pixelCropRect(
                for: nonIntersecting,
                in: displayFrame,
                imageWidth: 3840,
                imageHeight: 2160
            ) == nil
        )
    }
}
